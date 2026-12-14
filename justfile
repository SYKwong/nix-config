default:
    @just --list

# Rebuild, stage boot entry, and activate live system generation
switch:
    rebuild

# Build and stage next boot generation without switching live
boot:
    sudo nixos-rebuild boot --flake ".#$(hostname)"

# Build locally and deploy a remote NixOS host configuration
deploy host:
    nixos-rebuild switch --flake ".#{{ host }}" --target-host "{{ host }}" --sudo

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
