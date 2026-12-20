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
  defaultAptHosts =
    pkgs.lib.filter (name: (externalHosts ? ${name}) && !(builtins.elem name nixServerHosts))
      [
        "proxmox"
      ];
  defaultHosts = defaultAptHosts ++ nixServerHosts;
  nixosRebootReasonsSnippet = buildNixosRebootReasonsSnippet "/run/current-system";
in
pkgs.writeShellApplication {
  name = "update-homelab";

  runtimeInputs = [
    pkgs.coreutils
    pkgs.gawk
    pkgs.nix
    pkgs.nixos-rebuild-ng
    pkgs.openssh
  ];

  text = ''
    ${logHelpers}

    REPO="${config_path}"
    NIXOS_HOSTS=(${pkgs.lib.concatMapStringsSep " " pkgs.lib.escapeShellArg nixServerHosts})
    DEFAULT_HOSTS=(${pkgs.lib.concatMapStringsSep " " pkgs.lib.escapeShellArg defaultHosts})

    print_usage() {
      cat <<EOF
    Usage: update-homelab [OPTIONS] [HOST...]

    Check and update Debian/Ubuntu homelab hosts (apt) and NixOS server VMs
    (nixos-rebuild --target-host) over SSH.

    Default behavior (no arguments):
      1. Debian/Ubuntu hosts: pre-checks passwordlessly via 'apt-get -s upgrade'
         (using the host's apt-daily cache), skips hosts with 0 actionable
         upgrades (including phased/held-back packages), and only prompts for
         sudo to run apt-get update, upgrade -y, and autoremove -y when packages
         are ready to install.
      2. NixOS server VMs: compares /run/current-system against the local flake
         evaluation ($REPO) and deploys with 'nixos-rebuild switch --target-host --sudo'
         when outdated.
      - Never runs dist-upgrade/full-upgrade (major apt upgrades remain manual)
      - Never reboots hosts automatically (reminds you which hosts have a pending reboot)
      - Never updates or reboots TrueNAS (managed via WebUI and doco-cd + Renovate)

    Default hosts: ''${DEFAULT_HOSTS[*]:-none}
    NixOS server hosts: ''${NIXOS_HOSTS[*]:-none}

    Options:
      -c,  --check        Read-only status check (apt/NixOS updates and reboot flags)
      -i,  --interactive  Prompt [y/N] before applying updates to each host
      -r,  --reboot       Reboot-only mode: reboot the specified host(s) (cannot be combined with other flags)
      -ra, --reboot-all   Reboot-only mode: reboot all default hosts with a pending reboot (standalone flag only)
      -h,  --help         Show this help message

    Examples:
      update-homelab --check                  # Inspect pending updates and NixOS drift
      update-homelab                          # Update default hosts (apt + NixOS)
      update-homelab -i proxmox ssh-jump      # Update specific hosts with per-host [y/N] prompt
      update-homelab -r proxmox               # Reboot proxmox only
      update-homelab -ra                      # Reboot only hosts with a pending boot/system reboot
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
      local reboot_needed
      local reboot_reasons
      local remote_system
      local local_system
      local short_remote
      local short_local
      local reboot_suffix=""

      if ! remote_probe=$(
        ssh -n -o BatchMode=yes -o ConnectTimeout=5 "$host" '
          [ -e /etc/NIXOS ] || exit 1
          current_system=$(readlink -f /run/current-system)
          ${nixosRebootReasonsSnippet}
          if [ -n "$reboot_reasons" ]; then
            printf "yes\t%s\t%s\n" "$reboot_reasons" "$current_system"
          else
            printf "no\t-\t%s\n" "$current_system"
          fi
        ' 2>/dev/null
      ); then
        return 1
      fi

      IFS=$'\t' read -r reboot_needed reboot_reasons remote_system <<<"$remote_probe"

      if ! local_system=$(
        nix eval --no-write-lock-file --raw \
          "$REPO#nixosConfigurations.$host.config.system.build.toplevel.outPath" 2>/dev/null
      ); then
        return 1
      fi

      if [ "$reboot_needed" = "yes" ] && [ "$reboot_reasons" != "-" ]; then
        reboot_suffix="; reboot: $reboot_reasons"
      fi

      short_remote=$(short_store_hash "$remote_system")
      if [ "$remote_system" = "$local_system" ]; then
        printf "up-to-date\t%s\t%s%s\n" "$reboot_needed" "$short_remote" "$reboot_suffix"
      else
        short_local=$(short_store_hash "$local_system")
        printf "outdated\t%s\t%s -> %s%s\n" "$reboot_needed" "$short_remote" "$short_local" "$reboot_suffix"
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
      local probe_output
      local reboot_status
      local reboot_reasons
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

        if ! probe_output=$(probe_reboot_required "$host"); then
          log_error "Failed to check reboot status on $host."
          probe_failed_hosts+=("$host")
          continue
        fi

        IFS=$'\t' read -r reboot_status reboot_reasons <<<"$probe_output"
        if [ "$reboot_status" = "yes" ]; then
          log_info "$host: Reboot pending ($reboot_reasons)."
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

    check_only=false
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
        log_error "--reboot requires one or more explicit host names (e.g. update-homelab -r proxmox)."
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

    if [ "$reboot_all_pending" = true ]; then
      reboot_pending_hosts "''${target_hosts[@]}"
      exit $?
    fi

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
      local post_reboot_status
      local post_reboot_reasons

      if ! probe_output=$(probe_nixos_host_status "$host"); then
        log_error "Failed to inspect $host."
        failed_hosts+=("$host")
        return 0
      fi

      IFS=$'\t' read -r status_state reboot_needed details <<<"$probe_output"
      case "$status_state" in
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

      IFS=$'\t' read -r post_reboot_status post_reboot_reasons <<<"$(probe_reboot_required "$host" || printf 'no\t-\n')"
      if [ "$post_reboot_status" = "yes" ]; then
        log_warn "$host: Reboot required to apply: $post_reboot_reasons"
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

      IFS=$'\t' read -r post_reboot_status _ <<<"$(probe_reboot_required "$host" || printf 'no\t-\n')"
      if [ "$post_reboot_status" = "yes" ]; then
        reboot_hosts+=("$host")
      fi
    done

    if [ "$check_only" = true ]; then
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
