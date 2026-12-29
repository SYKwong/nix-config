default:
    @just --list

# Rebuild, stage boot entry, and activate live system generation
switch:
    rebuild

# Build and stage next boot generation without switching live
boot:
    sudo nixos-rebuild boot --flake ".#$(hostname)"

# Build locally and deploy outdated NixOS server VMs in parallel (all server VMs when omitted; pass -f/--force to redeploy)
deploy *args:
    deploy-nixos-hosts {{ args }}

# Format and lint repository code via treefmt-nix
format:
    nix fmt

# Format Markdown files on demand via pinned prettier
format-md:
    nix run --inputs-from . nixpkgs#prettier -- --write "**/*.md"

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

# Build tarball and provision an unprivileged NixOS Proxmox LXC container
provision-lxc *args:
    provision-proxmox-lxc {{ args }}

# Onboard a fresh bare-metal Proxmox VE node (SSH keys, repos, VLAN bridge, sshd hardening)
setup-pve-node *args:
    setup-proxmox-node {{ args }}

# Sync private wallpapers, update wallpapers input, rebuild, and open auto-merge MR
wallpaper:
    update-wallpaper

# Rekey all agenix secrets
rekey:
    cd secrets && agenix -r

# Sync configured Git repositories on demand (pass --list, -p/--pull-only, or repo names)
sync *args:
    git-auto-sync {{ args }}

# Inspect user systemd timers (git-auto-sync)
timers:
    systemctl --user list-timers --no-pager --full 'git-auto-sync-*'

# Show recent journal logs for a user systemd service (default: git-auto-sync-*)
logs unit='git-auto-sync-*' lines='50':
    journalctl --user -u '{{ unit }}' -n {{ lines }} --no-pager
