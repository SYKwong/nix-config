{
  pkgs,
  hostname ? "runner",
  ...
}:

let
  mkRebootReasonsSnippet = targetDir: ''
    reboot_reasons=""
    for boot_part in kernel initrd kernel-modules firmware; do
      booted_path="/run/booted-system/$boot_part"
      target_path="${targetDir}/$boot_part"
      if [ -e "$booted_path" ] && [ -e "$target_path" ] && [ "$(readlink -f "$booted_path")" != "$(readlink -f "$target_path")" ]; then
        reboot_reasons="''${reboot_reasons:+$reboot_reasons, }$boot_part"
      fi
    done
    if [ -f /run/booted-system/kernel-params ] && [ -f "${targetDir}/kernel-params" ] && ! cmp -s /run/booted-system/kernel-params "${targetDir}/kernel-params"; then
      reboot_reasons="''${reboot_reasons:+$reboot_reasons, }kernel-params"
    fi
  '';
  currentRebootReasonsSnippet = mkRebootReasonsSnippet "/run/current-system";
  targetPathRebootReasonsSnippet = mkRebootReasonsSnippet "$target_dir";
in
pkgs.writeShellApplication {
  name = "cd-deploy-servers";

  runtimeInputs = [
    pkgs.coreutils
    pkgs.diffutils
    pkgs.nix
    pkgs.nixos-rebuild-ng
    pkgs.openssh
  ];

  text = ''
    log_info() {
      printf '==> [INFO] %s\n' "$*"
    }
    log_success() {
      printf '==> [OK] %s\n' "$*"
    }
    log_warn() {
      printf '==> [WARN] %s\n' "$*"
    }
    log_error() {
      printf '==> [ERROR] %s\n' "$*" >&2
    }

    LOCAL_HOST="${hostname}"

    work_dir=$(mktemp -d)
    trap 'rm -rf "$work_dir"' EXIT

    print_usage() {
      cat <<EOF
    Usage: cd-deploy-servers [OPTIONS] [HOST...]

    Continuously deploy role = "server" NixOS VMs from the local flake checkout.
    Remote server VMs are deployed in parallel over SSH; if the local runner VM
    itself is outdated, its new boot entry is staged and activation is scheduled
    15 seconds after staging so the active CI job can finish cleanly.

    Options:
      -f, --force   Deploy even if /run/current-system already matches
      -h, --help    Show this help message
    EOF
    }

    discover_server_hosts() {
      local flake_dir="$1"
      nix eval --no-write-lock-file --raw "$flake_dir#lib.hostInfo" --apply 'hosts:
        builtins.concatStringsSep "\n" (
          builtins.sort builtins.lessThan (
            builtins.filter (name: ((builtins.getAttr name hosts).role or "workstation") == "server") (builtins.attrNames hosts)
          )
        )
      '
    }

    short_store_hash() {
      local store_path="$1"
      local base_name
      base_name=$(basename "$store_path")
      printf '%s\n' "''${base_name:0:8}"
    }

    probe_local_reboot() {
      local target_dir="''${1:-/run/current-system}"
      ${targetPathRebootReasonsSnippet}
      if [ -n "$reboot_reasons" ]; then
        printf 'yes\t%s\n' "$reboot_reasons"
      else
        printf 'no\t-\n'
      fi
    }

    probe_remote_reboot() {
      local target="$1"
      ssh -n -o BatchMode=yes -o ConnectTimeout=5 "$target" '
        ${currentRebootReasonsSnippet}
        if [ -n "$reboot_reasons" ]; then
          printf "yes\t%s\n" "$reboot_reasons"
        else
          printf "no\t-\n"
        fi
      ' 2>/dev/null
    }

    probe_host_status() {
      local flake_dir="$1"
      local target="$2"
      local probe_tmp
      local state_pid
      local eval_pid
      local state_rc=0
      local eval_rc=0
      local reboot_needed
      local reboot_reasons
      local current_system
      local local_system
      local short_current
      local short_local
      local reboot_suffix=""

      probe_tmp=$(mktemp -d "$work_dir/probe.XXXXXX")

      if [ "$target" = "$LOCAL_HOST" ]; then
        (
          [ -e /etc/NIXOS ] || exit 1
          sys_path=$(readlink -f /run/current-system)
          ${currentRebootReasonsSnippet}
          if [ -n "$reboot_reasons" ]; then
            printf 'yes\t%s\t%s\n' "$reboot_reasons" "$sys_path"
          else
            printf 'no\t-\t%s\n' "$sys_path"
          fi
        ) >"$probe_tmp/state.out" 2>/dev/null &
        state_pid=$!
      else
        ssh -n -o BatchMode=yes -o ConnectTimeout=5 "$target" '
          [ -e /etc/NIXOS ] || exit 1
          sys_path=$(readlink -f /run/current-system)
          ${currentRebootReasonsSnippet}
          if [ -n "$reboot_reasons" ]; then
            printf "yes\t%s\t%s\n" "$reboot_reasons" "$sys_path"
          else
            printf "no\t-\t%s\n" "$sys_path"
          fi
        ' >"$probe_tmp/state.out" 2>/dev/null &
        state_pid=$!
      fi

      nix eval --no-write-lock-file --raw \
        "$flake_dir#nixosConfigurations.$target.config.system.build.toplevel.outPath" \
        >"$probe_tmp/eval.out" 2>/dev/null &
      eval_pid=$!

      wait "$state_pid" || state_rc=$?
      wait "$eval_pid" || eval_rc=$?

      if [ "$state_rc" -ne 0 ] || [ "$eval_rc" -ne 0 ]; then
        return 1
      fi

      IFS=$'\t' read -r reboot_needed reboot_reasons current_system <"$probe_tmp/state.out"
      local_system=$(cat "$probe_tmp/eval.out")

      if [ -z "$current_system" ] || [ -z "$local_system" ]; then
        return 1
      fi

      if [ "$reboot_needed" = "yes" ] && [ "$reboot_reasons" != "-" ]; then
        reboot_suffix="; reboot: $reboot_reasons"
      fi

      short_current=$(short_store_hash "$current_system")
      if [ "$current_system" = "$local_system" ]; then
        printf 'up-to-date\t%s\t%s%s\t%s\n' "$reboot_needed" "$short_current" "$reboot_suffix" "$local_system"
      else
        short_local=$(short_store_hash "$local_system")
        printf 'outdated\t%s\t%s -> %s%s\t%s\n' "$reboot_needed" "$short_current" "$short_local" "$reboot_suffix" "$local_system"
      fi
    }

    deploy_remote_host() {
      local target="$1"
      local store_path="$2"

      NIX_SSHOPTS="''${NIX_SSHOPTS:+$NIX_SSHOPTS }-o BatchMode=yes -o ConnectTimeout=5" \
        nixos-rebuild switch --store-path "$store_path" --target-host "$target" --sudo --no-reexec </dev/null
    }

    force_deploy=false
    targets=()
    while [ "$#" -gt 0 ]; do
      case "$1" in
        -f|--force)
          force_deploy=true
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
          targets+=("$1")
          shift
          ;;
      esac
    done

    flake_dir="."
    if [ ! -f "$flake_dir/flake.nix" ]; then
      log_error "flake.nix not found in current directory."
      exit 1
    fi

    if [ "''${#targets[@]}" -eq 0 ]; then
      mapfile -t targets < <(discover_server_hosts "$flake_dir")
    fi

    if [ "''${#targets[@]}" -eq 0 ] || [ -z "''${targets[0]}" ]; then
      log_info "No NixOS server VMs declared in outputs.nix."
      exit 0
    fi

    probe_pids=()
    for idx in "''${!targets[@]}"; do
      target="''${targets[$idx]}"
      (
        rc=0
        probe_host_status "$flake_dir" "$target" || rc=$?
        printf '%s\n' "$rc" >"$work_dir/probe.$idx.rc"
        exit "$rc"
      ) >"$work_dir/probe.$idx.out" 2>/dev/null &
      probe_pids+=("$!")
    done

    for pid in "''${probe_pids[@]}"; do
      wait "$pid" || true
    done

    failed_hosts=()
    reboot_hosts=()
    build_hosts=()
    build_store_paths=()

    for idx in "''${!targets[@]}"; do
      target="''${targets[$idx]}"
      rc=1
      if [ -f "$work_dir/probe.$idx.rc" ]; then
        rc=$(cat "$work_dir/probe.$idx.rc")
      fi
      if [ "$rc" -ne 0 ]; then
        log_error "Failed to inspect $target (SSH or flake evaluation failed)."
        failed_hosts+=("$target")
        continue
      fi

      IFS=$'\t' read -r status_state reboot_needed details local_system <"$work_dir/probe.$idx.out"
      if [ "$status_state" = "up-to-date" ] && [ "$force_deploy" = false ]; then
        log_info "$target: Already up to date ($details)."
        if [ "$reboot_needed" = "yes" ]; then
          reboot_hosts+=("$target")
        fi
        continue
      fi

      if [ "$status_state" = "up-to-date" ]; then
        log_info "$target: Up to date ($details), forcing redeploy."
      else
        log_info "$target: Update available ($details)."
      fi

      build_hosts+=("$target")
      build_store_paths+=("$local_system")
    done

    remote_deploy_hosts=()
    remote_deploy_store_paths=()
    self_store_path=""

    if [ "''${#build_hosts[@]}" -gt 0 ]; then
      nix_build_installables=()
      for target in "''${build_hosts[@]}"; do
        nix_build_installables+=("$flake_dir#nixosConfigurations.$target.config.system.build.toplevel")
      done

      log_info "Building NixOS configurations for: ''${build_hosts[*]}..."
      nix build --no-link --no-write-lock-file --keep-going "''${nix_build_installables[@]}" || true

      for idx in "''${!build_hosts[@]}"; do
        target="''${build_hosts[$idx]}"
        store_path="''${build_store_paths[$idx]}"

        if [ ! -x "$store_path/bin/switch-to-configuration" ]; then
          log_error "Failed to build NixOS configuration for $target."
          failed_hosts+=("$target")
          continue
        fi

        if [ -w /var/lib/gitlab-runner ]; then
          mkdir -p /var/lib/gitlab-runner/gc-roots
          nix-store --add-root "/var/lib/gitlab-runner/gc-roots/$target" --indirect --realise "$store_path" >/dev/null 2>&1 || true
        fi

        if [ "$target" = "$LOCAL_HOST" ]; then
          self_store_path="$store_path"
        else
          remote_deploy_hosts+=("$target")
          remote_deploy_store_paths+=("$store_path")
        fi
      done
    fi

    if [ "''${#remote_deploy_hosts[@]}" -gt 0 ]; then
      declare -A pid_to_idx=()
      log_info "Deploying ''${#remote_deploy_hosts[@]} remote server(s) in parallel: ''${remote_deploy_hosts[*]}"

      for idx in "''${!remote_deploy_hosts[@]}"; do
        target="''${remote_deploy_hosts[$idx]}"
        store_path="''${remote_deploy_store_paths[$idx]}"
        (
          rc=0
          deploy_remote_host "$target" "$store_path" || rc=$?
          printf '%s\n' "$rc" >"$work_dir/deploy.$idx.rc"
          if [ "$rc" -eq 0 ]; then
            if probe_remote_reboot "$target" >"$work_dir/deploy.$idx.reboot"; then
              printf '0\n' >"$work_dir/deploy.$idx.reboot_rc"
            else
              printf '1\n' >"$work_dir/deploy.$idx.reboot_rc"
            fi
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

        target="''${remote_deploy_hosts[$idx]}"
        rc=1
        if [ -f "$work_dir/deploy.$idx.rc" ]; then
          rc=$(cat "$work_dir/deploy.$idx.rc")
        fi

        if [ "$rc" -ne 0 ]; then
          log_error "Failed to deploy $target."
          if [ -s "$work_dir/deploy.$idx.log" ]; then
            printf '%s\n' "--- $target output ---" >&2
            cat "$work_dir/deploy.$idx.log" >&2
          fi
          failed_hosts+=("$target")
        else
          reboot_rc=1
          if [ -f "$work_dir/deploy.$idx.reboot_rc" ]; then
            reboot_rc=$(cat "$work_dir/deploy.$idx.reboot_rc")
          fi
          if [ "$reboot_rc" -ne 0 ]; then
            log_warn "Deployed $target, but failed to check pending reboot status."
          else
            IFS=$'\t' read -r post_reboot_status post_reboot_reasons <"$work_dir/deploy.$idx.reboot"
            if [ "$post_reboot_status" = "yes" ]; then
              log_warn "$target requires a reboot to apply: $post_reboot_reasons"
              reboot_hosts+=("$target")
            else
              log_success "$target: Deploy complete (no reboot required)."
            fi
          fi
        fi
      done
    fi

    if [ -n "$self_store_path" ]; then
      log_info "$LOCAL_HOST: Staging new system profile and boot entry..."
      if ! ssh -o BatchMode=yes -o ConnectTimeout=5 "$LOCAL_HOST" bash -s -- "$self_store_path" <<'EOF'; then
    set -euo pipefail
    store_path="$1"
    sudo nix-env -p /nix/var/nix/profiles/system --set "$store_path"
    sudo "$store_path/bin/switch-to-configuration" boot
    sudo systemctl stop runner-self-switch.timer runner-self-switch.service 2>/dev/null || true
    sudo systemctl reset-failed runner-self-switch.timer runner-self-switch.service 2>/dev/null || true
    sudo systemd-run --quiet --collect --unit=runner-self-switch --on-active=15s "$store_path/bin/switch-to-configuration" switch
    EOF
        log_error "Failed to stage or schedule activation for $LOCAL_HOST."
        failed_hosts+=("$LOCAL_HOST")
      else
        if IFS=$'\t' read -r post_reboot_status post_reboot_reasons <<<"$(probe_local_reboot "$self_store_path")"; then
          if [ "$post_reboot_status" = "yes" ]; then
            log_warn "$LOCAL_HOST: Activation scheduled in 15s; reboot will be required for: $post_reboot_reasons"
            reboot_hosts+=("$LOCAL_HOST")
          else
            log_success "$LOCAL_HOST: Boot entry staged; activation scheduled in 15s (no reboot required)."
          fi
        else
          log_warn "$LOCAL_HOST: Activation scheduled in 15s, but failed to check pending reboot status."
        fi
      fi
    fi

    if [ "''${#reboot_hosts[@]}" -gt 0 ]; then
      printf '\n'
      log_warn "Pending reboot required on: ''${reboot_hosts[*]} (auto-reboots nightly at 04:00 + up to 15m stagger, or run 'update-homelab -ra')"
    fi

    if [ "''${#failed_hosts[@]}" -gt 0 ]; then
      log_error "Failed deployments: ''${failed_hosts[*]}"
      exit 1
    fi
  '';
}
