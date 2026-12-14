{
  pkgs,
  config_path,
  hosts ? { },
  logHelpers,
  ...
}:

let
  keys = import ../../secrets/keys.nix;
  externalHosts = keys.externalHosts or { };
  dockerHost = "docker";
  nixServerHosts = builtins.sort builtins.lessThan (
    builtins.attrNames (pkgs.lib.filterAttrs (_: info: (info.role or "workstation") == "server") hosts)
  );
  defaultAptHosts =
    pkgs.lib.filter (name: (externalHosts ? ${name}) && !(builtins.elem name nixServerHosts))
      [
        dockerHost
        "proxmox"
        "unifi"
      ];
  defaultHosts = defaultAptHosts ++ nixServerHosts;
in
pkgs.writeShellApplication {
  name = "update-homelab";

  runtimeInputs = [
    pkgs.coreutils
    pkgs.gawk
    pkgs.jq
    pkgs.nix
    pkgs.nixos-rebuild-ng
    pkgs.openssh
  ];

  text = ''
    ${logHelpers}

    REPO="${config_path}"
    NIXOS_HOSTS=(${pkgs.lib.concatMapStringsSep " " pkgs.lib.escapeShellArg nixServerHosts})
    DEFAULT_HOSTS=(${pkgs.lib.concatMapStringsSep " " pkgs.lib.escapeShellArg defaultHosts})
    DOCKER_HOST=${pkgs.lib.escapeShellArg dockerHost}

    print_usage() {
      cat <<EOF
    Usage: update-homelab [OPTIONS] [HOST...]

    Check and update Debian/Ubuntu homelab hosts (apt), NixOS server VMs
    (nixos-rebuild --target-host), and running Docker Compose stacks over SSH.

    Default behavior (no arguments):
      1. Debian/Ubuntu hosts: pre-checks passwordlessly via 'apt-get -s upgrade'
         (using the host's apt-daily cache), skips hosts with 0 actionable
         upgrades (including phased/held-back packages), and only prompts for
         sudo to run apt-get update, upgrade -y, and autoremove -y when packages
         are ready to install.
      2. NixOS server VMs: compares /run/current-system against the local flake
         evaluation ($REPO) and deploys with 'nixos-rebuild switch --target-host --sudo'
         when outdated.
      3. Docker Compose stacks: updates all running stacks on '$DOCKER_HOST'
         (pull --ignore-buildable, up -d, and docker image prune -f) when
         '$DOCKER_HOST' is among the targets (no sudo required).
      - Never runs dist-upgrade/full-upgrade (major apt upgrades remain manual)
      - Never reboots hosts automatically (reminds you which hosts have a pending reboot)
      - Skips 'truenas' (managed via WebUI)

    Default hosts: ''${DEFAULT_HOSTS[*]:-none}
    NixOS server hosts: ''${NIXOS_HOSTS[*]:-none}

    Options:
      -c,  --check        Read-only status check (apt/NixOS updates, reboot flags, and running Docker stacks)
      -d,  --docker       Docker-only mode: skip host updates; check/update running Docker Compose stacks on '$DOCKER_HOST' (optional stack names)
      -i,  --interactive  Prompt [y/N] before applying host updates or updating each Docker stack
      -r,  --reboot       Reboot-only mode: reboot the specified host(s) (cannot be combined with other flags)
      -ra, --reboot-all   Reboot-only mode: reboot all default hosts with a pending reboot (standalone flag only)
      -h,  --help         Show this help message

    Examples:
      update-homelab --check                  # Inspect pending updates, NixOS drift, and running Docker stacks
      update-homelab                          # Update default hosts (apt + NixOS) and running Docker stacks
      update-homelab -d                       # Update all running Docker Compose stacks only
      update-homelab -d -i jellyfin navidrome # Interactively update specific Docker stacks only
      update-homelab -i docker ssh-jump       # Update specific hosts with per-host [y/N] prompt
      update-homelab -r proxmox               # Reboot proxmox only
      update-homelab -ra                      # Reboot only hosts with a pending kernel/system reboot
    EOF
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
      local remote_probe
      local remote_kind
      local reboot_needed
      local remote_system
      local local_system
      local short_remote
      local short_local

      if ! remote_probe=$(
        ssh -n -o BatchMode=yes -o ConnectTimeout=5 "$host" '
          if [ ! -e /etc/NIXOS ]; then
            printf "not-nixos\tno\t-\n"
            exit 0
          fi
          current_system=$(readlink -f /run/current-system)
          booted_kernel=$(readlink -f /run/booted-system/kernel)
          current_kernel=$(readlink -f /run/current-system/kernel)
          reboot_needed="no"
          if [ "$booted_kernel" != "$current_kernel" ]; then
            reboot_needed="yes"
          fi
          printf "nixos\t%s\t%s\n" "$reboot_needed" "$current_system"
        ' 2>/dev/null
      ); then
        return 1
      fi

      IFS=$'\t' read -r remote_kind reboot_needed remote_system <<<"$remote_probe"
      if [ "$remote_kind" = "not-nixos" ]; then
        printf "not-nixos\tno\t-\n"
        return 0
      fi

      if ! local_system=$(
        nix eval --no-write-lock-file --raw \
          "$REPO#nixosConfigurations.$host.config.system.build.toplevel.outPath" 2>/dev/null
      ); then
        return 1
      fi

      short_remote=$(short_store_hash "$remote_system")
      if [ "$remote_system" = "$local_system" ]; then
        printf "up-to-date\t%s\t%s\n" "$reboot_needed" "$short_remote"
      else
        short_local=$(short_store_hash "$local_system")
        printf "outdated\t%s\t%s -> %s\n" "$reboot_needed" "$short_remote" "$short_local"
      fi
    }

    check_nixos_host_status() {
      local host="$1"
      local check_output
      local status_state
      local reboot_needed
      local details

      if ! check_output=$(probe_nixos_host_status "$host"); then
        printf "%-12s %-12s %-8s %-10s %s\n" "$host" "-" "-" "-" "UNREACHABLE"
        return 1
      fi

      IFS=$'\t' read -r status_state reboot_needed details <<<"$check_output"
      if [ "$reboot_needed" = "yes" ]; then
        reboot_hosts+=("$host")
      fi

      case "$status_state" in
        not-nixos)
          printf "%-12s %-12s %-8s %-10s %s\n" "$host" "-" "-" "no" "not NixOS yet (pending migration)"
          ;;
        up-to-date)
          printf "%-12s %-12s %-8s %-10s %s\n" "$host" "0" "-" "$reboot_needed" "nixos ($details)"
          ;;
        outdated)
          printf "%-12s %-12s %-8s %-10s %s\n" "$host" "1" "-" "$reboot_needed" "nixos ($details)"
          ;;
      esac
    }

    update_single_nixos_host() {
      local host="$1"

      log_info "Deploying NixOS configuration to $host..."
      nixos-rebuild switch --flake "$REPO#$host" --target-host "$host" --sudo
    }

    probe_host_status() {
      local host="$1"
      local probe_script
      local encoded_probe_script

      IFS= read -r -d "" probe_script <<'EOF' || true
    set -o pipefail
    reboot_needed="no"
    [ -f /var/run/reboot-required ] && reboot_needed="yes"
    LC_ALL=C apt-get -s upgrade 2>/dev/null | awk -v reboot_needed="$reboot_needed" '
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
        printf "%d\t%d\t%s\t%s\n", count + 0, held + 0, reboot_needed, (list == "" ? "-" : list)
      }
    '
    EOF
      encoded_probe_script=$(printf '%s' "$probe_script" | base64 -w 0)

      ssh -n -o BatchMode=yes -o ConnectTimeout=5 "$host" \
        "bash -c \"\$(printf '%s' '$encoded_probe_script' | base64 -d)\"" 2>/dev/null
    }

    check_host_status() {
      local host="$1"
      local check_output
      local upgradable_count
      local held_count
      local reboot_needed
      local package_list

      if ! check_output=$(probe_host_status "$host"); then
        printf "%-12s %-12s %-8s %-10s %s\n" "$host" "-" "-" "-" "UNREACHABLE"
        return 1
      fi

      IFS=$'\t' read -r upgradable_count held_count reboot_needed package_list <<<"$check_output"

      if [ "$reboot_needed" = "yes" ]; then
        reboot_hosts+=("$host")
      fi

      printf "%-12s %-12s %-8s %-10s %s\n" "$host" "$upgradable_count" "$held_count" "$reboot_needed" "$package_list"
    }

    update_single_host() {
      local host="$1"
      local remote_update_script
      local encoded_update_script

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
      encoded_update_script=$(printf '%s' "$remote_update_script" | base64 -w 0)

      log_info "Updating $host..."
      if ! ssh -t -o ConnectTimeout=5 "$host" \
        "bash -c \"\$(printf '%s' '$encoded_update_script' | base64 -d)\""
      then
        return 1
      fi
    }

    reboot_single_host() {
      local host="$1"

      log_info "Rebooting $host..."
      if ! ssh -t -o ConnectTimeout=5 "$host" \
        'if [ "$(id -u)" -eq 0 ]; then systemd-run --quiet --on-active=1s systemctl reboot; else sudo -v && sudo systemd-run --quiet --on-active=1s systemctl reboot; fi'
      then
        return 1
      fi

      log_success "Reboot scheduled on $host."
    }

    probe_reboot_required() {
      local host="$1"
      ssh -n -o BatchMode=yes -o ConnectTimeout=5 "$host" '
        if [ -e /etc/NIXOS ]; then
          if [ "$(readlink -f /run/booted-system/kernel)" != "$(readlink -f /run/current-system/kernel)" ]; then
            echo yes
          else
            echo no
          fi
        elif [ -f /var/run/reboot-required ]; then
          echo yes
        else
          echo no
        fi
      ' 2>/dev/null
    }

    reboot_pending_hosts() {
      local host
      local reboot_status
      local guest_reboot_hosts=()
      local hypervisor_reboot_hosts=()
      local ordered_reboot_hosts=()
      local probe_failed_hosts=()
      local reboot_failed_hosts=()

      for host in "$@"; do
        if [ "$host" = "truenas" ]; then
          log_warn "Skipping 'truenas': TrueNAS is an appliance managed via WebUI."
          continue
        fi

        if ! reboot_status=$(probe_reboot_required "$host"); then
          log_error "Failed to check reboot status on $host."
          probe_failed_hosts+=("$host")
          continue
        fi

        if [ "$reboot_status" = "yes" ]; then
          case "$host" in
            proxmox|pve) hypervisor_reboot_hosts+=("$host") ;;
            *) guest_reboot_hosts+=("$host") ;;
          esac
        fi
      done

      if [ "''${#guest_reboot_hosts[@]}" -gt 0 ]; then
        ordered_reboot_hosts+=("''${guest_reboot_hosts[@]}")
      fi
      if [ "''${#hypervisor_reboot_hosts[@]}" -gt 0 ]; then
        ordered_reboot_hosts+=("''${hypervisor_reboot_hosts[@]}")
      fi

      if [ "''${#ordered_reboot_hosts[@]}" -eq 0 ]; then
        if [ "''${#probe_failed_hosts[@]}" -gt 0 ]; then
          log_error "Failed hosts: ''${probe_failed_hosts[*]}"
          return 1
        fi
        log_success "No hosts require a reboot."
        return 0
      fi

      log_info "Hosts requiring reboot: ''${ordered_reboot_hosts[*]}"
      for host in "''${ordered_reboot_hosts[@]}"; do
        if ! reboot_single_host "$host"; then
          log_error "Failed to reboot $host."
          reboot_failed_hosts+=("$host")
        fi
      done

      if [ "''${#probe_failed_hosts[@]}" -gt 0 ] || [ "''${#reboot_failed_hosts[@]}" -gt 0 ]; then
        log_error "Failed hosts: ''${probe_failed_hosts[*]} ''${reboot_failed_hosts[*]}"
        return 1
      fi
    }

    fetch_running_docker_stacks() {
      ssh -n -o BatchMode=yes -o ConnectTimeout=5 "$DOCKER_HOST" 'docker compose ls --format json' 2>/dev/null
    }

    select_docker_stacks() {
      local stacks_json="$1"
      shift
      local all_rows
      local requested_stack
      local matched_row
      local missing_stack=false

      all_rows=$(jq -r '.[] | [.Name, .Status, .ConfigFiles] | @tsv' <<<"$stacks_json")
      if [ "$#" -eq 0 ]; then
        printf '%s\n' "$all_rows"
        return 0
      fi

      for requested_stack in "$@"; do
        if matched_row=$(
          awk -F'\t' -v target="$requested_stack" '$1 == target { print; found = 1 } END { exit !found }' <<<"$all_rows"
        ); then
          printf '%s\n' "$matched_row"
        else
          log_error "Docker stack '$requested_stack' is not running on $DOCKER_HOST." >&2
          missing_stack=true
        fi
      done

      [ "$missing_stack" = false ]
    }

    check_docker_stacks() {
      local stacks_json
      local selected_rows
      local stack_name
      local stack_status
      local config_files

      if ! stacks_json=$(fetch_running_docker_stacks); then
        log_error "Failed to query Docker Compose stacks on $DOCKER_HOST."
        return 1
      fi

      if ! selected_rows=$(select_docker_stacks "$stacks_json" "$@"); then
        return 1
      fi

      if [ -z "$selected_rows" ]; then
        log_info "No running Docker Compose stacks on $DOCKER_HOST."
        return 0
      fi

      printf "%b%-16s %-14s %s%b\n" "$BOLD" "DOCKER STACK" "STATUS" "CONFIG" "$RESET"
      while IFS=$'\t' read -r stack_name stack_status config_files; do
        [ -n "$stack_name" ] || continue
        printf "%-16s %-14s %s\n" "$stack_name" "$stack_status" "$config_files"
      done <<<"$selected_rows"
    }

    update_single_docker_stack() {
      local stack_name="$1"
      local config_files="$2"
      local encoded_config_files
      local remote_docker_script
      local encoded_docker_script

      encoded_config_files=$(printf '%s' "$config_files" | base64 -w 0)
      IFS= read -r -d "" remote_docker_script <<'EOF' || true
    set -euo pipefail
    config_files="$(printf '%s' "$ENCODED_CONFIG_FILES" | base64 -d)"
    IFS=',' read -r -a file_list <<<"$config_files"
    compose_args=()
    for compose_file in "''${file_list[@]}"; do
      compose_args+=(-f "$compose_file")
    done
    cd "$(dirname "''${file_list[0]}")"
    docker compose "''${compose_args[@]}" pull --ignore-buildable
    docker compose "''${compose_args[@]}" up -d
    EOF
      encoded_docker_script=$(printf '%s' "$remote_docker_script" | base64 -w 0)

      log_info "Updating Docker stack $stack_name ($DOCKER_HOST)..."
      ssh -n -o BatchMode=yes -o ConnectTimeout=5 "$DOCKER_HOST" \
        "ENCODED_CONFIG_FILES='$encoded_config_files' bash -c \"\$(printf '%s' '$encoded_docker_script' | base64 -d)\""
    }

    update_docker_stacks() {
      local confirm_each_stack="$1"
      shift
      local stacks_json
      local selected_rows
      local stack_name
      local stack_status
      local config_files
      local reply
      local updated_any=false
      local failed_stacks=()

      if ! stacks_json=$(fetch_running_docker_stacks); then
        log_error "Failed to query Docker Compose stacks on $DOCKER_HOST."
        return 1
      fi

      if ! selected_rows=$(select_docker_stacks "$stacks_json" "$@"); then
        return 1
      fi

      if [ -z "$selected_rows" ]; then
        log_info "No running Docker Compose stacks on $DOCKER_HOST."
        return 0
      fi

      while IFS=$'\t' read -r -u 3 stack_name stack_status config_files; do
        [ -n "$stack_name" ] || continue

        if [ "$confirm_each_stack" = true ]; then
          printf "Update Docker stack %s (%s)? [y/N] " "$stack_name" "$stack_status"
          IFS= read -r reply || reply=""
          case "$reply" in
            y|Y|yes|YES) ;;
            *)
              log_info "Skipped Docker stack $stack_name."
              continue
              ;;
          esac
        fi

        if update_single_docker_stack "$stack_name" "$config_files"; then
          updated_any=true
        else
          log_error "Failed to update Docker stack $stack_name."
          failed_stacks+=("$stack_name")
        fi
      done 3<<<"$selected_rows"

      if [ "$updated_any" = true ]; then
        log_info "Pruning dangling Docker images on $DOCKER_HOST..."
        if ! ssh -n -o BatchMode=yes -o ConnectTimeout=5 "$DOCKER_HOST" 'docker image prune -f'; then
          log_error "Failed to prune dangling Docker images on $DOCKER_HOST."
          failed_stacks+=("image-prune")
        fi
      fi

      if [ "''${#failed_stacks[@]}" -gt 0 ]; then
        log_error "Failed Docker tasks: ''${failed_stacks[*]}"
        return 1
      fi
    }

    check_only=false
    docker_only=false
    confirm_each_host=false
    reboot_only=false
    reboot_all_pending=false
    target_hosts=()

    while [ "$#" -gt 0 ]; do
      case "$1" in
        -c|--check)
          check_only=true
          shift
          ;;
        -d|--docker)
          docker_only=true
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
      if [ "$check_only" = true ] || [ "$docker_only" = true ] || [ "$confirm_each_host" = true ] || [ "$reboot_only" = true ] || [ "''${#target_hosts[@]}" -gt 0 ]; then
        log_error "--reboot-all cannot be combined with other flags or host arguments."
        exit 1
      fi
    fi

    if [ "$reboot_only" = true ]; then
      if [ "$check_only" = true ] || [ "$docker_only" = true ] || [ "$confirm_each_host" = true ] || [ "$reboot_all_pending" = true ]; then
        log_error "--reboot cannot be combined with other flags."
        exit 1
      fi

      if [ "''${#target_hosts[@]}" -eq 0 ]; then
        log_error "--reboot requires one or more explicit host names (e.g. update-homelab -r proxmox)."
        exit 1
      fi
    fi

    if [ "$docker_only" = true ]; then
      if [ "$check_only" = true ]; then
        if [ "''${#target_hosts[@]}" -gt 0 ]; then
          check_docker_stacks "''${target_hosts[@]}"
        else
          check_docker_stacks
        fi
        exit $?
      fi

      if [ "''${#target_hosts[@]}" -gt 0 ]; then
        update_docker_stacks "$confirm_each_host" "''${target_hosts[@]}"
      else
        update_docker_stacks "$confirm_each_host"
      fi
      docker_exit=$?
      if [ "$docker_exit" -eq 0 ]; then
        log_success "Docker update complete."
      fi
      exit "$docker_exit"
    fi

    if [ "''${#target_hosts[@]}" -eq 0 ]; then
      target_hosts=("''${DEFAULT_HOSTS[@]}")
    fi

    if [ "''${#target_hosts[@]}" -eq 0 ]; then
      log_error "No target hosts configured or specified."
      exit 1
    fi

    if [ "$reboot_all_pending" = true ]; then
      reboot_pending_hosts "''${target_hosts[@]}"
      exit $?
    fi

    includes_docker=false
    for host in "''${target_hosts[@]}"; do
      if [ "$host" = "$DOCKER_HOST" ]; then
        includes_docker=true
        break
      fi
    done

    failed_hosts=()
    reboot_hosts=()

    if [ "$check_only" = true ]; then
      printf "%b%-12s %-12s %-8s %-10s %s%b\n" "$BOLD" "HOST" "UPGRADABLE" "HELD" "REBOOT" "DETAILS" "$RESET"
    fi

    process_nixos_host_update() {
      local host="$1"
      local probe_output
      local status_state
      local reboot_needed
      local details
      local reply

      if ! probe_output=$(probe_nixos_host_status "$host"); then
        log_error "Failed to inspect $host."
        failed_hosts+=("$host")
        return 0
      fi

      IFS=$'\t' read -r status_state reboot_needed details <<<"$probe_output"
      case "$status_state" in
        not-nixos)
          log_warn "$host: Not running NixOS yet (pending migration); skipping."
          return 0
          ;;
        up-to-date)
          log_info "$host: NixOS configuration already up to date ($details)."
          if [ "$reboot_needed" = "yes" ]; then
            reboot_hosts+=("$host")
          fi
          return 0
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
            return 0
            ;;
        esac
      fi

      if ! update_single_nixos_host "$host"; then
        log_error "Failed to deploy NixOS configuration to $host."
        failed_hosts+=("$host")
        return 0
      fi

      if [ "$(probe_reboot_required "$host" || true)" = "yes" ]; then
        reboot_hosts+=("$host")
      fi
    }

    for host in "''${target_hosts[@]}"; do
      if [ "$host" = "truenas" ]; then
        log_warn "Skipping 'truenas': TrueNAS is an appliance managed via WebUI."
        continue
      fi

      if [ "$check_only" = true ]; then
        if is_nixos_host "$host"; then
          if ! check_nixos_host_status "$host"; then
            failed_hosts+=("$host")
          fi
        elif ! check_host_status "$host"; then
          failed_hosts+=("$host")
        fi
        continue
      fi

      if [ "$reboot_only" = true ]; then
        if ! reboot_single_host "$host"; then
          log_error "Failed to reboot $host."
          failed_hosts+=("$host")
        fi
        continue
      fi

      if is_nixos_host "$host"; then
        process_nixos_host_update "$host"
        continue
      fi

      if ! probe_output=$(probe_host_status "$host"); then
        log_error "Failed to inspect $host."
        failed_hosts+=("$host")
        continue
      fi

      IFS=$'\t' read -r upgradable_count held_count reboot_needed package_list <<<"$probe_output"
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

      if ! update_single_host "$host"; then
        log_error "Failed to update $host."
        failed_hosts+=("$host")
        continue
      fi

      if [ "$(probe_reboot_required "$host" || true)" = "yes" ]; then
        reboot_hosts+=("$host")
      fi
    done

    if [ "$check_only" = true ]; then
      if [ "$includes_docker" = true ]; then
        echo ""
        if ! check_docker_stacks; then
          failed_hosts+=("docker (containers)")
        fi
      fi
      if [ "''${#reboot_hosts[@]}" -gt 0 ]; then
        echo ""
        log_warn "Pending reboot required on: ''${reboot_hosts[*]} (run 'update-homelab -r <host>' or 'update-homelab -ra' when ready)."
      fi
      [ "''${#failed_hosts[@]}" -eq 0 ]
      exit $?
    fi

    if [ "$reboot_only" = true ]; then
      if [ "''${#failed_hosts[@]}" -gt 0 ]; then
        log_error "Failed to reboot: ''${failed_hosts[*]}"
        exit 1
      fi
      exit 0
    fi

    if [ "$includes_docker" = true ]; then
      echo ""
      if ! update_docker_stacks "$confirm_each_host"; then
        failed_hosts+=("docker (containers)")
      fi
    fi

    echo ""
    if [ "''${#reboot_hosts[@]}" -gt 0 ]; then
      log_warn "Pending reboot required on: ''${reboot_hosts[*]} (run 'update-homelab -r <host>' or 'update-homelab -ra' when ready)."
    else
      log_success "No hosts require a reboot."
    fi

    if [ "''${#failed_hosts[@]}" -gt 0 ]; then
      log_error "Failed hosts: ''${failed_hosts[*]}"
      exit 1
    fi

    log_success "Homelab update complete."
  '';
}
