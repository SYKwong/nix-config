{
  config,
  hostname,
  lib,
  pkgs,
  username,
  ...
}:

let
  networkCfg = config.custom.proxmoxVm.network;
  hasStaticAddress = networkCfg.address != null;
  keys = import ../../../secrets/keys.nix;

  haWaveMatch = builtins.match ".*-([0-9]+)$" hostname;
  haWaveIndex = if haWaveMatch == null then 1 else lib.toInt (builtins.head haWaveMatch);
  rebootOffsetMinutes = (lib.max 1 haWaveIndex - 1) * 20;
  rebootHour = 4 + (rebootOffsetMinutes / 60);
  rebootMinute = lib.mod rebootOffsetMinutes 60;
  padTwo = n: if n < 10 then "0${toString n}" else toString n;
  rebootOnCalendar = "*-*-* ${padTwo rebootHour}:${padTwo rebootMinute}:00";

  checkPendingReboot = pkgs.writeShellApplication {
    name = "check-pending-reboot";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.diffutils
      pkgs.systemd
    ];
    text = ''
      reboot_reasons=""
      for boot_part in kernel initrd kernel-modules firmware; do
        booted_path="/run/booted-system/$boot_part"
        current_path="/run/current-system/$boot_part"
        if [ -e "$booted_path" ] && [ -e "$current_path" ] && [ "$(readlink -f "$booted_path")" != "$(readlink -f "$current_path")" ]; then
          reboot_reasons="''${reboot_reasons:+$reboot_reasons, }$boot_part"
        fi
      done
      if [ -f /run/booted-system/kernel-params ] && [ -f /run/current-system/kernel-params ] && ! cmp -s /run/booted-system/kernel-params /run/current-system/kernel-params; then
        reboot_reasons="''${reboot_reasons:+$reboot_reasons, }kernel-params"
      fi

      if [ -n "$reboot_reasons" ]; then
        printf 'Pending reboot required (%s); rebooting now.\n' "$reboot_reasons"
        exec systemctl reboot
      fi
    '';
  };
in
{
  imports = [
    ./disko.nix
  ];

  options.custom.proxmoxVm.network = {
    address = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "192.168.50.51/24";
      description = "Optional static IPv4 CIDR address for the primary VirtIO NIC; falls back to IPv4 DHCP when null.";
    };

    gateway = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "192.168.50.1";
      description = "IPv4 default gateway address used when static addressing is enabled.";
    };

    dns = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [ "192.168.50.1" ];
      description = "DNS server IP addresses used when static addressing is enabled.";
    };

    domains = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [ "home.arpa" ];
      description = "DNS search domains used when static addressing is enabled.";
    };
  };

  config = {
    assertions = [
      {
        assertion = !hasStaticAddress || networkCfg.gateway != null;
        message = "custom.proxmoxVm.network.gateway must be set when custom.proxmoxVm.network.address is configured.";
      }
    ];

    nixpkgs.hostPlatform = lib.mkDefault "x86_64-linux";

    fileSystems."/".autoResize = true;

    boot = {
      growPartition = true;
      kernelModules = [ "i6300esb" ];
      initrd.availableKernelModules = [
        "sd_mod"
        "sr_mod"
        "virtio_blk"
        "virtio_net"
        "virtio_pci"
        "virtio_scsi"
      ];
      kernelParams = [
        "console=tty1"
        "console=ttyS0,115200n8"
        "panic=10"
        "oops=panic"
      ];
    };

    networking = {
      useDHCP = false;
      useNetworkd = true;
    };

    systemd.network = {
      enable = true;
      wait-online.anyInterface = true;
      networks."10-virtio" = {
        matchConfig.Name = "en*";
        address = lib.optional hasStaticAddress networkCfg.address;
        gateway = lib.optional hasStaticAddress networkCfg.gateway;
        dns = lib.optionals hasStaticAddress networkCfg.dns;
        domains = if hasStaticAddress && networkCfg.domains != [ ] then networkCfg.domains else null;
        networkConfig.DHCP = if hasStaticAddress then "no" else "ipv4";
      };
    };

    services = {
      fstrim.enable = true;
      qemuGuest.enable = true;
      resolved.enable = true;
    };

    security.sudo.wheelNeedsPassword = false;

    users.users."${username}".openssh.authorizedKeys.keys = lib.optional (
      (keys.ci.runnerDeployKey or null) != null
    ) keys.ci.runnerDeployKey;

    systemd.settings.Manager = {
      RuntimeWatchdogSec = "30s";
      RebootWatchdogSec = "2min";
    };

    systemd.services.nixos-pending-reboot = {
      description = "Reboot server VM when booted and current system kernel, initrd, modules, firmware, or params differ";
      serviceConfig = {
        Type = "oneshot";
        ExecStart = lib.getExe checkPendingReboot;
      };
    };

    systemd.timers.nixos-pending-reboot = {
      description = "Overnight conditional reboot timer for server VMs";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = rebootOnCalendar;
        RandomizedDelaySec = "10m";
        Persistent = false;
      };
    };

    nix.gc = {
      automatic = true;
      dates = "weekly";
      options = "--delete-older-than 14d";
    };

    programs.nano.enable = false;

    environment.systemPackages = with pkgs; [
      curl
      htop
      vim
    ];
  };
}
