{
  pkgs,
  config_path,
  logHelpers,
  ...
}:

let
  keys = import ../../secrets/keys.nix;
  userPublicKeys = builtins.attrValues (keys.users or { });
in
pkgs.writeShellApplication {
  name = "setup-proxmox-node";

  runtimeInputs = [
    pkgs.coreutils
    pkgs.gawk
    pkgs.git
    pkgs.nix
    pkgs.openssh
    pkgs.python3
  ];

  text = ''
    ${logHelpers}

    REPO="${config_path}"
    USER_PUBKEYS=(${pkgs.lib.concatMapStringsSep " " pkgs.lib.escapeShellArg userPublicKeys})

    print_usage() {
      cat <<EOF
    Usage: setup-proxmox-node [OPTIONS] <TARGET_IP_OR_HOST>

    Idempotent post-install onboarding for a fresh bare-metal Proxmox VE node:
      1. Installs workstation ECDSA P-384 SSH keys from secrets/keys.nix into
         /root/.ssh/authorized_keys (preserving Proxmox's /etc/pve symlink)
      2. Disables Enterprise APT repos and enables pve-no-subscription
         (plus ceph-tentacle/ceph-squid no-subscription when --ceph is passed)
      3. Runs 'apt-get update && apt-get full-upgrade -y' (unless --no-upgrade)
      4. Enables fstrim.timer and checks chronyc time synchronization
      5. Ensures vmbr0 is VLAN-aware (bridge-vlan-aware yes, bridge-vids 2-4094)
      6. Optionally configures AMDGPU unified-memory GTT ceiling (amdgpu.gttsize &
         ttm.pages_limit) in GRUB or systemd-boot when --amdgpu-gtt is passed
      7. Upgrades the SSH host key to ECDSA P-384 (refuses if already clustered),
         writes /etc/ssh/sshd_config.d/99-homelab-hardening.conf, validates via
         'sshd -t', and reloads ssh
      8. Switches $REPO to 'feat/add-<node>' if currently on main/master,
         registers the node's ECDSA P-384 host key in $REPO/secrets/keys.nix
         (auto-deriving its SSH alias, knownHosts, and update-homelab entry),
         and commits/pushes via 'git lazy' when the worktree has no other edits
         (skip with --no-register)

    Options:
      --name <alias>           Logical fleet node name (e.g. pve-n17; defaults to the
                               target's static hostname prefixed with 'pve-')
      --ceph                   Also configure the Ceph no-subscription repository
      --amdgpu-gtt <MiB|auto>  Set AMDGPU dynamic GTT ceiling (amdgpu.gttsize &
                               ttm.pages_limit) in GRUB or systemd-boot; 'auto' sets
                               MemTotal - 4096 MiB (e.g. 49152 for 48 GiB)
      --no-upgrade             Skip 'apt-get full-upgrade -y'
      --no-register            Do not edit $REPO/secrets/keys.nix (print snippet instead)
      --dry-run                Print planned onboarding steps without modifying anything
      -h, --help               Show this help message

    Examples:
      setup-proxmox-node --dry-run --name pve-n17 --ceph 192.168.50.11
      setup-proxmox-node --name pve-n17 --ceph 192.168.50.11
      setup-proxmox-node --name pve-aix1pro --no-upgrade --no-register --amdgpu-gtt 49152 pve-aix1pro
      setup-proxmox-node --name pve-n150 --no-upgrade pve-n150
    EOF
    }

    node_name=""
    enable_ceph=false
    amdgpu_gtt=""
    run_upgrade=true
    register_in_repo=true
    dry_run=false
    target=""

    while [ "$#" -gt 0 ]; do
      case "$1" in
        --name)
          node_name="$2"
          shift 2
          ;;
        --ceph)
          enable_ceph=true
          shift
          ;;
        --amdgpu-gtt)
          amdgpu_gtt="$2"
          shift 2
          ;;
        --no-upgrade)
          run_upgrade=false
          shift
          ;;
        --no-register)
          register_in_repo=false
          shift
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
          if [ -n "$target" ]; then
            log_error "Expected a single <TARGET_IP_OR_HOST> argument, got extra argument: $1"
            exit 1
          fi
          target="$1"
          shift
          ;;
      esac
    done

    if [ -z "$target" ]; then
      log_error "Missing required <TARGET_IP_OR_HOST> argument."
      print_usage
      exit 1
    fi

    if [ -n "$amdgpu_gtt" ] && [ "$amdgpu_gtt" != "auto" ] && ! [[ "$amdgpu_gtt" =~ ^[0-9]+$ ]]; then
      log_error "Invalid --amdgpu-gtt value '$amdgpu_gtt' (expected integer MiB like 49152, or 'auto')."
      exit 1
    fi

    if [ "''${#USER_PUBKEYS[@]}" -eq 0 ]; then
      log_error "No workstation SSH public keys found in secrets/keys.nix (keys.users)."
      exit 1
    fi

    printf "%b==> [INFO]%b %bProxmox Node Onboarding Plan:%b\n" "$BLUE" "$RESET" "$BOLD" "$RESET"
    printf '  Target:         root@%s\n' "$target"
    printf '  Fleet name:     %s\n' "''${node_name:-<auto-detect>}"
    printf '  Workstation keys: %d key(s) from secrets/keys.nix\n' "''${#USER_PUBKEYS[@]}"
    printf '  Ceph repo:      %s\n' "$enable_ceph"
    printf '  AMDGPU GTT:     %s\n' "''${amdgpu_gtt:-unchanged}"
    printf '  APT upgrade:    %s\n' "$run_upgrade"
    printf '  Auto-register:  %s (%s/secrets/keys.nix)\n' "$register_in_repo" "$REPO"

    if [ "$dry_run" = true ]; then
      log_info "[dry-run] Would install ''${#USER_PUBKEYS[@]} workstation SSH key(s) into /root/.ssh/authorized_keys on root@$target"
      log_info "[dry-run] Would disable pve-enterprise/ceph enterprise repos and write /etc/apt/sources.list.d/proxmox.sources"
      if [ "$enable_ceph" = true ]; then
        log_info "[dry-run] Would write /etc/apt/sources.list.d/ceph-no-subscription.sources"
      fi
      if [ "$run_upgrade" = true ]; then
        log_info "[dry-run] Would run apt-get update && apt-get full-upgrade -y"
      fi
      log_info "[dry-run] Would enable fstrim.timer, check chronyc tracking, and ensure vmbr0 is VLAN-aware"
      if [ -n "$amdgpu_gtt" ]; then
        log_info "[dry-run] Would set amdgpu.gttsize=$amdgpu_gtt and matching ttm.pages_limit in GRUB or systemd-boot and refresh bootloader"
      fi
      log_info "[dry-run] Would ensure ECDSA P-384 host key (skipping if /etc/pve/corosync.conf exists) and harden sshd"
      if [ "$register_in_repo" = true ]; then
        log_info "[dry-run] Would switch $REPO off main to feat/add-''${node_name:-<auto-detect>} (if on main), upsert externalHosts.\"''${node_name:-<auto-detect>}\" in $REPO/secrets/keys.nix, and run git lazy"
      else
        log_info "[dry-run] Would print secrets/keys.nix snippet (--no-register)"
      fi
      exit 0
    fi

    keys_payload=""
    for pubkey in "''${USER_PUBKEYS[@]}"; do
      keys_payload="''${keys_payload}''${pubkey}"$'\n'
    done
    encoded_keys=$(printf '%s' "$keys_payload" | base64 -w 0)

    log_info "Ensuring workstation SSH keys are authorized on root@$target..."
    key_install_cmd="
      set -euo pipefail
      mkdir -p /root/.ssh
      chmod 700 /root/.ssh
      touch /root/.ssh/authorized_keys
      chmod 600 /root/.ssh/authorized_keys
      printf '%s' '$encoded_keys' | base64 -d | while IFS= read -r key; do
        [ -n \"\$key\" ] || continue
        grep -qxF \"\$key\" /root/.ssh/authorized_keys || printf '%s\n' \"\$key\" >> /root/.ssh/authorized_keys
      done
    "

    if ssh -n -o BatchMode=yes -o ConnectTimeout=5 -o StrictHostKeyChecking=accept-new "root@$target" "$key_install_cmd" 2>/dev/null; then
      log_success "Workstation SSH keys verified (passwordless)."
    else
      log_info "Passwordless SSH not active yet; prompting once for root@$target password..."
      ssh -o ConnectTimeout=10 -o StrictHostKeyChecking=accept-new "root@$target" "$key_install_cmd"
      if ! ssh -n -o BatchMode=yes -o ConnectTimeout=5 -o StrictHostKeyChecking=accept-new "root@$target" true; then
        log_error "Key-based SSH verification failed after key install; aborting before hardening sshd."
        exit 1
      fi
      log_success "Workstation SSH keys installed and passwordless login verified."
    fi

    IFS= read -r -d "" remote_setup_script <<'EOF' || true
    set -euo pipefail

    ENABLE_CEPH="$1"
    RUN_UPGRADE="$2"
    AMDGPU_GTT="$3"

    # shellcheck disable=SC1091
    . /etc/os-release
    CODENAME="''${VERSION_CODENAME:-trixie}"

    echo "==> Configuring Proxmox APT repositories ($CODENAME)..."
    for enterprise_file in /etc/apt/sources.list.d/pve-enterprise.sources /etc/apt/sources.list.d/ceph.sources; do
      if [ -f "$enterprise_file" ]; then
        awk '
          BEGIN { RS = ""; ORS = "\n\n" }
          {
            if ($0 ~ /(^|\n)Enabled:[[:space:]]*/) {
              gsub(/(^|\n)Enabled:[^\n]*/, "\nEnabled: no")
              sub(/^\n/, "")
            } else {
              $0 = $0 "\nEnabled: no"
            }
            print
          }
        ' "$enterprise_file" > "$enterprise_file.tmp"
        mv "$enterprise_file.tmp" "$enterprise_file"
      fi
    done

    for legacy_list in /etc/apt/sources.list.d/pve-enterprise.list /etc/apt/sources.list.d/ceph.list; do
      if [ -f "$legacy_list" ]; then
        sed -i 's/^[[:space:]]*deb /# deb /' "$legacy_list"
      fi
    done

    cat > /etc/apt/sources.list.d/proxmox.sources <<SRC
    Types: deb
    URIs: http://download.proxmox.com/debian/pve
    Suites: ''${CODENAME}
    Components: pve-no-subscription
    Signed-By: /usr/share/keyrings/proxmox-archive-keyring.gpg
    SRC

    if [ "$ENABLE_CEPH" = "true" ]; then
      ceph_release="ceph-tentacle"
      if [ "$CODENAME" = "bookworm" ]; then
        ceph_release="ceph-squid"
      fi
      cat > /etc/apt/sources.list.d/ceph-no-subscription.sources <<SRC
    Types: deb
    URIs: http://download.proxmox.com/debian/''${ceph_release}
    Suites: ''${CODENAME}
    Components: no-subscription
    Signed-By: /usr/share/keyrings/proxmox-archive-keyring.gpg
    SRC
    fi

    if [ "$RUN_UPGRADE" = "true" ]; then
      echo "==> Running apt-get update && full-upgrade..."
      apt-get -o DPkg::Lock::Timeout=60 update
      env DEBIAN_FRONTEND=noninteractive apt-get \
        -o DPkg::Lock::Timeout=60 \
        -o Dpkg::Options::=--force-confdef \
        -o Dpkg::Options::=--force-confold \
        full-upgrade -y
    fi

    echo "==> Enabling fstrim.timer and checking chrony..."
    systemctl enable --now fstrim.timer
    chronyc tracking 2>/dev/null | grep -E '^(Stratum|System time|Leap status)' || true

    echo "==> Checking vmbr0 VLAN awareness..."
    if [ -f /etc/network/interfaces ] && grep -q '^iface vmbr0 ' /etc/network/interfaces; then
      if ! awk '/^iface vmbr0 /{in_br=1; next} /^[^ \t]/{in_br=0} in_br && /bridge-vlan-aware[[:space:]]+yes/{found=1} END{exit !found}' /etc/network/interfaces; then
        cp /etc/network/interfaces /etc/network/interfaces.pre-vlan-aware.bak
        awk '
          /^iface vmbr0 / { in_br = 1; print; next }
          in_br && (/^[[:space:]]*$/ || /^[^ \t]/) {
            print "\tbridge-vlan-aware yes"
            print "\tbridge-vids 2-4094"
            in_br = 0
          }
          { print }
          END {
            if (in_br) {
              print "\tbridge-vlan-aware yes"
              print "\tbridge-vids 2-4094"
            }
          }
        ' /etc/network/interfaces.pre-vlan-aware.bak > /etc/network/interfaces
        ifreload -a
        echo "Enabled bridge-vlan-aware on vmbr0 and reloaded interfaces."
      else
        echo "vmbr0 is already VLAN-aware."
      fi
    fi

    if [ -n "$AMDGPU_GTT" ]; then
      if [ "$AMDGPU_GTT" = "auto" ]; then
        gtt_mib=$(( $(awk '/^MemTotal:/ {print $2}' /proc/meminfo) / 1024 - 4096 ))
      else
        gtt_mib="$AMDGPU_GTT"
      fi
      ttm_pages=$(( gtt_mib * 256 ))
      echo "==> Configuring AMDGPU GTT ceiling (''${gtt_mib} MiB, ttm.pages_limit=''${ttm_pages})..."
      if [ -f /etc/kernel/proxmox-boot-uuids ]; then
        touch /etc/kernel/cmdline
        cleaned=$(sed -E 's/[[:space:]]*amdgpu\.gttsize=[^[:space:]]+//g; s/[[:space:]]*ttm\.pages_limit=[^[:space:]]+//g; s/^[[:space:]]+//; s/[[:space:]]+$//' /etc/kernel/cmdline)
        desired="''${cleaned:+$cleaned }amdgpu.gttsize=''${gtt_mib} ttm.pages_limit=''${ttm_pages}"
        if [ "$(cat /etc/kernel/cmdline)" != "$desired" ]; then
          printf '%s\n' "$desired" > /etc/kernel/cmdline
          proxmox-boot-tool refresh
          echo "Updated /etc/kernel/cmdline and refreshed systemd-boot."
        else
          echo "/etc/kernel/cmdline already configured for amdgpu.gttsize=''${gtt_mib}."
        fi
      elif [ -f /etc/default/grub ]; then
        current_val=$(sed -nE 's/^GRUB_CMDLINE_LINUX_DEFAULT="(.*)"$/\1/p' /etc/default/grub | head -n 1)
        cleaned=$(printf '%s' "$current_val" | sed -E 's/[[:space:]]*amdgpu\.gttsize=[^[:space:]]+//g; s/[[:space:]]*ttm\.pages_limit=[^[:space:]]+//g; s/^[[:space:]]+//; s/[[:space:]]+$//')
        desired="''${cleaned:+$cleaned }amdgpu.gttsize=''${gtt_mib} ttm.pages_limit=''${ttm_pages}"
        if [ "$current_val" != "$desired" ]; then
          cp /etc/default/grub /etc/default/grub.pre-amdgpu-gtt.bak
          if grep -q '^GRUB_CMDLINE_LINUX_DEFAULT=' /etc/default/grub; then
            sed -i -E "s|^GRUB_CMDLINE_LINUX_DEFAULT=.*|GRUB_CMDLINE_LINUX_DEFAULT=\"''${desired}\"|" /etc/default/grub
          else
            printf 'GRUB_CMDLINE_LINUX_DEFAULT="%s"\n' "$desired" >> /etc/default/grub
          fi
          update-grub
          echo "Updated /etc/default/grub and regenerated grub.cfg."
        else
          echo "/etc/default/grub already configured for amdgpu.gttsize=''${gtt_mib}."
        fi
      else
        echo "WARN: Neither /etc/kernel/proxmox-boot-uuids nor /etc/default/grub found; skipping GTT config." >&2
      fi
    fi

    echo "==> Checking SSH host key (ECDSA P-384) and hardening sshd..."
    key_bits=""
    if [ -f /etc/ssh/ssh_host_ecdsa_key.pub ]; then
      key_bits=$(ssh-keygen -lf /etc/ssh/ssh_host_ecdsa_key.pub | awk '{print $1}')
    fi
    if [ "$key_bits" != "384" ]; then
      if [ -f /etc/pve/corosync.conf ]; then
        echo "WARN: Node is already part of a Proxmox cluster (/etc/pve/corosync.conf exists); skipping ECDSA P-384 host key rotation." >&2
      else
        rm -f /etc/ssh/ssh_host_ecdsa_key /etc/ssh/ssh_host_ecdsa_key.pub
        ssh-keygen -q -t ecdsa -b 384 -N "" -f /etc/ssh/ssh_host_ecdsa_key
        echo "Generated new ECDSA P-384 SSH host key."
      fi
    fi

    node_name=$(hostname -s)
    node_known_hosts="/etc/pve/nodes/$node_name/ssh_known_hosts"
    if [ -d "/etc/pve/nodes/$node_name" ] && [ -f /etc/ssh/ssh_host_ecdsa_key.pub ]; then
      ecdsa_host_key=$(awk '{print $1 " " $2}' /etc/ssh/ssh_host_ecdsa_key.pub)
      if [ ! -f "$node_known_hosts" ] || ! grep -Fqx "$node_name $ecdsa_host_key" "$node_known_hosts"; then
        printf '%s %s\n' "$node_name" "$ecdsa_host_key" > "$node_known_hosts"
        echo "Synced $node_known_hosts with ECDSA P-384 host key."
      fi
    fi

    mkdir -p /etc/ssh/sshd_config.d
    cat > /etc/ssh/sshd_config.d/99-homelab-hardening.conf <<SSHD
    PasswordAuthentication no
    PermitRootLogin prohibit-password
    PubkeyAuthentication yes
    SSHD

    sshd -t
    systemctl reload ssh
    EOF

    log_info "Applying Proxmox node onboarding configuration on root@$target..."
    printf '%s\n' "$remote_setup_script" | ssh -o BatchMode=yes -o ConnectTimeout=10 -o StrictHostKeyChecking=accept-new "root@$target" \
      bash -s -- "$enable_ceph" "$run_upgrade" "$amdgpu_gtt"

    remote_meta=$(
      ssh -o BatchMode=yes -o ConnectTimeout=10 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null "root@$target" \
        bash -s -- "$amdgpu_gtt" <<'META'
        amdgpu_gtt="$1"
        h=$(hostnamectl --static)
        k=$(awk '{print $1 " " $2}' /etc/ssh/ssh_host_ecdsa_key.pub 2>/dev/null || true)
        r="no"
        [ -f /var/run/reboot-required ] && r="yes"
        if [ -n "$amdgpu_gtt" ]; then
          if [ "$amdgpu_gtt" = "auto" ]; then
            expected_gtt=$(( $(awk '/^MemTotal:/ {print $2}' /proc/meminfo) / 1024 - 4096 ))
          else
            expected_gtt="$amdgpu_gtt"
          fi
          if ! grep -qw "amdgpu.gttsize=$expected_gtt" /proc/cmdline; then
            r="yes"
          fi
        fi
        printf "%s\t%s\t%s\n" "$h" "$r" "$k"
    META
    )

    IFS=$'\t' read -r remote_hostname reboot_flag ecdsa_host_key <<<"$remote_meta"
    if [ -z "$node_name" ]; then
      case "$remote_hostname" in
        pve-*) node_name="$remote_hostname" ;;
        *) node_name="pve-$remote_hostname" ;;
      esac
    fi

    echo ""
    log_success "Onboarding complete for '$node_name' (target: $target)."
    if [ "$reboot_flag" = "yes" ]; then
      log_warn "Reboot required on $target to activate kernel/OS updates (run: update-homelab -r $node_name)."
    fi

    echo ""
    keys_file="$REPO/secrets/keys.nix"
    if [ "$register_in_repo" = true ] && [ -n "$ecdsa_host_key" ] && [ -f "$keys_file" ]; then
      current_branch=$(git -C "$REPO" symbolic-ref --short HEAD 2>/dev/null || true)
      if [ "$current_branch" = "main" ] || [ "$current_branch" = "master" ]; then
        target_branch="feat/add-$node_name"
        if git -C "$REPO" show-ref --verify --quiet "refs/heads/$target_branch"; then
          git -C "$REPO" switch "$target_branch"
        else
          git -C "$REPO" switch -c "$target_branch"
        fi
        log_info "Switched $REPO from '$current_branch' to '$target_branch'."
      fi

      python3 - "$keys_file" "$node_name" "$ecdsa_host_key" <<'PY'
    import pathlib
    import re
    import sys

    keys_path = pathlib.Path(sys.argv[1])
    node_name = sys.argv[2]
    host_key = sys.argv[3]

    content = keys_path.read_text(encoding="utf-8")
    block_match = re.search(r"(externalHosts\s*=\s*\{)(.*?)(\n  \};)", content, re.DOTALL)
    if not block_match:
      sys.stderr.write(f"Could not locate externalHosts block in {keys_path}\n")
      sys.exit(1)

    prefix, body, suffix = block_match.groups()
    formatted_entry = f'    "{node_name}" =\n      "{host_key}";'
    entry_pattern = re.compile(
      rf'(?m)^[ \t]*"?{re.escape(node_name)}"?[ \t]*=[ \t\n]*"[^"]*";'
    )

    if entry_pattern.search(body):
      new_body = entry_pattern.sub(lambda _: formatted_entry, body, count=1)
    else:
      new_body = body.rstrip("\n") + "\n" + formatted_entry

    updated = content[: block_match.start()] + prefix + new_body + suffix + content[block_match.end() :]
    keys_path.write_text(updated, encoding="utf-8")
    PY
      log_success "Updated $keys_file (externalHosts.\"$node_name\")."
      log_info "SSH alias (ssh $node_name), knownHosts, and update-homelab are auto-derived from secrets/keys.nix."

      active_branch=$(git -C "$REPO" symbolic-ref --short HEAD 2>/dev/null || true)
      other_dirty=$(git -C "$REPO" status --porcelain | awk '$2 != "secrets/keys.nix" {print}' || true)
      if git -C "$REPO" diff --quiet -- secrets/keys.nix; then
        log_info "secrets/keys.nix already matches '$node_name'; skipping commit/push."
      elif [ "$active_branch" = "main" ] || [ "$active_branch" = "master" ] || [ -z "$active_branch" ]; then
        log_warn "Refusing to auto-push on '$active_branch'; commit and push secrets/keys.nix manually."
      elif [ -n "$other_dirty" ]; then
        log_warn "Other uncommitted changes detected in $REPO; skipping auto 'git lazy' so unrelated edits aren't staged."
        printf "Review 'git -C %s status' and commit manually: git lazy \"feat(proxmox): onboard %s\"\n" "$REPO" "$node_name"
      else
        log_info "Committing and pushing '$active_branch' via 'git lazy'..."
        git -C "$REPO" lazy "feat(proxmox): onboard $node_name"
        log_success "Pushed branch '$active_branch' (feat(proxmox): onboard $node_name)."
      fi

      printf "\nNext:\n  1. Add UniFi Local DNS (%s.home.arpa -> %s)\n  2. Merge the MR for '%s' and run 'nrs'\n" "$node_name" "$target" "$active_branch"
    else
      log_info "Add this entry to $keys_file (under externalHosts) — ssh.nix and update-homelab.nix auto-derive pve-* nodes:"
      printf '\n  "%s" =\n    "%s";\n' "$node_name" "$ecdsa_host_key"
      printf "\nThen add UniFi Local DNS (%s.home.arpa -> %s) and run 'nrs'.\n" "$node_name" "$target"
    fi
  '';
}
