default:
    @just --list

# Rebuild, stage boot entry, and activate live system generation
switch:
    rebuild

# Build and stage next boot generation without switching live
boot:
    sudo nixos-rebuild boot --flake ".#$(hostname)"

# Build locally, deploy a remote NixOS host, and check if a reboot is needed
deploy host:
    #!/usr/bin/env bash
    set -euo pipefail
    nixos-rebuild switch --flake ".#{{ host }}" --target-host "{{ host }}" --sudo
    if ! reasons=$(
        ssh -n -o BatchMode=yes -o ConnectTimeout=5 "{{ host }}" '
            reasons=""
            for boot_part in kernel initrd kernel-modules firmware; do
                booted_path="/run/booted-system/$boot_part"
                current_path="/run/current-system/$boot_part"
                if [ -e "$booted_path" ] && [ -e "$current_path" ] && [ "$(readlink -f "$booted_path")" != "$(readlink -f "$current_path")" ]; then
                    reasons="${reasons:+$reasons, }$boot_part"
                fi
            done
            if [ -f /run/booted-system/kernel-params ] && [ -f /run/current-system/kernel-params ] && ! cmp -s /run/booted-system/kernel-params /run/current-system/kernel-params; then
                reasons="${reasons:+$reasons, }kernel-params"
            fi
            printf "%s\n" "$reasons"
        '
    ); then
        printf '==> [WARN] Deployed %s, but failed to check pending reboot status.\n' "{{ host }}" >&2
        exit 0
    fi
    if [ -n "$reasons" ]; then
        printf '\n==> [NOTICE] %s requires a reboot to apply: %s\n' "{{ host }}" "$reasons"
        printf '    Run: update-homelab -r %s\n' "{{ host }}"
    else
        printf '==> [OK] %s: No reboot required.\n' "{{ host }}"
    fi

# Format and lint repository via treefmt-nix
format:
    nix fmt

# Run formatting checks and verify flake evaluation
check:
    nix fmt -- --fail-on-change
    nix flake check --no-build

# Evaluate a single host's system toplevel derivation
eval host=`hostname`:
    nix eval ".#nixosConfigurations.{{ host }}.config.system.build.toplevel.drvPath"

# Build the custom NixOS installer ISO
build-iso:
    nix build .#nixosConfigurations.installer.config.system.build.isoImage

# Sync private wallpapers, update wallpapers input, rebuild, and open auto-merge MR
wallpaper:
    update-wallpaper

# Rekey all agenix secrets
rekey:
    cd secrets && agenix -r

# Force-run flake-update-verifier on demand
verify:
    flake-update-verifier --force

# Sync configured Git repositories on demand (pass --list, -p/--pull-only, or repo names)
sync *args:
    git-auto-sync {{ args }}

# Inspect user systemd timers (git-auto-sync and flake-update-verifier)
timers:
    systemctl --user list-timers --no-pager --full 'git-auto-sync-*' 'flake-update-verifier.timer'

# Show recent journal logs for a user systemd service (default: git-auto-sync-*)
logs unit='git-auto-sync-*' lines='50':
    journalctl --user -u '{{ unit }}' -n {{ lines }} --no-pager
