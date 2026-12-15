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
        "unifi"
      ];
  defaultHosts = defaultAptHosts ++ nixServerHosts;
  truenasHost = if externalHosts ? truenas then "truenas" else "";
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
    TRUENAS_HOST=${pkgs.lib.escapeShellArg truenasHost}
    TRUENAS_STACKS_DIR="/mnt/apps/stacks"

    print_usage() {
      cat <<EOF
    Usage: update-homelab [OPTIONS] [HOST...]

    Check and update Debian/Ubuntu homelab hosts (apt), NixOS server VMs
    (nixos-rebuild --target-host), and TrueNAS Dockge / Compose stacks over SSH.

    Default behavior (no arguments):
      1. Debian/Ubuntu hosts: pre-checks passwordlessly via 'apt-get -s upgrade'
         (using the host's apt-daily cache), skips hosts with 0 actionable
         upgrades (including phased/held-back packages), and only prompts for
         sudo to run apt-get update, upgrade -y, and autoremove -y when packages
         are ready to install.
      2. NixOS server VMs: compares /run/current-system against the local flake
         evaluation ($REPO) and deploys with 'nixos-rebuild switch --target-host --sudo'
         when outdated.
      3. TrueNAS Dockge & Compose stacks ('$TRUENAS_HOST'): pre-checks passwordlessly
         via 'midclt' (app.query + app.image.query) and only updates 'dockge' (via
         midclt) or Compose stacks under $TRUENAS_STACKS_DIR that have image updates
         available (TrueNAS OS updates remain WebUI-managed).
      - Never runs dist-upgrade/full-upgrade (major apt upgrades remain manual)
      - Never reboots hosts automatically (reminds you which hosts have a pending reboot)
      - Skips TrueNAS OS updates/reboots (managed via WebUI)

    Default hosts: ''${DEFAULT_HOSTS[*]:-none}
    NixOS server hosts: ''${NIXOS_HOSTS[*]:-none}
    TrueNAS stacks host: ''${TRUENAS_HOST:-none}

    Options:
      -c,  --check        Read-only status check (apt/NixOS updates, reboot flags, and TrueNAS Dockge/stacks)
      -d,  --docker       TrueNAS Docker/Dockge mode: skip host updates; check (-c) or live-pull/update 'dockge' and running Compose stacks under $TRUENAS_STACKS_DIR (optional stack names)
      -i,  --interactive  Prompt [y/N] before applying host updates or each TrueNAS stack update
      -r,  --reboot       Reboot-only mode: reboot the specified host(s) (cannot be combined with other flags)
      -ra, --reboot-all   Reboot-only mode: reboot all default hosts with a pending reboot (standalone flag only)
      -h,  --help         Show this help message

    Examples:
      update-homelab --check                  # Inspect pending updates, NixOS drift, and TrueNAS Dockge/stacks
      update-homelab                          # Update default hosts (apt + NixOS) and outdated TrueNAS stacks
      update-homelab -d                       # Update Dockge (midclt) and all running TrueNAS Compose stacks
      update-homelab -d -c                    # Passwordlessly check TrueNAS Dockge and stack image updates
      update-homelab -d -i dockge downloads   # Interactively update specific TrueNAS targets only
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

    probe_truenas_stacks() {
      local probe_script
      local encoded_probe_script

      IFS= read -r -d "" probe_script <<'EOF' || true
    import json
    import os
    import re
    import subprocess


    def normalize_image(ref):
      ref = ref.strip().strip('"\x27')
      if not ref or "@" in ref:
        return ref
      for prefix in ("docker.io/library/", "docker.io/"):
        if ref.startswith(prefix):
          ref = ref[len(prefix):]
      last_slash = ref.rfind("/")
      last_colon = ref.rfind(":")
      if last_colon <= last_slash:
        ref += ":latest"
      return ref


    apps = json.loads(subprocess.check_output(["midclt", "call", "app.query"], text=True))
    images = json.loads(subprocess.check_output(["midclt", "call", "app.image.query"], text=True))
    update_map = {}
    for img in images:
      for tag in img.get("repo_tags") or []:
        update_map[normalize_image(tag)] = bool(img.get("update_available"))

    for app in apps:
      if app.get("name") != "dockge":
        continue
      state = app.get("state", "UNKNOWN")
      is_custom = bool(app.get("custom_app"))
      imgs = app.get("active_workloads", {}).get("images") or []
      outdated_imgs = []
      for i in imgs:
        norm = normalize_image(i)
        if update_map.get(norm) and norm not in outdated_imgs:
          outdated_imgs.append(norm)
      if is_custom:
        has_update = bool(app.get("image_updates_available")) or bool(outdated_imgs)
      else:
        has_update = bool(app.get("upgrade_available") or app.get("image_updates_available") or outdated_imgs)
      detail = ", ".join(outdated_imgs) if outdated_imgs else (", ".join(imgs) if imgs else "-")
      kind = "custom-app" if is_custom else "catalog-app"
      print(f"app\tdockge\t{state}\t{1 if has_update else 0}\t{kind}\t{detail}")

    stacks_dir = os.environ["TRUENAS_STACKS_DIR"]
    if os.path.isdir(stacks_dir):
      for entry in sorted(os.listdir(stacks_dir)):
        sdir = os.path.join(stacks_dir, entry)
        if not os.path.isdir(sdir):
          continue
        compose_path = None
        for candidate in ("compose.yaml", "compose.yml", "docker-compose.yaml", "docker-compose.yml"):
          p = os.path.join(sdir, candidate)
          if os.path.isfile(p):
            compose_path = p
            break
        if not compose_path:
          continue
        outdated = []
        with open(compose_path, "r", encoding="utf-8", errors="ignore") as f:
          for line in f:
            m = re.match(r"^\s*image\s*:\s*([^#\s]+)", line)
            if not m:
              continue
            norm = normalize_image(m.group(1))
            if update_map.get(norm) and norm not in outdated:
              outdated.append(norm)
        detail = ", ".join(outdated) if outdated else "up to date"
        print(f"stack\t{entry}\tcompose\t{len(outdated)}\t{compose_path}\t{detail}")
    EOF
      encoded_probe_script=$(printf '%s' "$probe_script" | base64 -w 0)

      ssh -n -o BatchMode=yes -o ConnectTimeout=5 "$TRUENAS_HOST" \
        "TRUENAS_STACKS_DIR='$TRUENAS_STACKS_DIR' python3 -c \"import base64; exec(base64.b64decode('$encoded_probe_script').decode())\""
    }

    select_truenas_targets() {
      local rows="$1"
      shift
      local requested_name
      local matched_row
      local missing_target=false

      if [ "$#" -eq 0 ]; then
        printf '%s\n' "$rows"
        return 0
      fi

      for requested_name in "$@"; do
        if matched_row=$(
          awk -F'\t' -v target="$requested_name" '$2 == target { print; found = 1 } END { exit !found }' <<<"$rows"
        ); then
          printf '%s\n' "$matched_row"
        else
          log_error "TrueNAS target '$requested_name' not found on $TRUENAS_HOST." >&2
          missing_target=true
        fi
      done

      [ "$missing_target" = false ]
    }

    check_truenas_stacks() {
      local rows
      local selected_rows
      local row_type
      local target_name
      local target_state
      local update_count
      local target_kind
      local details
      local display_state

      if [ -z "$TRUENAS_HOST" ]; then
        log_error "No TrueNAS host configured in secrets/keys.nix (externalHosts.truenas)."
        return 1
      fi

      if ! rows=$(probe_truenas_stacks); then
        log_error "Failed to query TrueNAS stacks on $TRUENAS_HOST."
        return 1
      fi

      if ! selected_rows=$(select_truenas_targets "$rows" "$@"); then
        return 1
      fi

      if [ -z "$selected_rows" ]; then
        log_info "No TrueNAS Dockge app or Compose stacks found on $TRUENAS_HOST."
        return 0
      fi

      printf "%b%-16s %-12s %-12s %-10s %s%b\n" "$BOLD" "TRUENAS TARGET" "TYPE" "STATE" "UPDATES" "DETAILS" "$RESET"
      while IFS=$'\t' read -r row_type target_name target_state update_count target_kind details; do
        [ -n "$target_name" ] || continue
        if [ "$row_type" = "app" ]; then
          display_state="$target_state"
        else
          display_state="stack"
          target_kind="compose"
        fi
        printf "%-16s %-12s %-12s %-10s %s\n" "$target_name" "$target_kind" "$display_state" "$update_count" "$details"
      done <<<"$selected_rows"
    }

    update_truenas_dockge_app() {
      local app_kind="$1"
      local app_state="$2"
      local dockge_script
      local encoded_dockge_script

      if [ "$app_state" != "RUNNING" ]; then
        log_warn "Skipping dockge (state: $app_state); start it in TrueNAS WebUI before updating."
        return 0
      fi

      IFS= read -r -d "" dockge_script <<'EOF' || true
    import json
    import os
    import subprocess


    def normalize_image(ref):
      ref = ref.strip().strip('"\x27')
      if not ref or "@" in ref:
        return ref
      for prefix in ("docker.io/library/", "docker.io/"):
        if ref.startswith(prefix):
          ref = ref[len(prefix):]
      last_slash = ref.rfind("/")
      last_colon = ref.rfind(":")
      if last_colon <= last_slash:
        ref += ":latest"
      return ref


    def get_dockge_entry():
      apps = json.loads(subprocess.check_output(["midclt", "call", "app.query"], text=True))
      for app in apps:
        if app.get("name") == "dockge":
          return app
      raise RuntimeError("dockge app not found via midclt app.query")


    def get_dockge_image_ids():
      app = get_dockge_entry()
      imgs = {normalize_image(i) for i in (app.get("active_workloads", {}).get("images") or [])}
      images = json.loads(subprocess.check_output(["midclt", "call", "app.image.query"], text=True))
      return sorted({
        img["id"]
        for img in images
        if any(normalize_image(tag) in imgs for tag in (img.get("repo_tags") or []))
      })


    app_kind = os.environ["DOCKGE_KIND"]
    if app_kind == "custom-app":
      before_ids = get_dockge_image_ids()
      subprocess.check_call(
        ["midclt", "call", "-j", "-jp", "description", "app.pull_images", "dockge", json.dumps({"redeploy": False})]
      )
      after_ids = get_dockge_image_ids()
      if after_ids != before_ids:
        print("New image pulled for dockge; redeploying via TrueNAS middleware...")
        subprocess.check_call(["midclt", "call", "-j", "-jp", "description", "app.redeploy", "dockge"])
      else:
        print("dockge: Already up to date (no redeploy needed).")
    else:
      app = get_dockge_entry()
      if app.get("upgrade_available"):
        print("Upgrading dockge catalog app via TrueNAS middleware...")
        subprocess.check_call(["midclt", "call", "-j", "-jp", "description", "app.upgrade", "dockge"])
      else:
        print("dockge: Already up to date.")
    EOF
      encoded_dockge_script=$(printf '%s' "$dockge_script" | base64 -w 0)

      log_info "Checking/updating TrueNAS Dockge app ($TRUENAS_HOST via midclt)..."
      ssh -n -o BatchMode=yes -o ConnectTimeout=5 "$TRUENAS_HOST" \
        "DOCKGE_KIND='$app_kind' python3 -c \"import base64; exec(base64.b64decode('$encoded_dockge_script').decode())\""
    }

    update_truenas_compose_stacks() {
      local selected_stacks_b64
      local remote_compose_script
      local encoded_compose_script

      selected_stacks_b64=$(printf '%s\n' "$@" | base64 -w 0)
      IFS= read -r -d "" remote_compose_script <<'EOF' || true
    set -euo pipefail

    if [ "$(id -u)" -eq 0 ] || [ -w /var/run/docker.sock ]; then
      run_docker() { docker "$@"; }
    else
      sudo -v
      run_docker() { sudo docker "$@"; }
    fi

    stacks_json=$(run_docker compose ls --format json)
    running_map=$(
      STACKS_JSON="$stacks_json" TRUENAS_STACKS_DIR="$TRUENAS_STACKS_DIR" python3 - <<'PY'
    import json
    import os

    prefix = os.environ["TRUENAS_STACKS_DIR"].rstrip("/") + "/"
    projects = json.loads(os.environ["STACKS_JSON"] or "[]")
    for proj in projects:
      name = proj.get("Name") or ""
      config_files = proj.get("ConfigFiles") or ""
      files = [f.strip() for f in config_files.split(",") if f.strip()]
      if name and files and all(f.startswith(prefix) for f in files):
        print(f"{name}\t{','.join(files)}")
    PY
    )

    decoded_targets=$(printf '%s' "$SELECTED_STACKS_B64" | base64 -d)
    updated_any=false
    failed_stacks=()

    while IFS= read -r stack_name; do
      [ -n "$stack_name" ] || continue
      config_files=$(
        awk -F'\t' -v target="$stack_name" '$1 == target { print $2; found = 1; exit } END { exit !found }' <<<"$running_map" || true
      )
      if [ -z "$config_files" ]; then
        printf 'Warning: Skipping %s: stack is not currently running under %s.\n' "$stack_name" "$TRUENAS_STACKS_DIR" >&2
        continue
      fi

      IFS=',' read -r -a file_list <<<"$config_files"
      compose_args=()
      for compose_file in "''${file_list[@]}"; do
        compose_args+=(-f "$compose_file")
      done

      printf 'Updating TrueNAS Compose stack %s...\n' "$stack_name"
      if (
        cd "$(dirname "''${file_list[0]}")"
        run_docker compose "''${compose_args[@]}" pull --ignore-buildable
        run_docker compose "''${compose_args[@]}" up -d
      ); then
        updated_any=true
      else
        printf 'Error: Failed to update TrueNAS Compose stack %s.\n' "$stack_name" >&2
        failed_stacks+=("$stack_name")
      fi
    done <<<"$decoded_targets"

    if [ "$updated_any" = true ]; then
      printf 'Pruning dangling Docker images on %s...\n' "$(hostname)"
      run_docker image prune -f
    fi

    if [ "''${#failed_stacks[@]}" -gt 0 ]; then
      printf 'Failed stacks: %s\n' "''${failed_stacks[*]}" >&2
      exit 1
    fi
    EOF
      encoded_compose_script=$(printf '%s' "$remote_compose_script" | base64 -w 0)

      ssh -t -o ConnectTimeout=5 "$TRUENAS_HOST" \
        "SELECTED_STACKS_B64='$selected_stacks_b64' TRUENAS_STACKS_DIR='$TRUENAS_STACKS_DIR' bash -c \"\$(printf '%s' '$encoded_compose_script' | base64 -d)\""
    }

    update_truenas_stacks() {
      local confirm_each="$1"
      local force_all="$2"
      shift 2
      local rows
      local selected_rows
      local row_type
      local target_name
      local target_state
      local update_count
      local target_kind
      local details
      local reply
      local update_dockge=false
      local dockge_kind=""
      local dockge_state=""
      local selected_compose_stacks=()
      local failed=false

      if [ -z "$TRUENAS_HOST" ]; then
        log_error "No TrueNAS host configured in secrets/keys.nix (externalHosts.truenas)."
        return 1
      fi

      if ! rows=$(probe_truenas_stacks); then
        log_error "Failed to query TrueNAS stacks on $TRUENAS_HOST."
        return 1
      fi

      if ! selected_rows=$(select_truenas_targets "$rows" "$@"); then
        return 1
      fi

      if [ -z "$selected_rows" ]; then
        log_info "No TrueNAS Dockge app or Compose stacks found on $TRUENAS_HOST."
        return 0
      fi

      while IFS=$'\t' read -r -u 3 row_type target_name target_state update_count target_kind details; do
        [ -n "$target_name" ] || continue

        if [ "$force_all" = false ] && [ "$update_count" -eq 0 ]; then
          log_info "$TRUENAS_HOST/$target_name: Already up to date."
          continue
        fi

        if [ "$confirm_each" = true ]; then
          printf "Update TrueNAS %s (%s)? [y/N] " "$target_name" "$details"
          IFS= read -r reply || reply=""
          case "$reply" in
            y|Y|yes|YES) ;;
            *)
              log_info "Skipped TrueNAS $target_name."
              continue
              ;;
          esac
        fi

        if [ "$row_type" = "app" ] && [ "$target_name" = "dockge" ]; then
          update_dockge=true
          dockge_kind="$target_kind"
          dockge_state="$target_state"
        elif [ "$row_type" = "stack" ]; then
          selected_compose_stacks+=("$target_name")
        fi
      done 3<<<"$selected_rows"

      if [ "$update_dockge" = false ] && [ "''${#selected_compose_stacks[@]}" -eq 0 ]; then
        log_info "$TRUENAS_HOST: All Dockge targets already up to date."
        return 0
      fi

      if [ "$update_dockge" = true ]; then
        if ! update_truenas_dockge_app "$dockge_kind" "$dockge_state"; then
          log_error "Failed to update Dockge app on $TRUENAS_HOST."
          failed=true
        fi
      fi

      if [ "''${#selected_compose_stacks[@]}" -gt 0 ]; then
        if ! update_truenas_compose_stacks "''${selected_compose_stacks[@]}"; then
          log_error "Failed to update TrueNAS Compose stacks on $TRUENAS_HOST."
          failed=true
        fi
      fi

      [ "$failed" = false ]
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
          check_truenas_stacks "''${target_hosts[@]}"
        else
          check_truenas_stacks
        fi
        exit $?
      fi

      if [ "''${#target_hosts[@]}" -gt 0 ]; then
        update_truenas_stacks "$confirm_each_host" true "''${target_hosts[@]}"
      else
        update_truenas_stacks "$confirm_each_host" true
      fi
      docker_exit=$?
      if [ "$docker_exit" -eq 0 ]; then
        log_success "TrueNAS Dockge update complete."
      fi
      exit "$docker_exit"
    fi

    explicit_hosts=false
    if [ "''${#target_hosts[@]}" -gt 0 ]; then
      explicit_hosts=true
    else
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

    include_truenas_stacks=false
    if [ "$explicit_hosts" = false ] && [ -n "$TRUENAS_HOST" ]; then
      include_truenas_stacks=true
    elif [ "$explicit_hosts" = true ]; then
      for host in "''${target_hosts[@]}"; do
        if [ "$host" = "truenas" ]; then
          include_truenas_stacks=true
          break
        fi
      done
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
        if [ "$reboot_only" = true ]; then
          log_warn "Skipping 'truenas': TrueNAS is an appliance managed via WebUI."
        else
          log_info "truenas: Skipping OS updates (managed via WebUI); handling Dockge & Compose stacks below."
        fi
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
      if [ "$include_truenas_stacks" = true ]; then
        echo ""
        if ! check_truenas_stacks; then
          failed_hosts+=("truenas (stacks)")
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

    if [ "$include_truenas_stacks" = true ]; then
      echo ""
      if ! update_truenas_stacks "$confirm_each_host" false; then
        failed_hosts+=("truenas (stacks)")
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
