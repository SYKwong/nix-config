{
  pkgs,
  hostname,
  config_path,
  logHelpers,
  buildNixosRebootReasonsSnippet,
  ...
}:

let
  nixosRebootReasonsSnippet = buildNixosRebootReasonsSnippet "/run/current-system";
in
pkgs.writeShellApplication {
  name = "deploy-nixos-hosts";

  runtimeInputs = [
    pkgs.coreutils
    pkgs.libnotify
    pkgs.nix
    pkgs.nixos-rebuild-ng
    pkgs.openssh
    pkgs.util-linux
  ];

  text = ''
    ${logHelpers}

    LOCAL_HOST="${hostname}"
    DEFAULT_REPO="${config_path}"

    work_dir=$(mktemp -d)
    trap 'rm -rf "$work_dir"' EXIT

    print_usage() {
      cat <<EOF
    Usage: deploy-nixos-hosts [OPTIONS] [HOST...]

    Build locally and deploy NixOS server VMs via nixos-rebuild --target-host
    in parallel, skipping hosts already running the evaluated configuration.

    Workflow:
      1. Probes target hosts in parallel over SSH while concurrently evaluating
         each host's local flake toplevel store path.
      2. Skips hosts whose /run/current-system already matches the local build
         (unless -f/--force is passed).
      3. Batches outdated builds in a single 'nix build --no-link --keep-going'.
      4. Deploys non-interactive hosts in parallel with buffered per-host logs
         (single targets and interactive sudo hosts run in the foreground).
      5. Reports any pending reboot requirements across deployed/inspected hosts.

    When no HOST arguments are provided, all hosts with role = "server" in
    outputs.nix are targeted.

    Options:
      -f, --force   Deploy even if remote /run/current-system already matches
      --inline      Run directly in the current terminal instead of background + live notifications
      -h, --help    Show this help message

    Examples:
      deploy-nixos-hosts                 # Deploy all outdated role = "server" VMs
      deploy-nixos-hosts proxy apps      # Deploy specific server VMs if outdated
      deploy-nixos-hosts --force proxy   # Force redeploy proxy even if up to date
    EOF
    }

    resolve_flake_dir() {
      if [ -f "./flake.nix" ]; then
        printf '.\n'
      else
        printf '%s\n' "$DEFAULT_REPO"
      fi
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

    probe_host_status() {
      local flake_dir="$1"
      local target="$2"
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

      probe_tmp=$(mktemp -d "$work_dir/probe.XXXXXX")

      ssh -n -o BatchMode=yes -o ConnectTimeout=5 "$target" '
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
        "$flake_dir#nixosConfigurations.$target.config.system.build.toplevel.outPath" \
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

    probe_remote_reboot() {
      local target="$1"
      ssh -n -o BatchMode=yes -o ConnectTimeout=5 "$target" '
        ${nixosRebootReasonsSnippet}
        if [ -n "$reboot_reasons" ]; then
          printf "yes\t%s\n" "$reboot_reasons"
        else
          printf "no\t-\n"
        fi
      ' 2>/dev/null
    }

    deploy_single_host() {
      local target="$1"
      local store_path="$2"
      local batch_mode="$3"

      if [ "$batch_mode" = "true" ]; then
        NIX_SSHOPTS="''${NIX_SSHOPTS:+$NIX_SSHOPTS }-o BatchMode=yes -o ConnectTimeout=5" \
          nixos-rebuild switch --store-path "$store_path" --target-host "$target" --sudo --no-reexec </dev/null
      else
        log_info "Deploying $target..."
        nixos-rebuild switch --store-path "$store_path" --target-host "$target" --sudo --no-reexec
      fi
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
        -a "deploy-nixos-hosts" \
        -h "string:x-canonical-private-synchronous:deploy-nixos-hosts" \
        "Homelab Deploy · $phase" \
        "$body" 2>/dev/null || true
    }

    original_args=("$@")
    force_deploy=false
    run_inline=false
    notify_enabled=false
    if [ -n "''${HOMELAB_BG_NOTIFY:-}" ]; then
      notify_enabled=true
    fi
    targets=()
    while [ "$#" -gt 0 ]; do
      case "$1" in
        -f|--force)
          force_deploy=true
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
          targets+=("$1")
          shift
          ;;
      esac
    done

    LOCK_FILE="''${XDG_RUNTIME_DIR:-/tmp}/homelab-ops.lock"

    acquire_singleton_lock() {
      if [ -n "''${HOMELAB_LOCK_HELD:-}" ]; then
        printf '%s (PID %s)\n' "deploy-nixos-hosts" "$$" >"$LOCK_FILE" 2>/dev/null || true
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
      printf '%s (PID %s)\n' "deploy-nixos-hosts" "$$" >"$LOCK_FILE"
    }

    acquire_singleton_lock

    if [ "$run_inline" != true ] \
      && [ -n "''${HYPRLAND_INSTANCE_SIGNATURE:-}" ] \
      && [ -z "''${HOMELAB_BG_NOTIFY:-}" ] \
      && [ -z "''${SSH_CONNECTION:-}" ] \
      && [ -t 1 ]
    then
      log_dir="''${XDG_STATE_HOME:-$HOME/.local/state}/deploy-nixos-hosts"
      mkdir -p "$log_dir"
      log_file="$log_dir/latest.log"
      log_info "Running deploy-nixos-hosts in background with live notifications (log: $log_file)..."
      HOMELAB_LOCK_HELD=1 HOMELAB_BG_NOTIFY=1 nohup "$0" --inline "''${original_args[@]}" </dev/null >"$log_file" 2>&1 &
      exit 0
    fi

    flake_dir=$(resolve_flake_dir)

    if [ "''${#targets[@]}" -eq 0 ]; then
      mapfile -t targets < <(discover_server_hosts "$flake_dir")
    fi

    if [ "''${#targets[@]}" -eq 0 ] || [ -z "''${targets[0]}" ]; then
      log_info "No NixOS server VMs declared in outputs.nix."
      exit 0
    fi

    for target in "''${targets[@]}"; do
      if [ "$target" = "$LOCAL_HOST" ]; then
        log_error "Refusing to deploy local host $target via deploy-nixos-hosts; use 'just switch' (or 'nrs') instead." >&2
        exit 1
      fi
    done

    probe_pids=()
    if [ "''${#targets[@]}" -le 3 ]; then
      notify_status normal "Probing" "Checking $(summarize_hosts "''${targets[@]}")…"
    else
      notify_status normal "Probing" "Checking $(pluralize_hosts "''${#targets[@]}")…"
    fi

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
    build_noninteractive=()

    for idx in "''${!targets[@]}"; do
      target="''${targets[$idx]}"
      rc=1
      if [ -f "$work_dir/probe.$idx.rc" ]; then
        rc=$(cat "$work_dir/probe.$idx.rc")
      fi
      if [ "$rc" -ne 0 ]; then
        log_error "Failed to inspect $target (SSH or flake evaluation failed)." >&2
        failed_hosts+=("$target")
        continue
      fi

      IFS=$'\t' read -r status_state reboot_needed details local_system noninteractive_root <"$work_dir/probe.$idx.out"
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
      build_noninteractive+=("$noninteractive_root")
    done

    parallel_deploy_hosts=()
    parallel_deploy_store_paths=()
    interactive_deploy_hosts=()
    interactive_deploy_store_paths=()

    if [ "''${#build_hosts[@]}" -gt 0 ]; then
      nix_build_installables=()
      for target in "''${build_hosts[@]}"; do
        nix_build_installables+=("$flake_dir#nixosConfigurations.$target.config.system.build.toplevel")
      done

      log_info "Building NixOS configurations for: ''${build_hosts[*]}..."
      notify_status normal "Building" "$(pluralize_hosts "''${#build_hosts[@]}"): $(summarize_hosts "''${build_hosts[@]}")"
      nix build --no-link --keep-going "''${nix_build_installables[@]}" || true

      built_store_paths=()
      for idx in "''${!build_hosts[@]}"; do
        target="''${build_hosts[$idx]}"
        store_path="''${build_store_paths[$idx]}"
        noninteractive_root="''${build_noninteractive[$idx]}"

        if [ ! -x "$store_path/bin/switch-to-configuration" ]; then
          log_error "Failed to build NixOS configuration for $target." >&2
          failed_hosts+=("$target")
          continue
        fi

        built_store_paths+=("$store_path")

        if [ "$noninteractive_root" = "yes" ]; then
          parallel_deploy_hosts+=("$target")
          parallel_deploy_store_paths+=("$store_path")
        else
          interactive_deploy_hosts+=("$target")
          interactive_deploy_store_paths+=("$store_path")
        fi
      done

      if [ "''${#built_store_paths[@]}" -gt 0 ] && [ -x /run/current-system/sw/bin/attic-push ]; then
        sudo -n /run/current-system/sw/bin/attic-push --background "''${built_store_paths[@]}" 2>/dev/null || true
      fi
    fi

    if [ "''${#parallel_deploy_hosts[@]}" -eq 1 ]; then
      target="''${parallel_deploy_hosts[0]}"
      store_path="''${parallel_deploy_store_paths[0]}"
      notify_status normal "Deploying" "$target"
      if ! deploy_single_host "$target" "$store_path" false; then
        log_error "Failed to deploy $target." >&2
        failed_hosts+=("$target")
      else
        if IFS=$'\t' read -r post_reboot_status post_reboot_reasons <<<"$(probe_remote_reboot "$target")"; then
          if [ "$post_reboot_status" = "yes" ]; then
            log_warn "$target requires a reboot to apply: $post_reboot_reasons"
            reboot_hosts+=("$target")
          else
            log_success "$target: Deploy complete (no reboot required)."
          fi
        else
          log_warn "Deployed $target, but failed to check pending reboot status." >&2
        fi
      fi
    elif [ "''${#parallel_deploy_hosts[@]}" -gt 1 ]; then
      declare -A pid_to_idx=()
      deploy_total="''${#parallel_deploy_hosts[@]}"
      deploy_done=0
      log_info "Deploying $deploy_total hosts in parallel: ''${parallel_deploy_hosts[*]}"
      notify_status normal "Deploying (0/$deploy_total)" "$(summarize_hosts "''${parallel_deploy_hosts[@]}")"

      for idx in "''${!parallel_deploy_hosts[@]}"; do
        target="''${parallel_deploy_hosts[$idx]}"
        store_path="''${parallel_deploy_store_paths[$idx]}"
        (
          rc=0
          deploy_single_host "$target" "$store_path" true || rc=$?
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

        target="''${parallel_deploy_hosts[$idx]}"
        rc=1
        if [ -f "$work_dir/deploy.$idx.rc" ]; then
          rc=$(cat "$work_dir/deploy.$idx.rc")
        fi

        if [ "$rc" -ne 0 ]; then
          log_error "Failed to deploy $target." >&2
          if [ -s "$work_dir/deploy.$idx.log" ]; then
            printf '%s\n' "--- $target output ---" >&2
            cat "$work_dir/deploy.$idx.log" >&2
          fi
          failed_hosts+=("$target")
          deploy_done=$((deploy_done + 1))
          notify_status normal "Deploying ($deploy_done/$deploy_total)" "✗ $target failed"
        else
          reboot_rc=1
          if [ -f "$work_dir/deploy.$idx.reboot_rc" ]; then
            reboot_rc=$(cat "$work_dir/deploy.$idx.reboot_rc")
          fi
          if [ "$reboot_rc" -ne 0 ]; then
            log_warn "Deployed $target, but failed to check pending reboot status." >&2
          else
            IFS=$'\t' read -r post_reboot_status post_reboot_reasons <"$work_dir/deploy.$idx.reboot"
            if [ "$post_reboot_status" = "yes" ]; then
              log_warn "$target requires a reboot to apply: $post_reboot_reasons"
              reboot_hosts+=("$target")
            else
              log_success "$target: Deploy complete (no reboot required)."
            fi
          fi
          deploy_done=$((deploy_done + 1))
          notify_status normal "Deploying ($deploy_done/$deploy_total)" "✓ $target"
        fi
      done
    fi

    for idx in "''${!interactive_deploy_hosts[@]}"; do
      target="''${interactive_deploy_hosts[$idx]}"
      store_path="''${interactive_deploy_store_paths[$idx]}"
      if ! deploy_single_host "$target" "$store_path" false; then
        log_error "Failed to deploy $target." >&2
        failed_hosts+=("$target")
        continue
      fi
      if IFS=$'\t' read -r post_reboot_status post_reboot_reasons <<<"$(probe_remote_reboot "$target")"; then
        if [ "$post_reboot_status" = "yes" ]; then
          log_warn "$target requires a reboot to apply: $post_reboot_reasons"
          reboot_hosts+=("$target")
        else
          log_success "$target: Deploy complete (no reboot required)."
        fi
      else
        log_warn "Deployed $target, but failed to check pending reboot status." >&2
      fi
    done

    if [ "''${#reboot_hosts[@]}" -gt 0 ]; then
      printf '\n'
      log_warn "Pending reboot required on: ''${reboot_hosts[*]} (run 'update-homelab -r <host>' or 'update-homelab -ra')"
    fi

    if [ "''${#failed_hosts[@]}" -gt 0 ]; then
      log_error "Failed deployments: ''${failed_hosts[*]}" >&2
      notify_status critical "Failed" "$(printf '%s\nLog: ~/.local/state/deploy-nixos-hosts/latest.log' "$(summarize_hosts "''${failed_hosts[@]}")")"
      exit 1
    fi

    if [ "''${#build_hosts[@]}" -eq 0 ]; then
      log_success "All ''${#targets[@]} host(s) already up to date."
      if [ "''${#reboot_hosts[@]}" -gt 0 ]; then
        notify_status normal "Up to Date" "$(printf 'All %s already up to date\nReboot pending: %s' "$(pluralize_hosts "''${#targets[@]}")" "$(summarize_hosts "''${reboot_hosts[@]}")")"
      else
        notify_status normal "Up to Date" "All $(pluralize_hosts "''${#targets[@]}") already up to date"
      fi
    elif [ "''${#reboot_hosts[@]}" -gt 0 ]; then
      notify_status normal "Complete" "$(printf 'Updated %s\nReboot pending: %s' "$(pluralize_hosts "''${#build_hosts[@]}")" "$(summarize_hosts "''${reboot_hosts[@]}")")"
    else
      notify_status normal "Complete" "Updated $(pluralize_hosts "''${#build_hosts[@]}")"
    fi
  '';
}
