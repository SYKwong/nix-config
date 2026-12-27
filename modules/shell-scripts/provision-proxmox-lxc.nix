{
  pkgs,
  config_path,
  hosts ? { },
  logHelpers,
  ...
}:

let
  nixLxcHosts = builtins.sort builtins.lessThan (
    builtins.attrNames (
      pkgs.lib.filterAttrs (
        _: info: (info.role or "workstation") == "server" && (info.profile or "proxmox-vm") == "proxmox-lxc"
      ) hosts
    )
  );
in
pkgs.writeShellApplication {
  name = "provision-proxmox-lxc";

  runtimeInputs = [
    pkgs.coreutils
    pkgs.gawk
    pkgs.nix
    pkgs.openssh
  ];

  text = ''
    ${logHelpers}

    if [ -f "./flake.nix" ]; then
      REPO="."
    else
      REPO="${config_path}"
    fi
    NIXOS_LXC_HOSTS=(${pkgs.lib.concatMapStringsSep " " pkgs.lib.escapeShellArg nixLxcHosts})

    print_usage() {
      cat <<EOF
    Usage: provision-proxmox-lxc [OPTIONS] <HOST>

    End-to-end Proxmox LXC provisioning for a 'role = "server"' host with
    'profile = "proxmox-lxc"' declared in outputs.nix:
      1. Auto-derives CT ID (vlan * 1000 + octet) and VLAN tag from custom.proxmoxLxc.network.address
      2. Builds the NixOS LXC tarball (.#nixosConfigurations.<HOST>.config.system.build.tarball)
         and uploads it to Proxmox (/var/lib/vz/template/cache/nixos-<HOST>.tar.xz)
      3. Creates an unprivileged NixOS LXC via 'pct create' (--ostype unmanaged --features nesting=1)
      4. Optionally attaches AMD ROCm GPU/NPU devices (--gpu-rocm) and lifts lxc.prlimit.memlock
      5. Starts the container, waits for SSH, and prints the new ECDSA P-384 host key for secrets/keys.nix

    Declared LXC hosts: ''${NIXOS_LXC_HOSTS[*]:-none}

    Options:
      --proxmox-host <alias>    Proxmox SSH alias (default: pve-aix1pro)
      --ctid <id>               Proxmox CT ID (default: auto-derived from 192.168.<vlan>.<octet>)
      --vlan <id|none>          VLAN tag on bridge (default: auto-derived; VLAN 1 is untagged)
      --bridge <name>           Proxmox network bridge (default: vmbr0)
      --cores <n>               vCPU cores (default: 4)
      --memory <MiB>            RAM limit in MiB (default: 4096)
      --swap <MiB>              Swap limit in MiB (default: 0)
      --disk <size>             Rootfs size in GiB, e.g. 32G or 120 (default: 32G)
      --storage <pool>          Proxmox rootfs storage pool (default: local-lvm)
      --template-storage <pool> Proxmox template storage pool (default: local)
      --tags <csv>              Comma-separated Proxmox tags (default: no-migrate)
      --gpu-rocm                Pass /dev/kfd, /dev/dri/renderD128, /dev/accel/accel0 and set memlock unlimited
      --dry-run                 Print resolved parameters and commands without making changes
      -h, --help                Show this help message

    Examples:
      provision-proxmox-lxc --dry-run ai
      provision-proxmox-lxc --proxmox-host pve-aix1pro --cores 12 --memory 45056 --disk 120G --gpu-rocm ai
    EOF
    }

    is_lxc_host() {
      local target="$1"
      local candidate
      for candidate in "''${NIXOS_LXC_HOSTS[@]}"; do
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

    proxmox_host="pve-aix1pro"
    ctid=""
    vlan=""
    bridge="vmbr0"
    cores="4"
    memory="4096"
    swap="0"
    disk="32G"
    storage="local-lvm"
    template_storage="local"
    tags="no-migrate"
    gpu_rocm=false
    dry_run=false
    host=""

    while [ "$#" -gt 0 ]; do
      case "$1" in
        --proxmox-host) proxmox_host="$2"; shift 2 ;;
        --ctid) ctid="$2"; shift 2 ;;
        --vlan) vlan="$2"; shift 2 ;;
        --bridge) bridge="$2"; shift 2 ;;
        --cores) cores="$2"; shift 2 ;;
        --memory) memory="$2"; shift 2 ;;
        --swap) swap="$2"; shift 2 ;;
        --disk) disk="$2"; shift 2 ;;
        --storage) storage="$2"; shift 2 ;;
        --template-storage) template_storage="$2"; shift 2 ;;
        --tags) tags="$2"; shift 2 ;;
        --gpu-rocm) gpu_rocm=true; shift ;;
        --dry-run) dry_run=true; shift ;;
        -h|--help) print_usage; exit 0 ;;
        -*)
          log_error "Unknown option: $1" >&2
          print_usage >&2
          exit 1
          ;;
        *)
          if [ -n "$host" ]; then
            log_error "Unexpected extra positional argument: $1" >&2
            exit 1
          fi
          host="$1"
          shift
          ;;
      esac
    done

    if [ -z "$host" ]; then
      log_error "Missing required <HOST> argument." >&2
      print_usage >&2
      exit 1
    fi

    if ! is_lxc_host "$host"; then
      log_error "'$host' is not a declared 'profile = \"proxmox-lxc\"' host (available: ''${NIXOS_LXC_HOSTS[*]:-none})." >&2
      exit 1
    fi

    disk_gb="''${disk%G}"
    disk_gb="''${disk_gb%g}"
    if ! [[ "$disk_gb" =~ ^[0-9]+$ ]]; then
      log_error "Invalid --disk size '$disk' (expected e.g. 32G or 120)." >&2
      exit 1
    fi

    static_cidr=$(nix eval --no-write-lock-file --raw \
      "$REPO#nixosConfigurations.$host.config.custom.proxmoxLxc.network.address" 2>/dev/null || true)
    static_ip=""
    if [ -n "$static_cidr" ]; then
      static_ip="''${static_cidr%%/*}"
      if [[ "$static_ip" =~ ^192\.168\.([0-9]+)\.([0-9]+)$ ]]; then
        derived_vlan="''${BASH_REMATCH[1]}"
        derived_octet="''${BASH_REMATCH[2]}"
        if [ -z "$ctid" ]; then
          ctid=$((derived_vlan * 1000 + derived_octet))
        fi
        if [ -z "$vlan" ]; then
          if [ "$derived_vlan" -eq 1 ]; then
            vlan="none"
          else
            vlan="$derived_vlan"
          fi
        fi
      fi
    fi

    if [ -z "$ctid" ]; then
      log_error "Could not derive --ctid for '$host'; pass --ctid explicitly." >&2
      exit 1
    fi
    if [ -z "$vlan" ]; then
      vlan="none"
    fi

    render_gid=""
    if [ "$gpu_rocm" = true ]; then
      render_gid=$(nix eval --no-write-lock-file --json \
        "$REPO#nixosConfigurations.$host.config.users.groups.render.gid")
    fi

    template_name="nixos-$host.tar.xz"
    remote_template_path="/var/lib/vz/template/cache/$template_name"

    net0="name=eth0,bridge=$bridge,firewall=1"
    if [ "$vlan" != "none" ]; then
      net0="$net0,tag=$vlan"
    fi

    log_info "Provisioning NixOS Proxmox LXC '$host' on $proxmox_host:"
    log_info "  CT ID: $ctid | IP: ''${static_cidr:-Proxmox-managed} | VLAN: $vlan | Bridge: $bridge"
    log_info "  Resources: $cores cores, ''${memory} MiB RAM, ''${swap} MiB swap, ''${disk_gb}G on $storage"
    log_info "  Tags: $tags | GPU/ROCm passthrough: $gpu_rocm''${render_gid:+ (render GID $render_gid)}"

    if [ "$dry_run" = true ]; then
      printf '[dry-run] nix build --no-link --print-out-paths "%s#nixosConfigurations.%s.config.system.build.tarball"\n' "$REPO" "$host"
      printf '[dry-run] scp <tarball> "%s:%s"\n' "$proxmox_host" "$remote_template_path"
    else
      if ssh -n -o BatchMode=yes -o ConnectTimeout=10 "$proxmox_host" "pct status $ctid >/dev/null 2>&1"; then
        log_error "CT $ctid already exists on $proxmox_host; aborting to avoid overwriting it." >&2
        exit 1
      fi

      if [ "$gpu_rocm" = true ]; then
        gtt_bytes=$(ssh -n -o BatchMode=yes -o ConnectTimeout=10 "$proxmox_host" \
          'cat /sys/class/drm/card*/device/mem_info_gtt_total 2>/dev/null | head -n 1' || true)
        if [[ "$gtt_bytes" =~ ^[0-9]+$ ]]; then
          gtt_mib=$((gtt_bytes / 1024 / 1024))
          if [ "$gtt_mib" -lt "$memory" ]; then
            log_warn "$proxmox_host AMDGPU GTT is ''${gtt_mib} MiB (< container memory ''${memory} MiB); raise it with: just setup-pve-node --name $proxmox_host --no-upgrade --no-register --amdgpu-gtt 49152 $proxmox_host && update-homelab -r $proxmox_host"
          fi
        fi
      fi

      log_info "Building NixOS LXC tarball for '$host'..."
      tarball_dir=$(nix build --no-link --no-write-lock-file --print-out-paths \
        "$REPO#nixosConfigurations.$host.config.system.build.tarball")
      tarball_file=$(find "$tarball_dir/tarball" -maxdepth 1 -name '*.tar.xz' | head -n 1)
      if [ -z "$tarball_file" ] || [ ! -f "$tarball_file" ]; then
        log_error "Could not locate built .tar.xz inside $tarball_dir/tarball." >&2
        exit 1
      fi

      log_info "Uploading $(basename "$tarball_file") to $proxmox_host:$remote_template_path..."
      scp "$tarball_file" "$proxmox_host:$remote_template_path"
    fi

    pct_cmd="pct create $ctid '$template_storage:vztmpl/$template_name'"
    pct_cmd="$pct_cmd --hostname '$host' --unprivileged 1 --ostype unmanaged"
    pct_cmd="$pct_cmd --features nesting=1 --onboot 1"
    pct_cmd="$pct_cmd --cores $cores --memory $memory --swap $swap"
    pct_cmd="$pct_cmd --rootfs '$storage:$disk_gb' --net0 '$net0'"
    if [ -n "$tags" ]; then
      pct_cmd="$pct_cmd --tags '$tags'"
    fi
    if [ "$gpu_rocm" = true ]; then
      pct_cmd="$pct_cmd --dev0 '/dev/kfd,gid=$render_gid'"
      pct_cmd="$pct_cmd --dev1 '/dev/dri/renderD128,gid=$render_gid'"
      pct_cmd="$pct_cmd --dev2 '/dev/accel/accel0,gid=$render_gid'"
    fi

    log_info "Creating CT $ctid on $proxmox_host..."
    run_proxmox "$pct_cmd"

    if [ "$gpu_rocm" = true ]; then
      log_info "Enabling unlimited locked memory (lxc.prlimit.memlock: unlimited) for CT $ctid..."
      run_proxmox "grep -q '^lxc.prlimit.memlock:' /etc/pve/lxc/$ctid.conf || printf 'lxc.prlimit.memlock: unlimited\n' >> /etc/pve/lxc/$ctid.conf"
    fi

    log_info "Starting CT $ctid..."
    run_proxmox "pct start $ctid"

    if [ "$dry_run" = true ]; then
      log_info "[dry-run] Would wait for SSH on ''${static_ip:-<ip>} and scan ECDSA P-384 host key."
      exit 0
    fi

    if [ -n "$static_ip" ]; then
      log_info "Waiting for SSH on $static_ip:22..."
      host_key=""
      for _ in $(seq 1 30); do
        host_key=$(ssh-keyscan -T 3 -t ecdsa "$static_ip" 2>/dev/null | awk '!/^#/ && NF >= 3 {print $2 " " $3; exit}' || true)
        if [ -n "$host_key" ]; then
          break
        fi
        sleep 2
      done

      if [ -n "$host_key" ]; then
        log_success "CT $ctid ($host) is online! Add this ECDSA P-384 host key to secrets/keys.nix (keys.systems.\"$host\"):"
        printf '\n  %s = "%s";\n\n' "$host" "$host_key"
      else
        log_warn "CT $ctid started, but SSH key scan on $static_ip timed out. Inspect via: ssh $proxmox_host 'pct exec $ctid -- systemctl status sshd'"
      fi
    else
      log_success "CT $ctid ($host) started."
    fi
  '';
}
