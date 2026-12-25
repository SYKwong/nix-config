default:
    @just --list

# Rebuild, stage boot entry, and activate live system generation
switch:
    rebuild

# Build and stage next boot generation without switching live
boot:
    sudo nixos-rebuild boot --flake ".#$(hostname)"

# Build locally and deploy NixOS server VMs (all server VMs when omitted; checks pending reboot)
deploy *hosts:
    #!/usr/bin/env bash
    set -euo pipefail
    local_host="$(hostname)"
    targets=({{ hosts }})
    if [ "${#targets[@]}" -eq 0 ]; then
        mapfile -t targets < <(
            nix eval --no-write-lock-file --raw .#lib.hostInfo --apply 'hosts:
                builtins.concatStringsSep "\n" (
                    builtins.sort builtins.lessThan (
                        builtins.filter (name: (hosts.${name}.role or "workstation") == "server") (builtins.attrNames hosts)
                    )
                )
            '
        )
    fi
    if [ "${#targets[@]}" -eq 0 ] || [ -z "${targets[0]}" ]; then
        printf '==> [INFO] No NixOS server VMs declared in outputs.nix.\n'
        exit 0
    fi
    for target in "${targets[@]}"; do
        if [ "$target" = "$local_host" ]; then
            printf '==> [ERROR] Refusing to deploy local host %s via just deploy; use '\''just switch'\'' (or '\''nrs'\'') instead.\n' "$target" >&2
            exit 1
        fi
    done
    failed_hosts=()
    reboot_hosts=()
    for target in "${targets[@]}"; do
        printf '==> [INFO] Deploying %s...\n' "$target"
        if ! nixos-rebuild switch --flake ".#$target" --target-host "$target" --sudo; then
            printf '==> [ERROR] Failed to deploy %s.\n' "$target" >&2
            failed_hosts+=("$target")
            continue
        fi
        if ! reasons=$(
            ssh -n -o BatchMode=yes -o ConnectTimeout=5 "$target" '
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
            printf '==> [WARN] Deployed %s, but failed to check pending reboot status.\n' "$target" >&2
            continue
        fi
        if [ -n "$reasons" ]; then
            printf '==> [NOTICE] %s requires a reboot to apply: %s\n' "$target" "$reasons"
            reboot_hosts+=("$target")
        else
            printf '==> [OK] %s: No reboot required.\n' "$target"
        fi
    done
    if [ "${#reboot_hosts[@]}" -gt 0 ]; then
        printf '\n==> [NOTICE] Pending reboot required on: %s (run '\''update-homelab -r <host>'\'' or '\''update-homelab -ra'\'')\n' "${reboot_hosts[*]}"
    fi
    if [ "${#failed_hosts[@]}" -gt 0 ]; then
        printf '==> [ERROR] Failed deployments: %s\n' "${failed_hosts[*]}" >&2
        exit 1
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

# Provision a Proxmox KVM guest and bootstrap NixOS via nixos-anywhere
provision-vm *args:
    provision-proxmox-vm {{ args }}

# Onboard a fresh bare-metal Proxmox VE node (SSH keys, repos, VLAN bridge, sshd hardening)
setup-pve-node *args:
    setup-proxmox-node {{ args }}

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
