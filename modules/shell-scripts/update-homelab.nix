{
  pkgs,
  config_path,
  hosts ? { },
  logHelpers,
  buildNixosRebootReasonsSnippet,
  ...
}:

let
  keys = import ../../secrets/keys.nix;
  externalHosts = keys.externalHosts or { };
  nixServerHosts = builtins.sort builtins.lessThan (
    builtins.attrNames (pkgs.lib.filterAttrs (_: info: (info.role or "workstation") == "server") hosts)
  );
  defaultAptHosts = builtins.sort builtins.lessThan (
    pkgs.lib.filter (
      name: (pkgs.lib.hasPrefix "pve-" name || name == "pbs") && !(builtins.elem name nixServerHosts)
    ) (builtins.attrNames externalHosts)
  );
  defaultHosts = defaultAptHosts ++ nixServerHosts;
  nixosRebootReasonsSnippet = buildNixosRebootReasonsSnippet "/run/current-system";
in
pkgs.writeShellApplication {
  name = "update-homelab";

  runtimeInputs = [
    pkgs.coreutils
    pkgs.gawk
    pkgs.jq
    pkgs.libnotify
    pkgs.nix
    pkgs.nixos-rebuild-ng
    pkgs.openssh
    pkgs.util-linux
  ];

  text = ''
    ${logHelpers}

    REPO="${config_path}"
    NIXOS_HOSTS=(${pkgs.lib.concatMapStringsSep " " pkgs.lib.escapeShellArg nixServerHosts})
    DEFAULT_HOSTS=(${pkgs.lib.concatMapStringsSep " " pkgs.lib.escapeShellArg defaultHosts})

    work_dir=$(mktemp -d)
    trap 'rm -rf "$work_dir"' EXIT

    print_usage() {
      cat <<EOF
    Usage: update-homelab [OPTIONS] [HOST...]

    Check and update Debian/Ubuntu homelab hosts (apt) and NixOS server VMs
    (nixos-rebuild --target-host) over SSH.

    Default behavior (no arguments):
      1. Host probes run in parallel over SSH (and NixOS flake eval runs concurrently).
      2. Debian/Ubuntu hosts: pre-checks passwordlessly via 'apt-get -s upgrade'
         (using the host's apt-daily cache), skips hosts with 0 actionable
         upgrades (including phased/held-back packages), and runs apt-get update,
         upgrade -y, and autoremove -y only when packages are ready to install.
      3. NixOS server VMs: compares /run/current-system against the local flake
         evaluation ($REPO), batches outdated builds in a single 'nix build',
         and deploys with 'nixos-rebuild switch --store-path --target-host --sudo'.
      4. Non-interactive updates (root or passwordless sudo) run in parallel with
         buffered per-host logs; hosts requiring an interactive sudo password run
         sequentially in the foreground.
      - Never runs dist-upgrade/full-upgrade (major apt upgrades remain manual)
      - Never reboots hosts automatically (reminds you which hosts have a pending reboot)
      - Never updates or reboots TrueNAS (managed via WebUI and doco-cd + Renovate)

    Default hosts: ''${DEFAULT_HOSTS[*]:-none}
    NixOS server hosts: ''${NIXOS_HOSTS[*]:-none}

    Options:
      -c,  --check        Read-only status check (apt/NixOS updates and reboot flags)
      -i,  --interactive  Prompt [y/N] before applying updates to each host
      -r,  --reboot       Reboot-only mode: reboot the specified host(s); drains Proxmox hypervisors (live-migrates + restores on same-vendor peers; cold-migrates without restore across CPU vendors; shuts down no-migrate/ha guests; cannot be combined with other flags)
      -ra, --reboot-all   Reboot-only mode: reboot all default hosts with a pending reboot (guest VMs in parallel, then Proxmox hypervisors rolling one-by-one with vendor-aware drain)
      --inline            Run directly in the current terminal instead of background + live notifications
      -h,  --help         Show this help message

    Examples:
      update-homelab --check                  # Inspect pending updates and NixOS drift
      update-homelab                          # Update default hosts (apt + NixOS)
      update-homelab -i pve-n150 ssh-jump     # Update specific hosts with per-host [y/N] prompt
      update-homelab -r pve-n150              # Drain, reboot, and restore pve-n150
      update-homelab -ra                      # Reboot pending guests in parallel, then rolling-reboot pending hypervisors
    EOF
    }

    summarize_hosts() {
      local count="$#"
      local out=""
      local shown=0
      local host
      if [ "$count" -eq 0 ]; then
        return 0
      fi
      for host in "$@"; do
        if [ "$shown" -ge 3 ]; then
          break
        fi
        if [ -n "$out" ]; then
          out="$out, $host"
        else
          out="$host"
        fi
        shown=$((shown + 1))
      done
      if [ "$count" -gt 3 ]; then
        printf '%s (+%d more)' "$out" $((count - 3))
      else
        printf '%s' "$out"
      fi
    }

    pluralize_hosts() {
      if [ "$1" -eq 1 ]; then
        printf '1 host'
      else
        printf '%d hosts' "$1"
      fi
    }

    notify_status() {
      local urgency="$1"
      local phase="$2"
      local body="$3"
      local icon="/run/current-system/sw/share/icons/hicolor/scalable/apps/nix-snowflake.svg"
      if [ "$notify_enabled" != true ]; then
        return 0
      fi
      if [ "$urgency" = "critical" ]; then
        icon="dialog-error"
      elif [ ! -r "$icon" ]; then
        icon="nix-snowflake"
      fi
      notify-send \
        -u "$urgency" \
        -i "$icon" \
        -a "update-homelab" \
        -h "string:x-canonical-private-synchronous:update-homelab" \
        "Homelab Update · $phase" \
        "$body" 2>/dev/null || true
    }

    is_nixos_host() {
      local target="$1"
      local nix_host
      for nix_host in "''${NIXOS_HOSTS[@]}"; do
        if [ "$nix_host" = "$target" ]; then
          return 0
        fi
      done
      return 1
    }

    short_store_hash() {
      local store_path="$1"
      local base_name
      base_name=$(basename "$store_path")
      printf '%s\n' "''${base_name:0:8}"
    }

    probe_nixos_host_status() {
      local host="$1"
      local probe_tmp
      local ssh_pid
      local eval_pid
      local ssh_rc=0
      local eval_rc=0
      local reboot_needed
      local reboot_reasons
      local remote_system
      local noninteractive_root
      local local_system
      local short_remote
      local short_local
      local reboot_suffix=""

      probe_tmp=$(mktemp -d "$work_dir/nixos_probe.XXXXXX")

      ssh -n -o BatchMode=yes -o ConnectTimeout=5 "$host" '
        [ -e /etc/NIXOS ] || exit 1
        current_system=$(readlink -f /run/current-system)
        ${nixosRebootReasonsSnippet}
        noninteractive_root="no"
        if [ "$(id -u)" -eq 0 ] || sudo -n true 2>/dev/null; then
          noninteractive_root="yes"
        fi
        if [ -n "$reboot_reasons" ]; then
          printf "yes\t%s\t%s\t%s\n" "$reboot_reasons" "$current_system" "$noninteractive_root"
        else
          printf "no\t-\t%s\t%s\n" "$current_system" "$noninteractive_root"
        fi
      ' >"$probe_tmp/ssh.out" 2>/dev/null &
      ssh_pid=$!

      nix eval --no-write-lock-file --raw \
        "$REPO#nixosConfigurations.$host.config.system.build.toplevel.outPath" \
        >"$probe_tmp/eval.out" 2>/dev/null &
      eval_pid=$!

      wait "$ssh_pid" || ssh_rc=$?
      wait "$eval_pid" || eval_rc=$?

      if [ "$ssh_rc" -ne 0 ] || [ "$eval_rc" -ne 0 ]; then
        return 1
      fi

      IFS=$'\t' read -r reboot_needed reboot_reasons remote_system noninteractive_root <"$probe_tmp/ssh.out"
      local_system=$(cat "$probe_tmp/eval.out")

      if [ -z "$remote_system" ] || [ -z "$local_system" ]; then
        return 1
      fi

      if [ "$reboot_needed" = "yes" ] && [ "$reboot_reasons" != "-" ]; then
        reboot_suffix="; reboot: $reboot_reasons"
      fi

      short_remote=$(short_store_hash "$remote_system")
      if [ "$remote_system" = "$local_system" ]; then
        printf "up-to-date\t%s\t%s%s\t%s\t%s\n" "$reboot_needed" "$short_remote" "$reboot_suffix" "$local_system" "$noninteractive_root"
      else
        short_local=$(short_store_hash "$local_system")
        printf "outdated\t%s\t%s -> %s%s\t%s\t%s\n" "$reboot_needed" "$short_remote" "$short_local" "$reboot_suffix" "$local_system" "$noninteractive_root"
      fi
    }

    probe_host_status() {
      local host="$1"
      local probe_script
      local encoded_probe_script

      IFS= read -r -d "" probe_script <<'EOF' || true
    set -o pipefail
    reboot_needed="no"
    [ -f /var/run/reboot-required ] && reboot_needed="yes"
    noninteractive_root="no"
    if [ "$(id -u)" -eq 0 ] || sudo -n true 2>/dev/null; then
      noninteractive_root="yes"
    fi
    LC_ALL=C apt-get -s upgrade 2>/dev/null | awk -v reboot_needed="$reboot_needed" -v noninteractive_root="$noninteractive_root" '
      /^Inst / {
        count++
        list = (list == "" ? $2 : list ", " $2)
      }
      /not upgraded\.$/ {
        for (i = 1; i <= NF; i++) {
          if ($i == "not" && $(i + 1) ~ /^upgraded/) {
            held = $(i - 1) + 0
          }
        }
      }
      END {
        printf "%d\t%d\t%s\t%s\t%s\n", count + 0, held + 0, reboot_needed, (list == "" ? "-" : list), noninteractive_root
      }
    '
    EOF
      encoded_probe_script=$(printf '%s' "$probe_script" | base64 -w 0)

      ssh -n -o BatchMode=yes -o ConnectTimeout=5 "$host" \
        "bash -c \"\$(printf '%s' '$encoded_probe_script' | base64 -d)\"" 2>/dev/null
    }

    run_parallel_probes() {
      local idx
      local host
      local pid
      local pids=()

      for idx in "''${!active_hosts[@]}"; do
        host="''${active_hosts[$idx]}"
        (
          rc=0
          if is_nixos_host "$host"; then
            probe_nixos_host_status "$host" || rc=$?
          else
            probe_host_status "$host" || rc=$?
          fi
          printf '%s\n' "$rc" >"$work_dir/probe.$idx.rc"
          exit "$rc"
        ) >"$work_dir/probe.$idx.out" 2>/dev/null &
        pids+=("$!")
      done

      for pid in "''${pids[@]}"; do
        wait "$pid" || true
      done
    }

    update_single_nixos_host_store_path() {
      local host="$1"
      local store_path="$2"
      local batch_mode="$3"

      if [ "$batch_mode" = "true" ]; then
        NIX_SSHOPTS="''${NIX_SSHOPTS:+$NIX_SSHOPTS }-o BatchMode=yes -o ConnectTimeout=5" \
          nixos-rebuild switch --store-path "$store_path" --target-host "$host" --sudo --no-reexec </dev/null
      else
        log_info "Deploying NixOS configuration to $host..."
        nixos-rebuild switch --store-path "$store_path" --target-host "$host" --sudo --no-reexec
      fi
    }

    update_single_apt_host() {
      local host="$1"
      local batch_mode="$2"
      local remote_update_script
      local encoded_update_script

      if [ "$batch_mode" = "true" ]; then
        IFS= read -r -d "" remote_update_script <<'EOF' || true
    set -euo pipefail

    if [ "$(id -u)" -eq 0 ]; then
      run_root() { "$@"; }
    else
      sudo -n true
      run_root() { sudo -n "$@"; }
    fi

    run_root apt-get -o DPkg::Lock::Timeout=60 update

    if ! LC_ALL=C apt-get -s upgrade 2>/dev/null | grep -q '^Inst '; then
      echo "Already up to date."
      exit 0
    fi

    run_root env DEBIAN_FRONTEND=noninteractive apt-get \
      -o DPkg::Lock::Timeout=60 \
      -o Dpkg::Options::=--force-confdef \
      -o Dpkg::Options::=--force-confold \
      upgrade -y

    run_root env DEBIAN_FRONTEND=noninteractive apt-get \
      -o DPkg::Lock::Timeout=60 \
      autoremove -y
    EOF
      else
        IFS= read -r -d "" remote_update_script <<'EOF' || true
    set -euo pipefail

    if [ "$(id -u)" -eq 0 ]; then
      run_root() { "$@"; }
    else
      sudo -v
      run_root() { sudo "$@"; }
    fi

    run_root apt-get -o DPkg::Lock::Timeout=60 update

    if ! LC_ALL=C apt-get -s upgrade 2>/dev/null | grep -q '^Inst '; then
      echo "Already up to date."
      exit 0
    fi

    run_root env DEBIAN_FRONTEND=noninteractive apt-get \
      -o DPkg::Lock::Timeout=60 \
      -o Dpkg::Options::=--force-confdef \
      -o Dpkg::Options::=--force-confold \
      upgrade -y

    run_root env DEBIAN_FRONTEND=noninteractive apt-get \
      -o DPkg::Lock::Timeout=60 \
      autoremove -y
    EOF
      fi
      encoded_update_script=$(printf '%s' "$remote_update_script" | base64 -w 0)

      if [ "$batch_mode" = "true" ]; then
        ssh -n -o BatchMode=yes -o ConnectTimeout=5 "$host" \
          "bash -c \"\$(printf '%s' '$encoded_update_script' | base64 -d)\""
      else
        log_info "Updating $host..."
        ssh -t -o ConnectTimeout=5 "$host" \
          "bash -c \"\$(printf '%s' '$encoded_update_script' | base64 -d)\""
      fi
    }

    drain_gitlab_runner_if_applicable() {
      local target_name="$1"
      if [ "$target_name" != "runner" ]; then
        return 0
      fi

      log_info "Draining active CI jobs on runner (waiting for gitlab-runner graceful stop)..."
      notify_status normal "Draining" "Waiting for CI jobs on runner…"
      ssh -n -o BatchMode=yes -o ConnectTimeout=5 runner \
        'if systemctl is-active --quiet gitlab-runner.service; then sudo -n systemctl stop gitlab-runner.service; fi'
    }

    reboot_single_host() {
      local host="$1"

      if ! drain_gitlab_runner_if_applicable "$host"; then
        log_error "Failed to gracefully drain gitlab-runner on $host; aborting reboot."
        return 1
      fi

      log_info "Rebooting $host..."
      if ! ssh -t -o ConnectTimeout=5 "$host" \
        'if [ "$(id -u)" -eq 0 ]; then systemd-run --quiet --on-active=1s systemctl reboot; else sudo -v && sudo systemd-run --quiet --on-active=1s systemctl reboot; fi'
      then
        return 1
      fi

      log_success "Reboot scheduled on $host."
    }

    reboot_single_host_batch() {
      local host="$1"

      if ! drain_gitlab_runner_if_applicable "$host"; then
        return 1
      fi

      ssh -n -o BatchMode=yes -o ConnectTimeout=5 "$host" \
        'if [ "$(id -u)" -eq 0 ]; then systemd-run --quiet --on-active=1s systemctl reboot; elif sudo -n true 2>/dev/null; then sudo -n systemd-run --quiet --on-active=1s systemctl reboot; else exit 42; fi'
    }

    reboot_host_group() {
      local group_hosts=("$@")
      local idx
      local host
      local pid
      local rc
      local pids=()
      local interactive_hosts=()

      if [ "''${#group_hosts[@]}" -eq 0 ]; then
        return 0
      fi

      if [ "''${#group_hosts[@]}" -eq 1 ]; then
        host="''${group_hosts[0]}"
        if ! reboot_single_host "$host"; then
          log_error "Failed to reboot $host."
          reboot_failed_hosts+=("$host")
        fi
        return 0
      fi

      log_info "Rebooting ''${#group_hosts[@]} hosts in parallel: ''${group_hosts[*]}"
      for idx in "''${!group_hosts[@]}"; do
        host="''${group_hosts[$idx]}"
        (
          rc=0
          reboot_single_host_batch "$host" || rc=$?
          printf '%s\n' "$rc" >"$work_dir/reboot.$host.$idx.rc"
          exit "$rc"
        ) >"$work_dir/reboot.$host.$idx.log" 2>&1 &
        pids+=("$!")
      done

      for pid in "''${pids[@]}"; do
        wait "$pid" || true
      done

      for idx in "''${!group_hosts[@]}"; do
        host="''${group_hosts[$idx]}"
        rc=1
        if [ -f "$work_dir/reboot.$host.$idx.rc" ]; then
          rc=$(cat "$work_dir/reboot.$host.$idx.rc")
        fi
        case "$rc" in
          0)
            log_success "Reboot scheduled on $host."
            ;;
          42)
            interactive_hosts+=("$host")
            ;;
          *)
            log_error "Failed to reboot $host."
            if [ -s "$work_dir/reboot.$host.$idx.log" ]; then
              printf '%s\n' "--- $host output ---"
              cat "$work_dir/reboot.$host.$idx.log"
            fi
            reboot_failed_hosts+=("$host")
            ;;
        esac
      done

      for host in "''${interactive_hosts[@]}"; do
        if ! reboot_single_host "$host"; then
          log_error "Failed to reboot $host."
          reboot_failed_hosts+=("$host")
        fi
      done
    }

    wait_for_guest_recovery() {
      local host="$1"
      local pre_boot_id="$2"
      local max_wait_seconds=180
      local poll_interval_seconds=3
      local elapsed=0
      local current_boot_id=""

      log_info "Waiting for HA guest $host to reboot and return over SSH (timeout: ''${max_wait_seconds}s)..."
      while [ "$elapsed" -lt "$max_wait_seconds" ]; do
        sleep "$poll_interval_seconds"
        elapsed=$((elapsed + poll_interval_seconds))

        current_boot_id=$(ssh -n -o BatchMode=yes -o ConnectTimeout=5 "$host" 'cat /proc/sys/kernel/random/boot_id' 2>/dev/null || true)
        if [ -n "$current_boot_id" ] && [ "$current_boot_id" != "$pre_boot_id" ]; then
          log_success "$host is back online after reboot."
          return 0
        fi
      done

      log_error "Timed out waiting for HA guest $host to recover after reboot."
      return 1
    }

    reboot_guest_waves() {
      local wait_last_wave="$1"
      shift
      local all_guests=("$@")
      local host
      local wave_num
      local ha_group
      local wave_keys=()
      local wave_hosts=()
      local wave_ha_hosts=()
      local wave_idx
      local total_waves
      local should_wait_wave
      local pre_boot_id=""
      local already_failed
      local failed_host
      declare -A host_wave=()
      declare -A host_ha_group=()
      declare -A seen_waves=()
      declare -A failed_ha_groups=()
      declare -A pre_boot_ids=()

      if [ "''${#all_guests[@]}" -eq 0 ]; then
        return 0
      fi

      for host in "''${all_guests[@]}"; do
        if [[ "$host" =~ ^(.+)-([0-9]+)$ ]]; then
          ha_group="''${BASH_REMATCH[1]}"
          wave_num=$((10#''${BASH_REMATCH[2]}))
          [ "$wave_num" -lt 1 ] && wave_num=1
          host_ha_group["$host"]="$ha_group"
        else
          wave_num=1
        fi
        host_wave["$host"]="$wave_num"
        seen_waves["$wave_num"]=1
      done

      mapfile -t wave_keys < <(printf '%s\n' "''${!seen_waves[@]}" | sort -n)
      total_waves="''${#wave_keys[@]}"

      if [ "$total_waves" -le 1 ] && [ "$wait_last_wave" != "true" ]; then
        reboot_host_group "''${all_guests[@]}"
        return 0
      fi

      if [ "$total_waves" -gt 1 ]; then
        log_info "Staggering guest reboots across $total_waves HA wave(s)."
      fi
      for wave_idx in "''${!wave_keys[@]}"; do
        wave_num="''${wave_keys[$wave_idx]}"
        wave_hosts=()
        wave_ha_hosts=()

        for host in "''${all_guests[@]}"; do
          if [ "''${host_wave[$host]}" != "$wave_num" ]; then
            continue
          fi
          ha_group="''${host_ha_group[$host]:-}"
          if [ -n "$ha_group" ] && [ -n "''${failed_ha_groups[$ha_group]:-}" ]; then
            log_error "Skipping reboot of $host: HA peer in group '$ha_group' failed to recover in an earlier wave."
            reboot_failed_hosts+=("$host")
            continue
          fi
          wave_hosts+=("$host")
          if [ -n "$ha_group" ]; then
            wave_ha_hosts+=("$host")
          fi
        done

        if [ "''${#wave_hosts[@]}" -eq 0 ]; then
          continue
        fi

        if [ "$total_waves" -gt 1 ]; then
          log_info "HA reboot wave $wave_num: ''${wave_hosts[*]}"
          notify_status normal "Rebooting (Wave $wave_num/$total_waves)" "$(summarize_hosts "''${wave_hosts[@]}")"
        fi

        should_wait_wave=false
        if [ $((wave_idx + 1)) -lt "$total_waves" ] || [ "$wait_last_wave" = "true" ]; then
          should_wait_wave=true
        fi

        if [ "$should_wait_wave" = true ]; then
          for host in "''${wave_ha_hosts[@]}"; do
            if pre_boot_id=$(ssh -n -o BatchMode=yes -o ConnectTimeout=5 "$host" 'cat /proc/sys/kernel/random/boot_id' 2>/dev/null); then
              pre_boot_ids["$host"]="$pre_boot_id"
            else
              pre_boot_ids["$host"]=""
            fi
          done
        fi

        reboot_host_group "''${wave_hosts[@]}"

        if [ "$should_wait_wave" = true ]; then
          for host in "''${wave_ha_hosts[@]}"; do
            ha_group="''${host_ha_group[$host]}"
            already_failed=false
            for failed_host in "''${reboot_failed_hosts[@]}"; do
              if [ "$failed_host" = "$host" ]; then
                already_failed=true
                break
              fi
            done
            if [ "$already_failed" = true ]; then
              failed_ha_groups["$ha_group"]=1
              continue
            fi
            if ! wait_for_guest_recovery "$host" "''${pre_boot_ids[$host]:-}"; then
              reboot_failed_hosts+=("$host")
              failed_ha_groups["$ha_group"]=1
            fi
          done
        fi
      done
    }

    resolve_proxmox_peer_ssh_host() {
      local peer_node="$1"
      local candidate
      for candidate in "pve-$peer_node" "$peer_node"; do
        if ssh -n -o BatchMode=yes -o ConnectTimeout=5 "$candidate" true 2>/dev/null; then
          printf '%s\n' "$candidate"
          return 0
        fi
      done
      return 1
    }

    get_proxmox_cpu_vendor() {
      local ssh_host="$1"
      ssh -n -o BatchMode=yes -o ConnectTimeout=5 "$ssh_host" \
        'grep -m1 "^vendor_id" /proc/cpuinfo | cut -d: -f2 | tr -d " \t"' 2>/dev/null
    }

    migrate_proxmox_guest() {
      local source_ssh_host="$1"
      local guest_type="$2"
      local vmid="$3"
      local guest_name="$4"
      local target_node="$5"
      local target_ssh_host="$6"
      local source_cpu_vendor="$7"
      local target_cpu_vendor="$8"

      if [ "$guest_type" = "qemu" ]; then
        if [ -n "$source_cpu_vendor" ] && [ "$source_cpu_vendor" = "$target_cpu_vendor" ]; then
          log_info "Live-migrating qemu $vmid ($guest_name) from $source_ssh_host -> $target_node ($source_cpu_vendor)..."
          ssh -n -o BatchMode=yes -o ConnectTimeout=5 "$source_ssh_host" \
            "qm migrate $vmid $target_node --online --with-local-disks"
        else
          log_info "Cold-migrating qemu $vmid ($guest_name) from $source_ssh_host (''${source_cpu_vendor:-unknown}) -> $target_node (''${target_cpu_vendor:-unknown})..."
          ssh -n -o BatchMode=yes -o ConnectTimeout=5 "$source_ssh_host" \
            "qm shutdown $vmid --timeout 120" || return 1
          ssh -n -o BatchMode=yes -o ConnectTimeout=5 "$source_ssh_host" \
            "qm migrate $vmid $target_node --with-local-disks" || return 1
          ssh -n -o BatchMode=yes -o ConnectTimeout=5 "$target_ssh_host" \
            "qm start $vmid"
        fi
      else
        log_info "Migrating lxc $vmid ($guest_name) from $source_ssh_host -> $target_node..."
        ssh -n -o BatchMode=yes -o ConnectTimeout=5 "$source_ssh_host" \
          "pct migrate $vmid $target_node --restart"
      fi
    }

    wait_for_proxmox_recovery() {
      local host="$1"
      local pre_boot_id="$2"
      local require_quorum="$3"
      local max_wait_seconds=300
      local poll_interval_seconds=5
      local elapsed=0
      local current_boot_id=""
      local status_json=""
      local quorate="0"

      log_info "Waiting for $host to reboot and rejoin cluster (timeout: ''${max_wait_seconds}s)..."
      notify_status normal "Rebooting" "Waiting for $host to rejoin cluster…"
      while [ "$elapsed" -lt "$max_wait_seconds" ]; do
        sleep "$poll_interval_seconds"
        elapsed=$((elapsed + poll_interval_seconds))

        current_boot_id=$(ssh -n -o BatchMode=yes -o ConnectTimeout=5 "$host" 'cat /proc/sys/kernel/random/boot_id' 2>/dev/null || true)
        if [ -z "$current_boot_id" ] || [ "$current_boot_id" = "$pre_boot_id" ]; then
          continue
        fi

        if [ "$require_quorum" != "true" ]; then
          log_success "$host is back online after reboot."
          return 0
        fi

        status_json=$(ssh -n -o BatchMode=yes -o ConnectTimeout=5 "$host" 'pvesh get /cluster/status --output-format json' 2>/dev/null || true)
        quorate=$(printf '%s' "$status_json" | jq -r '[.[] | select(.type == "cluster")][0].quorate // 0' 2>/dev/null || printf '0')
        if [ "$quorate" = "1" ]; then
          log_success "$host is back online and quorate."
          return 0
        fi
      done

      log_error "Timed out waiting for $host to recover after reboot."
      return 1
    }

    shutdown_proxmox_guest() {
      local host="$1"
      local guest_type="$2"
      local vmid="$3"
      local guest_name="$4"

      if ! drain_gitlab_runner_if_applicable "$guest_name"; then
        log_error "Failed to gracefully drain gitlab-runner on $guest_name; aborting shutdown."
        return 1
      fi

      log_info "Shutting down non-migratable $guest_type $vmid ($guest_name) on $host..."
      if [ "$guest_type" = "qemu" ]; then
        ssh -n -o BatchMode=yes -o ConnectTimeout=5 "$host" "qm shutdown $vmid --timeout 120"
      else
        ssh -n -o BatchMode=yes -o ConnectTimeout=5 "$host" "pct shutdown $vmid --timeout 120"
      fi
    }

    is_ha_tagged_guest() {
      local normalized_tags="''${1,,}"
      case ";$normalized_tags;" in
        *";ha;"*) return 0 ;;
        *) return 1 ;;
      esac
    }

    wait_for_ha_guests_running() {
      local host="$1"
      local self_node="$2"
      shift 2
      local ha_guests=("$@")
      local max_wait_seconds=90
      local poll_interval_seconds=3
      local settle_seconds=5
      local elapsed=0
      local resources_json=""
      local entry=""
      local vmid=""
      local guest_name=""
      local guest_status=""
      local pending_names=()

      if [ "''${#ha_guests[@]}" -eq 0 ]; then
        return 0
      fi

      log_info "Waiting for ''${#ha_guests[@]} HA guest(s) on $host ($self_node) to reach 'running' (timeout: ''${max_wait_seconds}s)..."
      notify_status normal "Recovering" "Waiting for HA guests on $host…"
      while [ "$elapsed" -lt "$max_wait_seconds" ]; do
        resources_json=$(ssh -n -o BatchMode=yes -o ConnectTimeout=5 "$host" 'pvesh get /cluster/resources --output-format json' 2>/dev/null || true)
        pending_names=()

        for entry in "''${ha_guests[@]}"; do
          IFS=':' read -r vmid guest_name <<<"$entry"
          guest_status=$(printf '%s' "$resources_json" | jq -r --arg self "$self_node" --arg vmid "$vmid" '
            [.[] | select((.type == "qemu" or .type == "lxc") and .node == $self and ((.vmid | tostring) == $vmid))][0].status // empty
          ' 2>/dev/null || true)
          if [ "$guest_status" != "running" ]; then
            pending_names+=("$guest_name ($vmid)")
          fi
        done

        if [ "''${#pending_names[@]}" -eq 0 ]; then
          log_info "All HA guest(s) running on $host; waiting ''${settle_seconds}s for services/VRRP to settle..."
          sleep "$settle_seconds"
          log_success "HA guest(s) ready on $host ($self_node)."
          return 0
        fi

        sleep "$poll_interval_seconds"
        elapsed=$((elapsed + poll_interval_seconds))
      done

      log_error "Timed out waiting for HA guest(s) on $host ($self_node) to start: ''${pending_names[*]}"
      return 1
    }

    is_shutdown_only_guest() {
      local normalized_tags="''${1,,}"
      case ";$normalized_tags;" in
        *";no-migrate;"*|*";ha;"*) return 0 ;;
        *) return 1 ;;
      esac
    }

    drain_and_reboot_proxmox_hypervisor() {
      local host="$1"
      local wait_when_empty="$2"
      local pre_boot_id=""
      local status_json=""
      local resources_json=""
      local self_node=""
      local self_cpu_vendor=""
      local has_cluster=""
      local quorate=""
      local running_guests=()
      local migratable_guests=()
      local shutdown_only_guests=()
      local ha_guests_to_wait=()
      local guest_line=""
      local guest_type=""
      local vmid=""
      local guest_name=""
      local guest_mem=0
      local guest_tags=""
      local total_guest_mem=0
      local required_ram=0
      local candidate_peers=()
      local candidate_line=""
      local candidate_node=""
      local candidate_free_ram=0
      local candidate_ssh_host=""
      local candidate_cpu_vendor=""
      local max_peer_node=""
      local max_peer_free_ram=0
      local peer_node=""
      local peer_ssh_host=""
      local peer_cpu_vendor=""
      local fallback_peer_node=""
      local fallback_peer_ssh_host=""
      local fallback_peer_cpu_vendor=""
      local same_vendor_peer=false
      local ram_buffer_bytes=536870912
      local migrated_guests=()
      local migrated_guest_labels=()
      local entry=""
      local restore_failed=false

      if ! pre_boot_id=$(ssh -n -o BatchMode=yes -o ConnectTimeout=5 "$host" 'cat /proc/sys/kernel/random/boot_id' 2>/dev/null); then
        log_error "Failed to inspect boot ID on $host."
        return 1
      fi

      if ! status_json=$(ssh -n -o BatchMode=yes -o ConnectTimeout=5 "$host" 'pvesh get /cluster/status --output-format json' 2>/dev/null); then
        log_error "Failed to query Proxmox cluster status on $host."
        return 1
      fi

      if ! resources_json=$(ssh -n -o BatchMode=yes -o ConnectTimeout=5 "$host" 'pvesh get /cluster/resources --output-format json' 2>/dev/null); then
        log_error "Failed to query Proxmox cluster resources on $host."
        return 1
      fi

      self_node=$(printf '%s' "$status_json" | jq -r '[.[] | select(.type == "node" and .local == 1)][0].name // empty')
      has_cluster=$(printf '%s' "$status_json" | jq -r 'if ([.[] | select(.type == "cluster")] | length) > 0 then "true" else "false" end')
      quorate=$(printf '%s' "$status_json" | jq -r '[.[] | select(.type == "cluster")][0].quorate // 0')

      if [ -z "$self_node" ]; then
        log_error "Could not determine local Proxmox node name on $host."
        return 1
      fi

      mapfile -t running_guests < <(
        printf '%s' "$resources_json" | jq -r --arg self "$self_node" '
          .[]
          | select((.type == "qemu" or .type == "lxc") and .node == $self and .status == "running")
          | "\(.type)\t\(.vmid)\t\(.name // .vmid)\t\(.mem // 0)\t\(.tags // "")"
        '
      )

      for guest_line in "''${running_guests[@]}"; do
        IFS=$'\t' read -r guest_type vmid guest_name guest_mem guest_tags <<<"$guest_line"
        if is_ha_tagged_guest "$guest_tags"; then
          ha_guests_to_wait+=("$vmid:$guest_name")
        fi
        if is_shutdown_only_guest "$guest_tags"; then
          shutdown_only_guests+=("$guest_line")
        else
          migratable_guests+=("$guest_line")
        fi
      done

      if [ "''${#migratable_guests[@]}" -eq 0 ]; then
        if [ "''${#shutdown_only_guests[@]}" -eq 0 ]; then
          log_info "$host ($self_node): No running guests to drain; rebooting directly."
        else
          log_info "$host ($self_node): Only non-migratable (no-migrate/ha) guest(s) running; shutting down cleanly before reboot."
          for guest_line in "''${shutdown_only_guests[@]}"; do
            IFS=$'\t' read -r guest_type vmid guest_name _ _ <<<"$guest_line"
            if ! shutdown_proxmox_guest "$host" "$guest_type" "$vmid" "$guest_name"; then
              log_error "Failed to shut down $guest_type $vmid ($guest_name) on $host; aborting reboot."
              return 1
            fi
          done
        fi
        if ! reboot_single_host "$host"; then
          return 1
        fi
        if [ "$wait_when_empty" = "true" ]; then
          wait_for_proxmox_recovery "$host" "$pre_boot_id" "$has_cluster" || return 1
          wait_for_ha_guests_running "$host" "$self_node" "''${ha_guests_to_wait[@]}" || return 1
        fi
        return 0
      fi

      if [ "$has_cluster" != "true" ] || [ "$quorate" != "1" ]; then
        log_warn "Skipping reboot of $host ($self_node): ''${#migratable_guests[@]} migratable guest(s) present and cluster is not quorate."
        return 1
      fi

      for guest_line in "''${migratable_guests[@]}"; do
        IFS=$'\t' read -r _ _ _ guest_mem _ <<<"$guest_line"
        total_guest_mem=$((total_guest_mem + guest_mem))
      done
      required_ram=$((total_guest_mem + ram_buffer_bytes))

      mapfile -t candidate_peers < <(
        printf '%s' "$resources_json" | jq -r --arg self "$self_node" '
          [
            .[]
            | select(.type == "node" and .node != $self and .status == "online")
            | { node: .node, free_ram: ((.maxmem // 0) - (.mem // 0)) }
          ]
          | sort_by(.free_ram)
          | reverse
          | .[]
          | "\(.node)\t\(.free_ram)"
        '
      )

      if [ "''${#candidate_peers[@]}" -eq 0 ]; then
        log_warn "Skipping reboot of $host ($self_node): no online cluster peer available to evacuate ''${#migratable_guests[@]} running guest(s)."
        return 1
      fi

      self_cpu_vendor=$(get_proxmox_cpu_vendor "$host" || true)

      for candidate_line in "''${candidate_peers[@]}"; do
        IFS=$'\t' read -r candidate_node candidate_free_ram <<<"$candidate_line"
        if [ -z "$max_peer_node" ]; then
          max_peer_node="$candidate_node"
          max_peer_free_ram="$candidate_free_ram"
        fi

        if [ "$candidate_free_ram" -lt "$required_ram" ]; then
          continue
        fi

        if ! candidate_ssh_host=$(resolve_proxmox_peer_ssh_host "$candidate_node"); then
          log_warn "Cannot resolve SSH host for Proxmox peer '$candidate_node' (tried 'pve-$candidate_node' and '$candidate_node'); skipping."
          continue
        fi

        candidate_cpu_vendor=$(get_proxmox_cpu_vendor "$candidate_ssh_host" || true)
        if [ -n "$self_cpu_vendor" ] && [ "$candidate_cpu_vendor" = "$self_cpu_vendor" ]; then
          peer_node="$candidate_node"
          peer_ssh_host="$candidate_ssh_host"
          peer_cpu_vendor="$candidate_cpu_vendor"
          same_vendor_peer=true
          break
        fi

        if [ -z "$fallback_peer_node" ]; then
          fallback_peer_node="$candidate_node"
          fallback_peer_ssh_host="$candidate_ssh_host"
          fallback_peer_cpu_vendor="$candidate_cpu_vendor"
        fi
      done

      if [ -z "$peer_node" ] && [ -n "$fallback_peer_node" ]; then
        peer_node="$fallback_peer_node"
        peer_ssh_host="$fallback_peer_ssh_host"
        peer_cpu_vendor="$fallback_peer_cpu_vendor"
        same_vendor_peer=false
      fi

      if [ -z "$peer_node" ]; then
        if [ "$max_peer_free_ram" -lt "$required_ram" ]; then
          log_error "Peer $max_peer_node lacks free RAM to absorb guests from $self_node (free: $((max_peer_free_ram / 1048576)) MiB, needed: $((required_ram / 1048576)) MiB); aborting reboot of $host."
        else
          log_error "Could not resolve SSH access to any online Proxmox peer with sufficient RAM; aborting drain of $host."
        fi
        return 1
      fi

      if [ "$same_vendor_peer" = true ]; then
        log_info "Draining ''${#migratable_guests[@]} running guest(s) via live migration from $host ($self_node, $self_cpu_vendor) -> $peer_node ($peer_ssh_host, $peer_cpu_vendor)..."
        notify_status normal "Draining" "Live-migrating $host → $peer_node"
      else
        log_info "Draining ''${#migratable_guests[@]} running guest(s) via cold cross-vendor migration from $host ($self_node, ''${self_cpu_vendor:-unknown}) -> $peer_node ($peer_ssh_host, ''${peer_cpu_vendor:-unknown}); guests will remain on $peer_node..."
        notify_status normal "Draining" "Cold-migrating $host → $peer_node"
      fi

      for guest_line in "''${migratable_guests[@]}"; do
        IFS=$'\t' read -r guest_type vmid guest_name _ _ <<<"$guest_line"
        if ! migrate_proxmox_guest "$host" "$guest_type" "$vmid" "$guest_name" "$peer_node" "$peer_ssh_host" "$self_cpu_vendor" "$peer_cpu_vendor"; then
          log_error "Failed to migrate $guest_type $vmid ($guest_name) off $host; aborting reboot."
          return 1
        fi
        migrated_guests+=("$guest_type:$vmid:$guest_name")
        migrated_guest_labels+=("$guest_name ($guest_type $vmid)")
      done

      for guest_line in "''${shutdown_only_guests[@]}"; do
        IFS=$'\t' read -r guest_type vmid guest_name _ _ <<<"$guest_line"
        if ! shutdown_proxmox_guest "$host" "$guest_type" "$vmid" "$guest_name"; then
          log_error "Failed to shut down $guest_type $vmid ($guest_name) on $host; aborting reboot."
          return 1
        fi
      done

      if ! reboot_single_host "$host"; then
        log_error "Failed to trigger reboot on drained host $host."
        return 1
      fi

      if ! wait_for_proxmox_recovery "$host" "$pre_boot_id" "true"; then
        log_warn "Evacuated guests remain running safely on $peer_node."
        return 1
      fi

      if [ "$wait_when_empty" = "true" ]; then
        wait_for_ha_guests_running "$host" "$self_node" "''${ha_guests_to_wait[@]}" || return 1
      fi

      if [ "$same_vendor_peer" != true ]; then
        log_info "Skipping automatic restore after cross-vendor migration; guest(s) remain running on $peer_node: ''${migrated_guest_labels[*]}"
        log_success "$host ($self_node): Rolling reboot complete."
        return 0
      fi

      log_info "Restoring ''${#migrated_guests[@]} guest(s) from $peer_node -> $self_node..."
      for entry in "''${migrated_guests[@]}"; do
        IFS=':' read -r guest_type vmid guest_name <<<"$entry"
        if ! migrate_proxmox_guest "$peer_ssh_host" "$guest_type" "$vmid" "$guest_name" "$self_node" "$host" "$peer_cpu_vendor" "$self_cpu_vendor"; then
          log_warn "Failed to restore $guest_type $vmid ($guest_name) back to $self_node (still running on $peer_node)."
          restore_failed=true
        fi
      done

      if [ "$restore_failed" = true ]; then
        return 1
      fi

      log_success "$host ($self_node): Rolling reboot and guest restoration complete."
    }

    reboot_hypervisors_rolling() {
      local hypervisors=("$@")
      local count="''${#hypervisors[@]}"
      local idx
      local host
      local wait_when_empty

      for idx in "''${!hypervisors[@]}"; do
        host="''${hypervisors[$idx]}"
        wait_when_empty="false"
        if [ $((idx + 1)) -lt "$count" ]; then
          wait_when_empty="true"
        fi
        if ! drain_and_reboot_proxmox_hypervisor "$host" "$wait_when_empty"; then
          reboot_failed_hosts+=("$host")
          if [ $((idx + 1)) -lt "$count" ]; then
            log_error "Aborting remaining rolling hypervisor reboots because $host did not recover cleanly."
            local remaining_idx
            for ((remaining_idx = idx + 1; remaining_idx < count; remaining_idx++)); do
              reboot_failed_hosts+=("''${hypervisors[$remaining_idx]}")
            done
            break
          fi
        fi
      done
    }

    reboot_hosts_ordered() {
      local host
      local guest_reboot_hosts=()
      local hypervisor_reboot_hosts=()

      for host in "$@"; do
        case "$host" in
          pve-*|proxmox|pve) hypervisor_reboot_hosts+=("$host") ;;
          *) guest_reboot_hosts+=("$host") ;;
        esac
      done

      if [ "''${#guest_reboot_hosts[@]}" -gt 0 ]; then
        local wait_guests_for_hypervisors="false"
        if [ "''${#hypervisor_reboot_hosts[@]}" -gt 0 ]; then
          wait_guests_for_hypervisors="true"
        fi
        reboot_guest_waves "$wait_guests_for_hypervisors" "''${guest_reboot_hosts[@]}"
      fi

      if [ "''${#hypervisor_reboot_hosts[@]}" -gt 0 ]; then
        if [ "''${#reboot_failed_hosts[@]}" -gt 0 ]; then
          log_error "Skipping hypervisor reboots because guest reboot(s) failed: ''${reboot_failed_hosts[*]}"
          reboot_failed_hosts+=("''${hypervisor_reboot_hosts[@]}")
          return 0
        fi
        reboot_hypervisors_rolling "''${hypervisor_reboot_hosts[@]}"
      fi
    }

    probe_reboot_required() {
      local host="$1"
      ssh -n -o BatchMode=yes -o ConnectTimeout=5 "$host" '
        if [ -e /etc/NIXOS ]; then
          ${nixosRebootReasonsSnippet}
          if [ -n "$reboot_reasons" ]; then
            printf "yes\t%s\n" "$reboot_reasons"
          else
            printf "no\t-\n"
          fi
        elif [ -f /var/run/reboot-required ]; then
          printf "yes\t/var/run/reboot-required\n"
        else
          printf "no\t-\n"
        fi
      ' 2>/dev/null
    }

    reboot_pending_hosts() {
      local host
      local idx
      local pid
      local rc
      local pids=()
      local probe_hosts=()
      local pending_guest_reboot_hosts=()
      local pending_hypervisor_reboot_hosts=()
      local probe_failed_hosts=()
      local reboot_failed_hosts=()
      local reboot_status
      local reboot_reasons

      for host in "$@"; do
        if [ "$host" = "truenas" ]; then
          log_warn "Skipping 'truenas': TrueNAS is an appliance managed via WebUI."
          continue
        fi
        probe_hosts+=("$host")
      done

      for idx in "''${!probe_hosts[@]}"; do
        host="''${probe_hosts[$idx]}"
        (
          rc=0
          probe_reboot_required "$host" || rc=$?
          printf '%s\n' "$rc" >"$work_dir/reboot_probe.$idx.rc"
          exit "$rc"
        ) >"$work_dir/reboot_probe.$idx.out" 2>/dev/null &
        pids+=("$!")
      done

      for pid in "''${pids[@]}"; do
        wait "$pid" || true
      done

      for idx in "''${!probe_hosts[@]}"; do
        host="''${probe_hosts[$idx]}"
        rc=1
        if [ -f "$work_dir/reboot_probe.$idx.rc" ]; then
          rc=$(cat "$work_dir/reboot_probe.$idx.rc")
        fi
        if [ "$rc" -ne 0 ]; then
          log_error "Failed to check reboot status on $host."
          probe_failed_hosts+=("$host")
          continue
        fi

        IFS=$'\t' read -r reboot_status reboot_reasons <"$work_dir/reboot_probe.$idx.out"
        if [ "$reboot_status" = "yes" ]; then
          log_info "$host: Reboot pending ($reboot_reasons)."
          case "$host" in
            pve-*|proxmox|pve) pending_hypervisor_reboot_hosts+=("$host") ;;
            *) pending_guest_reboot_hosts+=("$host") ;;
          esac
        fi
      done

      if [ "''${#pending_guest_reboot_hosts[@]}" -eq 0 ] && [ "''${#pending_hypervisor_reboot_hosts[@]}" -eq 0 ]; then
        if [ "''${#probe_failed_hosts[@]}" -gt 0 ]; then
          log_error "Failed hosts: ''${probe_failed_hosts[*]}"
          return 1
        fi
        log_success "No hosts require a reboot."
        return 0
      fi

      if [ "''${#pending_guest_reboot_hosts[@]}" -gt 0 ]; then
        log_info "Hosts requiring reboot: ''${pending_guest_reboot_hosts[*]}"
        local wait_guests_for_hypervisors="false"
        if [ "''${#pending_hypervisor_reboot_hosts[@]}" -gt 0 ]; then
          wait_guests_for_hypervisors="true"
        fi
        reboot_guest_waves "$wait_guests_for_hypervisors" "''${pending_guest_reboot_hosts[@]}"
      fi

      if [ "''${#pending_hypervisor_reboot_hosts[@]}" -gt 0 ]; then
        if [ "''${#reboot_failed_hosts[@]}" -gt 0 ]; then
          log_error "Skipping hypervisor reboots because guest reboot(s) failed: ''${reboot_failed_hosts[*]}"
          reboot_failed_hosts+=("''${pending_hypervisor_reboot_hosts[@]}")
        else
          log_info "Hypervisors requiring rolling reboot: ''${pending_hypervisor_reboot_hosts[*]}"
          reboot_hypervisors_rolling "''${pending_hypervisor_reboot_hosts[@]}"
        fi
      fi

      if [ "''${#probe_failed_hosts[@]}" -gt 0 ] || [ "''${#reboot_failed_hosts[@]}" -gt 0 ]; then
        log_error "Failed hosts: ''${probe_failed_hosts[*]} ''${reboot_failed_hosts[*]}"
        return 1
      fi
    }

    original_args=("$@")
    check_only=false
    confirm_each_host=false
    reboot_only=false
    reboot_all_pending=false
    run_inline=false
    notify_enabled=false
    if [ -n "''${HOMELAB_BG_NOTIFY:-}" ]; then
      notify_enabled=true
    fi
    target_hosts=()

    while [ "$#" -gt 0 ]; do
      case "$1" in
        -c|--check)
          check_only=true
          shift
          ;;
        -i|--interactive)
          confirm_each_host=true
          shift
          ;;
        -r|--reboot)
          reboot_only=true
          shift
          ;;
        -ra|--reboot-all)
          reboot_all_pending=true
          shift
          ;;
        --inline)
          run_inline=true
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
          target_hosts+=("$1")
          shift
          ;;
      esac
    done

    if [ "$reboot_all_pending" = true ]; then
      if [ "$check_only" = true ] || [ "$confirm_each_host" = true ] || [ "$reboot_only" = true ] || [ "''${#target_hosts[@]}" -gt 0 ]; then
        log_error "--reboot-all cannot be combined with other flags or host arguments."
        exit 1
      fi
    fi

    if [ "$reboot_only" = true ]; then
      if [ "$check_only" = true ] || [ "$confirm_each_host" = true ] || [ "$reboot_all_pending" = true ]; then
        log_error "--reboot cannot be combined with other flags."
        exit 1
      fi

      if [ "''${#target_hosts[@]}" -eq 0 ]; then
        log_error "--reboot requires one or more explicit host names (e.g. update-homelab -r pve-n150)."
        exit 1
      fi
    fi

    if [ "''${#target_hosts[@]}" -eq 0 ]; then
      target_hosts=("''${DEFAULT_HOSTS[@]}")
    fi

    if [ "''${#target_hosts[@]}" -eq 0 ]; then
      log_error "No target hosts configured or specified."
      exit 1
    fi

    LOCK_FILE="''${XDG_RUNTIME_DIR:-/tmp}/homelab-ops.lock"

    acquire_singleton_lock() {
      if [ -n "''${HOMELAB_LOCK_HELD:-}" ]; then
        printf '%s (PID %s)\n' "update-homelab" "$$" >"$LOCK_FILE" 2>/dev/null || true
        return 0
      fi
      exec 9>>"$LOCK_FILE"
      if ! flock -n 9; then
        local holder=""
        holder=$(cat "$LOCK_FILE" 2>/dev/null || true)
        if [ -n "$holder" ]; then
          log_error "Another homelab operation is already running: $holder (lock: $LOCK_FILE)."
        else
          log_error "Another homelab operation is already running (lock: $LOCK_FILE)."
        fi
        exit 1
      fi
      printf '%s (PID %s)\n' "update-homelab" "$$" >"$LOCK_FILE"
    }

    if [ "$check_only" != true ]; then
      acquire_singleton_lock
    fi

    if [ "$run_inline" != true ] \
      && [ "$check_only" != true ] \
      && [ "$confirm_each_host" != true ] \
      && [ -n "''${HYPRLAND_INSTANCE_SIGNATURE:-}" ] \
      && [ -z "''${HOMELAB_BG_NOTIFY:-}" ] \
      && [ -z "''${SSH_CONNECTION:-}" ] \
      && [ -t 1 ]
    then
      log_dir="''${XDG_STATE_HOME:-$HOME/.local/state}/update-homelab"
      mkdir -p "$log_dir"
      log_file="$log_dir/latest.log"
      log_info "Running update-homelab in background with live notifications (log: $log_file)..."
      HOMELAB_LOCK_HELD=1 HOMELAB_BG_NOTIFY=1 nohup "$0" --inline "''${original_args[@]}" </dev/null >"$log_file" 2>&1 &
      exit 0
    fi

    if [ "$reboot_all_pending" = true ]; then
      notify_status normal "Probing" "Checking pending reboots…"
      if reboot_pending_hosts "''${target_hosts[@]}"; then
        notify_status normal "Complete" "Rolling reboots finished"
        exit 0
      else
        notify_status critical "Failed" "$(printf 'Rolling reboot failed\nLog: ~/.local/state/update-homelab/latest.log')"
        exit 1
      fi
    fi

    active_hosts=()
    for host in "''${target_hosts[@]}"; do
      if [ "$host" = "truenas" ]; then
        log_warn "Skipping 'truenas': TrueNAS is an appliance managed via WebUI."
        continue
      fi
      active_hosts+=("$host")
    done

    if [ "$reboot_only" = true ]; then
      reboot_failed_hosts=()
      notify_status normal "Rebooting" "$(summarize_hosts "''${active_hosts[@]}")"
      reboot_hosts_ordered "''${active_hosts[@]}"
      if [ "''${#reboot_failed_hosts[@]}" -gt 0 ]; then
        log_error "Failed to reboot: ''${reboot_failed_hosts[*]}"
        notify_status critical "Failed" "$(printf 'Reboot failed: %s\nLog: ~/.local/state/update-homelab/latest.log' "$(summarize_hosts "''${reboot_failed_hosts[@]}")")"
        exit 1
      fi
      notify_status normal "Complete" "Rebooted $(summarize_hosts "''${active_hosts[@]}")"
      exit 0
    fi

    failed_hosts=()
    reboot_hosts=()

    if [ "''${#active_hosts[@]}" -le 3 ]; then
      notify_status normal "Probing" "Checking $(summarize_hosts "''${active_hosts[@]}")…"
    else
      notify_status normal "Probing" "Checking $(pluralize_hosts "''${#active_hosts[@]}")…"
    fi
    run_parallel_probes

    if [ "$check_only" = true ]; then
      printf "%b%-12s %-12s %-8s %-10s %s%b\n" "$BOLD" "HOST" "UPGRADABLE" "HELD" "REBOOT" "DETAILS" "$RESET"
      for idx in "''${!active_hosts[@]}"; do
        host="''${active_hosts[$idx]}"
        rc=1
        if [ -f "$work_dir/probe.$idx.rc" ]; then
          rc=$(cat "$work_dir/probe.$idx.rc")
        fi
        if [ "$rc" -ne 0 ]; then
          printf "%-12s %-12s %-8s %-10s %s\n" "$host" "-" "-" "-" "UNREACHABLE"
          failed_hosts+=("$host")
          continue
        fi

        if is_nixos_host "$host"; then
          IFS=$'\t' read -r status_state reboot_needed details _ _ <"$work_dir/probe.$idx.out"
          if [ "$reboot_needed" = "yes" ]; then
            reboot_hosts+=("$host")
          fi
          case "$status_state" in
            up-to-date)
              printf "%-12s %-12s %-8s %-10s %s\n" "$host" "0" "-" "$reboot_needed" "nixos ($details)"
              ;;
            outdated)
              printf "%-12s %-12s %-8s %-10s %s\n" "$host" "1" "-" "$reboot_needed" "nixos ($details)"
              ;;
          esac
        else
          IFS=$'\t' read -r upgradable_count held_count reboot_needed package_list _ <"$work_dir/probe.$idx.out"
          if [ "$reboot_needed" = "yes" ]; then
            reboot_hosts+=("$host")
          fi
          printf "%-12s %-12s %-8s %-10s %s\n" "$host" "$upgradable_count" "$held_count" "$reboot_needed" "$package_list"
        fi
      done

      if [ "''${#reboot_hosts[@]}" -gt 0 ]; then
        echo ""
        log_warn "Pending reboot required on: ''${reboot_hosts[*]} (run 'update-homelab -r <host>' or 'update-homelab -ra' when ready)."
      fi
      [ "''${#failed_hosts[@]}" -eq 0 ]
      exit $?
    fi

    nixos_deploy_hosts=()
    nixos_deploy_store_paths=()
    nixos_deploy_noninteractive=()
    parallel_deploy_kinds=()
    parallel_deploy_hosts=()
    parallel_deploy_store_paths=()
    interactive_nixos_hosts=()
    interactive_nixos_store_paths=()
    interactive_apt_hosts=()

    for idx in "''${!active_hosts[@]}"; do
      host="''${active_hosts[$idx]}"
      rc=1
      if [ -f "$work_dir/probe.$idx.rc" ]; then
        rc=$(cat "$work_dir/probe.$idx.rc")
      fi
      if [ "$rc" -ne 0 ]; then
        log_error "Failed to inspect $host."
        failed_hosts+=("$host")
        continue
      fi

      if is_nixos_host "$host"; then
        IFS=$'\t' read -r status_state reboot_needed details local_system noninteractive_root <"$work_dir/probe.$idx.out"
        case "$status_state" in
          up-to-date)
            log_info "$host: NixOS configuration already up to date ($details)."
            if [ "$reboot_needed" = "yes" ]; then
              reboot_hosts+=("$host")
            fi
            continue
            ;;
          outdated)
            log_info "$host: NixOS update available ($details)"
            ;;
        esac

        if [ "$confirm_each_host" = true ]; then
          printf "Deploy NixOS configuration to %s? [y/N] " "$host"
          IFS= read -r reply || reply=""
          case "$reply" in
            y|Y|yes|YES) ;;
            *)
              log_info "Skipped $host."
              if [ "$reboot_needed" = "yes" ]; then
                reboot_hosts+=("$host")
              fi
              continue
              ;;
          esac
        fi

        nixos_deploy_hosts+=("$host")
        nixos_deploy_store_paths+=("$local_system")
        nixos_deploy_noninteractive+=("$noninteractive_root")
      else
        IFS=$'\t' read -r upgradable_count held_count reboot_needed package_list noninteractive_root <"$work_dir/probe.$idx.out"
        if [ "$upgradable_count" -eq 0 ]; then
          if [ "$held_count" -gt 0 ]; then
            log_info "$host: Already up to date ($held_count phased/held back)."
          else
            log_info "$host: Already up to date."
          fi
          if [ "$reboot_needed" = "yes" ]; then
            reboot_hosts+=("$host")
          fi
          continue
        fi

        log_info "$host: $upgradable_count package(s) to upgrade: $package_list"
        if [ "$confirm_each_host" = true ]; then
          printf "Run apt-get upgrade on %s? [y/N] " "$host"
          IFS= read -r reply || reply=""
          case "$reply" in
            y|Y|yes|YES) ;;
            *)
              log_info "Skipped $host."
              if [ "$reboot_needed" = "yes" ]; then
                reboot_hosts+=("$host")
              fi
              continue
              ;;
          esac
        fi

        if [ "$noninteractive_root" = "yes" ]; then
          parallel_deploy_kinds+=("apt")
          parallel_deploy_hosts+=("$host")
          parallel_deploy_store_paths+=("")
        else
          interactive_apt_hosts+=("$host")
        fi
      fi
    done

    if [ "''${#nixos_deploy_hosts[@]}" -gt 0 ]; then
      nix_build_installables=()
      for host in "''${nixos_deploy_hosts[@]}"; do
        nix_build_installables+=("$REPO#nixosConfigurations.$host.config.system.build.toplevel")
      done

      log_info "Building NixOS configurations for: ''${nixos_deploy_hosts[*]}..."
      notify_status normal "Building" "$(pluralize_hosts "''${#nixos_deploy_hosts[@]}"): $(summarize_hosts "''${nixos_deploy_hosts[@]}")"
      nix build --no-link --keep-going "''${nix_build_installables[@]}" || true

      built_store_paths=()
      for idx in "''${!nixos_deploy_hosts[@]}"; do
        host="''${nixos_deploy_hosts[$idx]}"
        store_path="''${nixos_deploy_store_paths[$idx]}"
        noninteractive_root="''${nixos_deploy_noninteractive[$idx]}"

        if [ ! -x "$store_path/bin/switch-to-configuration" ]; then
          log_error "Failed to build NixOS configuration for $host."
          failed_hosts+=("$host")
          continue
        fi

        built_store_paths+=("$store_path")

        if [ "$noninteractive_root" = "yes" ]; then
          parallel_deploy_kinds+=("nixos")
          parallel_deploy_hosts+=("$host")
          parallel_deploy_store_paths+=("$store_path")
        else
          interactive_nixos_hosts+=("$host")
          interactive_nixos_store_paths+=("$store_path")
        fi
      done

      if [ "''${#built_store_paths[@]}" -gt 0 ] && [ -x /run/current-system/sw/bin/attic-push ]; then
        sudo -n /run/current-system/sw/bin/attic-push --background "''${built_store_paths[@]}" 2>/dev/null || true
      fi
    fi

    if [ "''${#parallel_deploy_hosts[@]}" -eq 1 ]; then
      kind="''${parallel_deploy_kinds[0]}"
      host="''${parallel_deploy_hosts[0]}"
      store_path="''${parallel_deploy_store_paths[0]}"

      if [ "$kind" = "nixos" ]; then
        if ! update_single_nixos_host_store_path "$host" "$store_path" false; then
          log_error "Failed to deploy NixOS configuration to $host."
          failed_hosts+=("$host")
        else
          IFS=$'\t' read -r post_reboot_status post_reboot_reasons <<<"$(probe_reboot_required "$host" || printf 'no\t-\n')"
          if [ "$post_reboot_status" = "yes" ]; then
            log_warn "$host: Reboot required to apply: $post_reboot_reasons"
            reboot_hosts+=("$host")
          fi
        fi
      else
        if ! update_single_apt_host "$host" false; then
          log_error "Failed to update $host."
          failed_hosts+=("$host")
        else
          IFS=$'\t' read -r post_reboot_status _ <<<"$(probe_reboot_required "$host" || printf 'no\t-\n')"
          if [ "$post_reboot_status" = "yes" ]; then
            reboot_hosts+=("$host")
          fi
        fi
      fi
    elif [ "''${#parallel_deploy_hosts[@]}" -gt 1 ]; then
      declare -A pid_to_idx=()
      deploy_total="''${#parallel_deploy_hosts[@]}"
      deploy_done=0
      log_info "Updating $deploy_total hosts in parallel: ''${parallel_deploy_hosts[*]}"
      notify_status normal "Updating (0/$deploy_total)" "$(summarize_hosts "''${parallel_deploy_hosts[@]}")"

      for idx in "''${!parallel_deploy_hosts[@]}"; do
        kind="''${parallel_deploy_kinds[$idx]}"
        host="''${parallel_deploy_hosts[$idx]}"
        store_path="''${parallel_deploy_store_paths[$idx]}"

        (
          rc=0
          if [ "$kind" = "nixos" ]; then
            update_single_nixos_host_store_path "$host" "$store_path" true || rc=$?
          else
            update_single_apt_host "$host" true || rc=$?
          fi
          printf '%s\n' "$rc" >"$work_dir/deploy.$idx.rc"
          if [ "$rc" -eq 0 ]; then
            probe_reboot_required "$host" >"$work_dir/deploy.$idx.reboot" || printf 'no\t-\n' >"$work_dir/deploy.$idx.reboot"
          fi
          exit "$rc"
        ) >"$work_dir/deploy.$idx.log" 2>&1 &
        pid_to_idx["$!"]="$idx"
      done

      while [ "''${#pid_to_idx[@]}" -gt 0 ]; do
        done_pid=""
        pid_keys=("''${!pid_to_idx[@]}")
        wait -n -p done_pid "''${pid_keys[@]}" || true
        if [ -z "$done_pid" ]; then
          break
        fi
        idx="''${pid_to_idx[$done_pid]}"
        unset 'pid_to_idx[$done_pid]'

        kind="''${parallel_deploy_kinds[$idx]}"
        host="''${parallel_deploy_hosts[$idx]}"
        rc=1
        if [ -f "$work_dir/deploy.$idx.rc" ]; then
          rc=$(cat "$work_dir/deploy.$idx.rc")
        fi

        if [ "$rc" -ne 0 ]; then
          if [ "$kind" = "nixos" ]; then
            log_error "Failed to deploy NixOS configuration to $host."
          else
            log_error "Failed to update $host."
          fi
          if [ -s "$work_dir/deploy.$idx.log" ]; then
            printf '%s\n' "--- $host output ---"
            cat "$work_dir/deploy.$idx.log"
          fi
          failed_hosts+=("$host")
          deploy_done=$((deploy_done + 1))
          notify_status normal "Updating ($deploy_done/$deploy_total)" "✗ $host failed"
        else
          log_success "$host: Update complete."
          post_reboot_status="no"
          post_reboot_reasons="-"
          if [ -f "$work_dir/deploy.$idx.reboot" ]; then
            IFS=$'\t' read -r post_reboot_status post_reboot_reasons <"$work_dir/deploy.$idx.reboot"
          fi
          if [ "$post_reboot_status" = "yes" ]; then
            if [ "$kind" = "nixos" ]; then
              log_warn "$host: Reboot required to apply: $post_reboot_reasons"
            fi
            reboot_hosts+=("$host")
          fi
          deploy_done=$((deploy_done + 1))
          notify_status normal "Updating ($deploy_done/$deploy_total)" "✓ $host"
        fi
      done
    fi

    for idx in "''${!interactive_nixos_hosts[@]}"; do
      host="''${interactive_nixos_hosts[$idx]}"
      store_path="''${interactive_nixos_store_paths[$idx]}"
      if ! update_single_nixos_host_store_path "$host" "$store_path" false; then
        log_error "Failed to deploy NixOS configuration to $host."
        failed_hosts+=("$host")
        continue
      fi
      IFS=$'\t' read -r post_reboot_status post_reboot_reasons <<<"$(probe_reboot_required "$host" || printf 'no\t-\n')"
      if [ "$post_reboot_status" = "yes" ]; then
        log_warn "$host: Reboot required to apply: $post_reboot_reasons"
        reboot_hosts+=("$host")
      fi
    done

    for host in "''${interactive_apt_hosts[@]}"; do
      if ! update_single_apt_host "$host" false; then
        log_error "Failed to update $host."
        failed_hosts+=("$host")
        continue
      fi
      IFS=$'\t' read -r post_reboot_status _ <<<"$(probe_reboot_required "$host" || printf 'no\t-\n')"
      if [ "$post_reboot_status" = "yes" ]; then
        reboot_hosts+=("$host")
      fi
    done

    echo ""
    if [ "''${#reboot_hosts[@]}" -gt 0 ]; then
      log_warn "Pending reboot required on: ''${reboot_hosts[*]} (run 'update-homelab -r <host>' or 'update-homelab -ra' when ready)."
    else
      log_success "No hosts require a reboot."
    fi

    if [ "''${#failed_hosts[@]}" -gt 0 ]; then
      log_error "Failed hosts: ''${failed_hosts[*]}"
      notify_status critical "Failed" "$(printf '%s\nLog: ~/.local/state/update-homelab/latest.log' "$(summarize_hosts "''${failed_hosts[@]}")")"
      exit 1
    fi

    updated_count=$(( ''${#parallel_deploy_hosts[@]} + ''${#interactive_nixos_hosts[@]} + ''${#interactive_apt_hosts[@]} ))
    log_success "Homelab update complete."
    if [ "$updated_count" -eq 0 ]; then
      if [ "''${#reboot_hosts[@]}" -gt 0 ]; then
        notify_status normal "Up to Date" "$(printf 'All %s already up to date\nReboot pending: %s' "$(pluralize_hosts "''${#active_hosts[@]}")" "$(summarize_hosts "''${reboot_hosts[@]}")")"
      else
        notify_status normal "Up to Date" "All $(pluralize_hosts "''${#active_hosts[@]}") already up to date"
      fi
    elif [ "''${#reboot_hosts[@]}" -gt 0 ]; then
      notify_status normal "Complete" "$(printf 'Updated %s\nReboot pending: %s' "$(pluralize_hosts "$updated_count")" "$(summarize_hosts "''${reboot_hosts[@]}")")"
    else
      notify_status normal "Complete" "Updated $(pluralize_hosts "$updated_count")"
    fi
  '';
}
