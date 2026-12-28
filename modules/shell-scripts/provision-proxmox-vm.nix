{
  pkgs,
  config_path,
  hosts ? { },
  logHelpers,
  ...
}:

let
  nixServerHosts = builtins.sort builtins.lessThan (
    builtins.attrNames (
      pkgs.lib.filterAttrs (
        _: info: (info.role or "workstation") == "server" && (info.profile or "proxmox-vm") == "proxmox-vm"
      ) hosts
    )
  );
in
pkgs.writeShellApplication {
  name = "provision-proxmox-vm";

  runtimeInputs = [
    pkgs.coreutils
    pkgs.gawk
    pkgs.jq
    pkgs.nix
    pkgs.nixos-anywhere
    pkgs.openssh
  ];

  text = ''
    ${logHelpers}

    REPO="${config_path}"
    NIXOS_SERVER_HOSTS=(${pkgs.lib.concatMapStringsSep " " pkgs.lib.escapeShellArg nixServerHosts})

    print_usage() {
      cat <<EOF
    Usage: provision-proxmox-vm [OPTIONS] <HOST>

    End-to-end Proxmox KVM provisioning and NixOS bootstrap for a 'role = "server"'
    host declared in outputs.nix:
      1. Auto-derives VM ID (vlan * 1000 + octet) and VLAN tag from custom.proxmoxVm.network.address
      2. Ensures the custom NixOS installer ISO is present on Proxmox (builds & uploads if missing)
      3. Creates an OVMF/q35/VirtIO-SCSI VM via 'qm create' over SSH and boots the installer ISO
      4. Discovers the installer IPv4 via QEMU Guest Agent (or uses --target-ip)
      5. Installs NixOS declaratively via 'nixos-anywhere --flake "$REPO#<HOST>"'
      6. Ejects the installer ISO, restores runtime RAM (if bumped for install), optionally
         takes a Proxmox snapshot, and prints the new ECDSA P-384 host key for secrets/keys.nix

    Declared server hosts: ''${NIXOS_SERVER_HOSTS[*]:-none}

    Options:
      --proxmox-host <alias>    Proxmox SSH alias (default: pve-n150)
      --vmid <id>               Proxmox VM ID (default: auto-derived from 192.168.<vlan>.<octet>)
      --vlan <id|none>          VLAN tag on bridge (default: auto-derived; VLAN 1 is untagged)
      --bridge <name>           Proxmox network bridge (default: vmbr0)
      --cores <n>               vCPU cores (default: 2)
      --cpu <type>              QEMU CPU type (default: x86-64-v2-AES)
      --memory <MiB>            Runtime RAM in MiB (default: 2048)
      --install-memory <MiB>    Temporary RAM during nixos-anywhere (default: max(memory, 2048))
      --disk <size>             Root VirtIO-SCSI disk size in GiB, e.g. 16G or 32 (default: 32G)
      --storage <pool>          Proxmox VM disk & EFI storage pool (default: local-lvm)
      --iso-storage <pool>      Proxmox ISO storage pool (default: local)
      --iso-name <file>         Installer ISO filename on Proxmox (default: nixos-installer.iso)
      --target-ip <ip>          Skip QEMU Guest Agent IP discovery and use this installer IPv4
      --skip-create             Bootstrap an already-created VM (skips ISO upload & qm create)
      --upload-iso              Force rebuilding and re-uploading the installer ISO to Proxmox
      --snapshot <name>         Take a Proxmox snapshot after install & ISO eject
      --dry-run                 Print resolved parameters and commands without making changes
      -h, --help                Show this help message

    Examples:
      provision-proxmox-vm --dry-run ssh-jump
      provision-proxmox-vm --cores 1 --memory 1024 --disk 16G --snapshot initial-install ssh-jump
      provision-proxmox-vm --skip-create --target-ip 192.168.50.241 apps
    EOF
    }

    is_server_host() {
      local target="$1"
      local candidate
      for candidate in "''${NIXOS_SERVER_HOSTS[@]}"; do
        if [ "$candidate" = "$target" ]; then
          return 0
        fi
      done
      return 1
    }

    run_proxmox() {
      local remote_cmd="$1"
      if [ "$dry_run" = true ]; then
        printf "[dry-run] ssh %s '%s'\n" "$proxmox_host" "$remote_cmd"
        return 0
      fi
      ssh -n -o BatchMode=yes -o ConnectTimeout=10 "$proxmox_host" "$remote_cmd"
    }

    ensure_installer_iso() {
      local remote_iso_path="/var/lib/vz/template/iso/$iso_name"
      local iso_exists=false

      if [ "$upload_iso" = false ]; then
        if [ "$dry_run" = true ]; then
          log_info "[dry-run] Would check for $remote_iso_path on $proxmox_host (and build/upload if missing)."
          return 0
        fi
        if ssh -n -o BatchMode=yes -o ConnectTimeout=10 "$proxmox_host" "test -f '$remote_iso_path'"; then
          iso_exists=true
          log_info "Using existing installer ISO on $proxmox_host: $iso_storage:iso/$iso_name"
        fi
      fi

      if [ "$iso_exists" = true ]; then
        return 0
      fi

      if [ "$dry_run" = true ]; then
        printf '[dry-run] nix build --no-link --print-out-paths "%s#nixosConfigurations.installer.config.system.build.isoImage"\n' "$REPO"
        printf '[dry-run] scp <iso> "%s:%s"\n' "$proxmox_host" "$remote_iso_path"
        return 0
      fi

      log_info "Building custom NixOS installer ISO..."
      local iso_out_dir
      iso_out_dir=$(nix build --no-link --print-out-paths "$REPO#nixosConfigurations.installer.config.system.build.isoImage")

      local iso_file=""
      local candidate
      for candidate in "$iso_out_dir"/iso/*.iso; do
        if [ -f "$candidate" ]; then
          iso_file="$candidate"
          break
        fi
      done

      if [ -z "$iso_file" ]; then
        log_error "No .iso artifact found under $iso_out_dir/iso/"
        exit 1
      fi

      log_info "Uploading $(basename "$iso_file") to $proxmox_host:$remote_iso_path..."
      scp -o BatchMode=yes -o ConnectTimeout=10 "$iso_file" "$proxmox_host:$remote_iso_path"
      log_success "Uploaded installer ISO: $iso_storage:iso/$iso_name"
    }

    discover_installer_ip() {
      local ifaces_json
      local detected_ip=""

      log_info "Waiting for QEMU Guest Agent IPv4 on VM $vmid (up to 120s)..." >&2
      for _ in $(seq 1 60); do
        if ifaces_json=$(ssh -n -o BatchMode=yes -o ConnectTimeout=5 "$proxmox_host" "qm guest cmd $vmid network-get-interfaces" 2>/dev/null); then
          detected_ip=$(
            printf '%s' "$ifaces_json" | jq -r '
              .[]
              | select(.name != "lo")
              | (."ip-addresses" // [])[]
              | select(."ip-address-type" == "ipv4")
              | ."ip-address"
            ' | head -n 1
          )
          if [ -n "$detected_ip" ]; then
            printf '%s\n' "$detected_ip"
            return 0
          fi
        fi
        sleep 2
      done

      return 1
    }

    wait_for_ssh() {
      local target_user_host="$1"
      local label="$2"

      log_info "Waiting for SSH on $label ($target_user_host)..."
      for _ in $(seq 1 60); do
        if ssh -n -o BatchMode=yes -o ConnectTimeout=3 \
          -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
          "$target_user_host" true 2>/dev/null
        then
          return 0
        fi
        sleep 2
      done
      return 1
    }

    proxmox_host="pve-n150"
    vmid=""
    vlan=""
    bridge="vmbr0"
    cores="2"
    cpu_type="x86-64-v2-AES"
    memory="2048"
    install_memory=""
    disk="32G"
    storage="local-lvm"
    iso_storage="local"
    iso_name="nixos-installer.iso"
    target_ip=""
    skip_create=false
    upload_iso=false
    snapshot_name=""
    dry_run=false
    host=""

    while [ "$#" -gt 0 ]; do
      case "$1" in
        --proxmox-host)
          proxmox_host="$2"
          shift 2
          ;;
        --vmid)
          vmid="$2"
          shift 2
          ;;
        --vlan)
          vlan="$2"
          shift 2
          ;;
        --bridge)
          bridge="$2"
          shift 2
          ;;
        --cores)
          cores="$2"
          shift 2
          ;;
        --cpu)
          cpu_type="$2"
          shift 2
          ;;
        --memory)
          memory="$2"
          shift 2
          ;;
        --install-memory)
          install_memory="$2"
          shift 2
          ;;
        --disk)
          disk="$2"
          shift 2
          ;;
        --storage)
          storage="$2"
          shift 2
          ;;
        --iso-storage)
          iso_storage="$2"
          shift 2
          ;;
        --iso-name)
          iso_name="$2"
          shift 2
          ;;
        --target-ip)
          target_ip="$2"
          shift 2
          ;;
        --skip-create)
          skip_create=true
          shift
          ;;
        --upload-iso)
          upload_iso=true
          shift
          ;;
        --snapshot)
          snapshot_name="$2"
          shift 2
          ;;
        --dry-run)
          dry_run=true
          shift
          ;;
        -h|--help)
          print_usage
          exit 0
          ;;
        -*)
          log_error "Unknown option: $1"
          print_usage
          exit 1
          ;;
        *)
          if [ -n "$host" ]; then
            log_error "Expected a single <HOST> argument, got extra argument: $1"
            exit 1
          fi
          host="$1"
          shift
          ;;
      esac
    done

    if [ -z "$host" ]; then
      log_error "Missing required <HOST> argument."
      print_usage
      exit 1
    fi

    if ! is_server_host "$host"; then
      log_error "'$host' is not a declared role=\"server\" host in outputs.nix (available: ''${NIXOS_SERVER_HOSTS[*]:-none})."
      exit 1
    fi

    disk_gb="''${disk%[Gg]}"
    if ! [[ "$disk_gb" =~ ^[0-9]+$ ]]; then
      log_error "Invalid --disk size '$disk' (expected integer GiB like 16G or 32)."
      exit 1
    fi

    effective_install_memory="$install_memory"
    if [ -z "$effective_install_memory" ]; then
      if [ "$memory" -lt 2048 ]; then
        effective_install_memory="2048"
      else
        effective_install_memory="$memory"
      fi
    fi

    static_cidr=$(
      nix eval --no-write-lock-file --json \
        "$REPO#nixosConfigurations.$host.config.custom.proxmoxVm.network.address" 2>/dev/null | jq -r '. // ""'
    )
    static_ip="''${static_cidr%%/*}"

    derived_vlan=""
    derived_vmid=""
    if [[ "$static_ip" =~ ^192\.168\.([0-9]+)\.([0-9]+)$ ]]; then
      derived_vlan="''${BASH_REMATCH[1]}"
      derived_octet="''${BASH_REMATCH[2]}"
      derived_vmid=$((derived_vlan * 1000 + derived_octet))
    fi

    if [ -z "$vmid" ]; then
      if [ -n "$derived_vmid" ]; then
        vmid="$derived_vmid"
      else
        log_error "Could not auto-derive --vmid for '$host' (no 192.168.<vlan>.<octet> static IP). Pass --vmid explicitly."
        exit 1
      fi
    fi

    if [ -z "$vlan" ]; then
      if [ -n "$derived_vlan" ] && [ "$derived_vlan" != "1" ]; then
        vlan="$derived_vlan"
      else
        vlan="none"
      fi
    fi

    net0_arg="virtio,bridge=$bridge,firewall=1"
    if [ "$vlan" != "none" ] && [ "$vlan" != "1" ]; then
      net0_arg="$net0_arg,tag=$vlan"
    fi

    printf "%b==> [INFO]%b %bProvisioning plan for '%s':%b\n" "$BLUE" "$RESET" "$BOLD" "$host" "$RESET"
    printf '  Proxmox host:   %s\n' "$proxmox_host"
    printf '  VM ID / Name:   %s / %s\n' "$vmid" "$host"
    printf '  CPU / RAM:      %s core(s) (%s), %s MiB runtime (%s MiB install)\n' "$cores" "$cpu_type" "$memory" "$effective_install_memory"
    printf '  Disk / Storage: %sG on %s (VirtIO-SCSI, OVMF UEFI, q35)\n' "$disk_gb" "$storage"
    printf '  Network:        %s (static IP: %s)\n' "$net0_arg" "''${static_ip:-DHCP}"
    printf '  Installer ISO:  %s:iso/%s\n' "$iso_storage" "$iso_name"

    if [ "$skip_create" = false ]; then
      ensure_installer_iso

      if [ "$dry_run" = false ]; then
        if ssh -n -o BatchMode=yes -o ConnectTimeout=10 "$proxmox_host" "qm status $vmid >/dev/null 2>&1"; then
          log_error "VM $vmid already exists on $proxmox_host. Pass --skip-create to bootstrap it or choose another --vmid."
          exit 1
        fi
      fi

      log_info "Creating VM $vmid ($host) on $proxmox_host..."
      run_proxmox "qm create $vmid --name '$host' --ostype l26 --machine q35 --bios ovmf --scsihw virtio-scsi-single --cpu '$cpu_type' --sockets 1 --cores $cores --memory $effective_install_memory --agent enabled=1 --watchdog model=i6300esb,action=reset --serial0 socket --onboot 1 --net0 '$net0_arg'"
      run_proxmox "qm set $vmid --efidisk0 '$storage:1,efitype=4m,pre-enrolled-keys=0'"
      run_proxmox "qm set $vmid --scsi0 '$storage:$disk_gb,discard=on,iothread=1,ssd=1'"
      run_proxmox "qm set $vmid --ide2 '$iso_storage:iso/$iso_name,media=cdrom' --boot 'order=ide2;scsi0'"
      run_proxmox "qm start $vmid"
    else
      log_info "Skipping VM creation (--skip-create); using existing VM $vmid."
    fi

    installer_ip="$target_ip"
    if [ -z "$installer_ip" ]; then
      if [ "$dry_run" = true ]; then
        installer_ip="<installer-dhcp-ip>"
        log_info "[dry-run] Would poll 'qm guest cmd $vmid network-get-interfaces' on $proxmox_host for installer IPv4."
      else
        if ! installer_ip=$(discover_installer_ip); then
          log_error "Timed out waiting for QEMU Guest Agent IPv4 on VM $vmid. Re-run with --skip-create --target-ip <ip>."
          exit 1
        fi
        log_success "Discovered installer IPv4: $installer_ip"
      fi
    fi

    if [ "$dry_run" = false ]; then
      if ! wait_for_ssh "root@$installer_ip" "installer"; then
        log_error "Timed out waiting for SSH on root@$installer_ip."
        exit 1
      fi
    fi

    log_info "Running nixos-anywhere for '$host' on root@$installer_ip..."
    if [ "$dry_run" = true ]; then
      printf '[dry-run] nixos-anywhere --flake "%s#%s" --target-host "root@%s"\n' "$REPO" "$host" "$installer_ip"
    else
      nixos-anywhere --flake "$REPO#$host" --target-host "root@$installer_ip"
    fi

    log_info "Ejecting installer ISO and setting boot order to scsi0..."
    run_proxmox "qm set $vmid --ide2 none,media=cdrom --boot order=scsi0"

    if [ "$effective_install_memory" != "$memory" ]; then
      log_info "Restoring runtime memory to $memory MiB..."
      run_proxmox "qm set $vmid --memory $memory"
    fi

    post_install_user=$(
      nix eval --no-write-lock-file --raw \
        "$REPO#lib.hostInfo.\"$host\".username" 2>/dev/null || printf '%s' "$host"
    )

    post_install_target="''${static_ip:-$host.home.arpa}"
    if [ "$dry_run" = true ]; then
      printf '[dry-run] ssh-keyscan -t ecdsa "%s"\n' "$post_install_target"
    else
      if wait_for_ssh "$post_install_user@$post_install_target" "installed NixOS VM ($host)"; then
        scanned_key=$(ssh-keyscan -t ecdsa "$post_install_target" 2>/dev/null | awk '!/^#/ && NF >= 3 {print $2 " " $3; exit}' || true)
        if [ -n "$scanned_key" ]; then
          echo ""
          log_success "Scanned new ECDSA host key for '$host'. Add to secrets/keys.nix under keys.systems:"
          printf '  "%s" = "%s";\n' "$host" "$scanned_key"
        fi
      else
        log_warn "VM did not answer SSH on $post_install_user@$post_install_target within 120s; check Proxmox console and run 'ssh-keyscan -t ecdsa $post_install_target' manually."
      fi
    fi

    if [ -n "$snapshot_name" ]; then
      log_info "Creating Proxmox snapshot '$snapshot_name' on VM $vmid..."
      run_proxmox "qm snapshot $vmid '$snapshot_name'"
    fi

    echo ""
    log_success "Provisioning complete for '$host' (VM $vmid)."
    log_info "Next steps:"
    printf '  1. Add the ECDSA host key above to secrets/keys.nix (keys.systems."%s")\n' "$host"
    printf '  2. Point UniFi Local DNS %s.home.arpa -> %s\n' "$host" "''${static_ip:-<dhcp-ip>}"
    printf "  3. Run 'nrs' on your workstation to pin knownHosts and refresh SSH config\n"
  '';
}
