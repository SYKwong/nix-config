{
  config,
  lib,
  pkgs,
  modulesPath,
  inputs,
  ...
}:

let
  keys = import ../../secrets/keys.nix;
  agenixKeys = keys.agenix or { };
  isSshPublicKey =
    key: lib.hasPrefix "ssh-" key || lib.hasPrefix "ecdsa-" key || lib.hasPrefix "sk-" key;
  userPublicKeys = lib.unique (
    (builtins.attrValues (keys.users or { }))
    ++ (lib.filter isSshPublicKey (builtins.attrValues (agenixKeys.users or { })))
  );
  installNixos = pkgs.callPackage ./install-nixos.nix { };
in
{
  imports = [
    "${modulesPath}/installer/cd-dvd/installation-cd-minimal.nix"
  ];

  networking = {
    hostName = "installer";
    wireless.enable = lib.mkForce false; # Let NetworkManager manage Wi-Fi interfaces
    networkmanager.enable = true;
  };

  # mDNS for zero-configuration local network resolution (installer.local)
  services.avahi = {
    enable = true;
    nssmdns4 = true;
    settings.publish = {
      publish-addresses = true;
      publish-workstation = true;
    };
  };

  # OpenSSH server with pre-authorized keys for passwordless remote login
  services.openssh = {
    enable = true;
    settings.PermitRootLogin = "prohibit-password";
  };

  # Enable QEMU Guest Agent so Proxmox can report the live ISO DHCP IPv4 automatically
  services.qemuGuest.enable = true;

  # Pre-authorize workstation user public keys from secrets/keys.nix
  users.users.root.openssh.authorizedKeys.keys = userPublicKeys;
  users.users.nixos.openssh.authorizedKeys.keys = userPublicKeys;

  # Support GRUB loopback multiboot (findiso= on exFAT/FAT32/ext4/btrfs/xfs USB partitions)
  boot.initrd = {
    supportedFilesystems = [ "exfat" ];
    availableKernelModules = [
      "exfat"
      "nls_utf8"
      "usb_storage"
    ];

    systemd.services.nixos-findiso = {
      description = "Attach loopback ISO referenced by findiso= kernel parameter";
      wantedBy = [ "initrd-fs.target" ];
      after = [
        "systemd-udevd.service"
        "systemd-modules-load.service"
      ];
      before = [ "sysroot-iso.mount" ];
      unitConfig = {
        DefaultDependencies = false;
        ConditionKernelCommandLine = "findiso";
      };
      path = [
        pkgs.coreutils
        pkgs.kmod
        pkgs.util-linuxMinimal
        config.boot.initrd.systemd.package
      ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      script = ''
        iso_path=""
        for arg in $(< /proc/cmdline); do
          case "$arg" in
            findiso=*) iso_path="''${arg#findiso=}" ;;
          esac
        done
        [ -n "$iso_path" ] || exit 0
        iso_path="/''${iso_path#/}"

        modprobe exfat || true
        modprobe nls_utf8 || true
        modprobe usb_storage || true
        modprobe loop || true

        mkdir -p /run/findiso-host

        probe_partition() {
          local device="$1"
          local fs_type
          fs_type="$(blkid -o value -s TYPE "$device" 2>/dev/null || true)"
          case "$fs_type" in
            exfat | vfat | ext4 | ext3 | ext2 | btrfs | xfs) ;;
            *) return 1 ;;
          esac
          if mount -o ro "$device" /run/findiso-host 2>/dev/null; then
            if [ -f "/run/findiso-host$iso_path" ]; then
              local loop_dev
              loop_dev="$(losetup --read-only --find --show "/run/findiso-host$iso_path")"
              udevadm trigger --action=change "$loop_dev" || true
              udevadm settle || true
              return 0
            fi
            umount /run/findiso-host 2>/dev/null || true
          fi
          return 1
        }

        for attempt in $(seq 1 30); do
          # Pass 1: probe removable (USB) partitions first so a failing internal disk cannot stall boot
          for sys_dev in /sys/class/block/*; do
            [ -e "$sys_dev/partition" ] || continue
            parent_dev="$(dirname "$(readlink -f "$sys_dev")")"
            [ -r "$parent_dev/removable" ] || continue
            [ "$(< "$parent_dev/removable")" = "1" ] || continue
            dev_node="/dev/$(basename "$sys_dev")"
            [ -b "$dev_node" ] || continue
            if probe_partition "$dev_node"; then
              exit 0
            fi
          done

          # Pass 2: fall back to non-removable partitions after initial USB enumeration window
          if [ "$attempt" -ge 5 ]; then
            for sys_dev in /sys/class/block/*; do
              [ -e "$sys_dev/partition" ] || continue
              dev_node="/dev/$(basename "$sys_dev")"
              [ -b "$dev_node" ] || continue
              if probe_partition "$dev_node"; then
                exit 0
              fi
            done
          fi

          sleep 1
        done

        echo "nixos-findiso: failed to locate $iso_path on any partition" >&2
        exit 1
      '';
    };
  };

  # Essential tools for inspection, partitioning, rescue, and automated provisioning
  environment.systemPackages = with pkgs; [
    curl
    e2fsprogs
    git
    installNixos
    lvm2
    neovim
    nvme-cli
    p7zip
    parted
    smartmontools
    tmux
  ];

  # Pre-embed a full, writable copy of the nix-config repository on the live ISO
  systemd.services.populate-nix-config = {
    description = "Populate local copy of nix-config repository on live environment";
    wantedBy = [ "multi-user.target" ];
    after = [ "network.target" ];
    path = with pkgs; [
      coreutils
      git
    ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      DEST_DIR="/root/nix-config"
      if [ ! -d "$DEST_DIR" ]; then
        echo "Provisioning local nix-config repository to $DEST_DIR..."
        cp -r --no-preserve=mode,ownership "${inputs.self}" "$DEST_DIR"
        cd "$DEST_DIR"
        git init -b main
        git config user.name "NixOS Installer"
        git config user.email "installer@local"
        git config pull.rebase true
        git remote add origin "https://gitlab.com/kylekwong/nix-config.git"
        git add -A
        git commit -m "chore: snapshot nix-config from installer ISO" || true
        mkdir -p /home/nixos
        ln -sfn "$DEST_DIR" /home/nixos/nix-config
        echo "nix-config successfully provisioned at $DEST_DIR."
      fi
    '';
  };
}
