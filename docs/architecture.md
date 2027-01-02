---
title: Flake Architecture & Repository Layout
description: Fleet architecture, Nix flakes organization, module taxonomy, and out-of-store dotfile symlinks.
---

This repository manages a fleet of declarative NixOS machines and user environments using Nix flakes, centralized module abstractions, and out-of-store dotfile symlinks.

---

## High-Level Architecture

The repository separates system-level privileges from user-space configurations and keeps host-specific hardware details decoupled from generic feature modules:

```mermaid
graph TD
    flake["flake.nix"] --> outputs["outputs.nix"]
    outputs --> hosts["hosts/<hostname>/<br/>(disko, hardware, config)"]
    outputs --> sys_modules["modules/<br/>(systemd, boot, hardware, udev)"]
    sys_modules --> home_mgr["home/<br/>(via modules/home-manager/)"]
    outputs --> overlays["overlays/<br/>(nixpkgs overrides)"]
    home_mgr --> config["config/<br/>(live out-of-store symlinks)"]
    hosts --> secrets["secrets/<br/>(agenix encrypted .age)"]
    sys_modules --> secrets
```

---

## Repository Layout

```text
nix-config/
├── flake.nix                   # Flake input definitions and lockfile reference
├── outputs.nix                 # Centralized host definitions, flake apps, formatter, and module pipeline
├── justfile                    # Thin task runner recipes (switch, boot, deploy, format, format-md, check, eval, build-iso, provision-vm, provision-lxc, setup-pve-node, wallpaper, rekey, sync, timers, logs)
├── adopt.sh                    # Automated adoption and profile scaffolding
├── .gitlab/                    # GitLab CI helper scripts (policy-check.py blocking MR gate, ai-review.py MR review & triage, monthly-audit.py overnight repo audit, sync-homelab-docs.py homelab-docs Draft MR sync)
├── .gitlab-ci.yml              # Primary GitLab CI/CD pipeline (verify-flake, policy-check, ai-review, deploy-servers, update bots, stable tags, notify-docs)
├── .github/workflows/          # GitHub Actions installer ISO builder (build-iso.yml)
│
├── hosts/                      # Host-specific hardware, partition, and service definitions
│   ├── framework16/            # Framework Laptop 16 (Ryzen 7040, LUKS, Secure Boot)
│   ├── mini-pc-k8/             # GMKtec K8 Plus Mini PC (Ryzen 8845HS HTPC)
│   ├── ai/                     # Proxmox LXC AI inference container (Gufo ROCm + llama-swap + gufo-model-sync)
│   ├── hermes/                 # Proxmox KVM Hermes Agent VM (isolated Discord personal assistant backed by local qwen4)
│   ├── apps/                   # Proxmox KVM application VM (Podman + native Glance/glance-helper + Gatus)
│   ├── dns/                    # Proxmox LXC HA recursive DNS pair (common.nix, dns-1.nix, dns-2.nix)
│   ├── proxy/                  # Proxmox KVM edge proxy & DDNS VM (native Nginx via routes.nix, ACME DNS-01, cloudflare-ddns)
│   ├── runner/                 # Proxmox KVM GitLab Runner build VM (Podman + native gitlab-runner)
│   ├── ssh-jump/               # Proxmox KVM WAN SSH bastion (port 22 LAN / port 2222 WAN)
│   ├── unifi/                  # Proxmox KVM UniFi OS controller VM (Podman + unifi-os-server)
│   └── installer/              # Custom live ISO host and flake apps (install-nixos)
│
├── modules/                    # Reusable NixOS system modules
│   ├── core/                   # Universal settings across all hosts (boot, nix, sshd server, zram, oomd, user)
│   ├── profiles/               # Role & form-factor profiles (workstation/{desktop,laptop}, proxmox-vm, proxmox-lxc)
│   ├── hyprland/               # Hyprland compositor, UWSM session, Ly greeter
│   ├── sunshine/               # Sunshine desktop streaming and automated tablet virtual display
│   ├── shell-scripts/          # Custom CLI utilities packaged via writeShellApplication
│   └── ...                     # Gaming, power management, VPN, wireless, secrets
│
├── home/                       # Pure user-space Home Manager modules
│   ├── ai/                     # AI agent tooling (Antigravity CLI, Antigravity Hub)
│   ├── browsers/               # Web browsers (Zen Browser, Helium)
│   ├── cli/                    # CLI tools (atuin, bat, btop, direnv, eza, fastfetch, fzf, git, yazi, yt-dlp, zoxide)
│   ├── core/                   # Baseline user session and XDG defaults
│   ├── desktop/                # Noctalia desktop shell (bar, OSD, lockscreen, runner, git_sync)
│   ├── editors/                # NixVim (declarative Neovim) and Zed
│   ├── media/                  # Desktop media clients (Feishin, Jellyfin, mpv)
│   ├── shell/                  # Fish shell, interactive prompts, and aliases
│   ├── social/                 # Messaging clients (Vesktop)
│   ├── theme/                  # Stylix targets and GTK/Qt theming
│   └── misc/                   # Out-of-store dotfiles (dotfile.nix), desktop entries, KDE Sycoca cache hook
│
├── config/                     # Raw, fast-iterating dotfiles (Lua, Conf, TOML, INI, JSON, YAML, Python)
│   ├── hypr/                   # Hyprland Lua scripts and keybindings
│   ├── kitty/                  # Terminal configuration, focus watcher, and session templates
│   ├── starship/               # Cross-shell prompt themes
│   └── ...                     # Feishin, Foot, Glow, KDE/Dolphin, and qimgv configs
│
├── docs/                       # Documentation Markdown (synced to SYKwong/nix-docs & Cloudflare)
├── cursors/                    # Custom XCursor theme assets (Isekaijoucho, deduplicated via symlinks)
├── icons/                      # Custom launcher icons (Line.png, protontricks.svg)
├── wallpaper/                  # Bundled fallback wallpaper when private wallpapers input is absent
├── secrets/                    # Agenix encrypted secret vaults
│   ├── keys.nix                # Public SSH keys (single source of truth)
│   └── secrets.nix             # Encryption rules and recipient mappings
│
├── treefmt/                    # Multi-language formatter configuration (bash, c, just, lua, markdown, nix, toml)
└── overlays/                   # Nixpkgs package overrides and custom derivations
```

---

## Centralized `outputs.nix`

Rather than defining repetitive `nixosSystem` boilerplate inside `flake.nix`, all machines are declared in a centralized `hosts` attribute set within `outputs.nix`:

```nix
# outputs.nix
hosts = {
  framework16 = {
    role = "workstation";
    username = "fw16-kyle";

    extraModules = [
      inputs.nixos-hardware.nixosModules.framework-16-7040-amd
      inputs.lanzaboote.nixosModules.lanzaboote

      ./modules/hardware/framework.nix
      ./modules/profiles/workstation/laptop
      ./modules/lanzaboote
    ];
  };

  mini-pc-k8 = {
    role = "workstation";
    username = "k8-kyle";

    extraModules = [
      inputs.nixos-hardware.nixosModules.common-cpu-amd
      inputs.nixos-hardware.nixosModules.common-cpu-amd-pstate
      inputs.nixos-hardware.nixosModules.common-gpu-amd
      inputs.nixos-hardware.nixosModules.common-pc-ssd

      ./modules/profiles/workstation/desktop
      ./modules/power-management/ppd.nix
    ];
  };

  apps = {
    role = "server";
    username = "apps";
    domain = "home.arpa";
    extraModules = [ ];
  };

  proxy = {
    role = "server";
    username = "proxy";
    domain = "home.arpa";
    extraModules = [ ];
  };

  runner = {
    role = "server";
    username = "runner";
    domain = "home.arpa";
    extraModules = [ ];
  };

  "ssh-jump" = {
    role = "server";
    username = "ssh-jump";
    domain = "home.arpa";
    extraModules = [ ];
  };

  unifi = {
    role = "server";
    username = "unifi";
    domain = "home.arpa";
    extraModules = [ ];
  };
};
```

### Automatic Module Injection & Flake Exports

For every host defined in `hosts`, `outputs.nix` assembles `coreModules ++ roleModules.${role} ++ [ ./hosts/${name} ] ++ (info.extraModules or [ ])`:

1. **Universal Core Modules (`coreModules`)**: Disko, Agenix, `./modules/core`, and `./overlays` — applied to every host (`workstation` and `server`).
2. **Workstation Ecosystem Modules (`role = "workstation"`)**: Home Manager, Stylix, `./modules/profiles/workstation`, Gaming, Hyprland, Input Method, Secrets, Shell Scripts, Sunshine, Systemd Services, VPN, and Wireless.
3. **Server VM & LXC Modules (`role = "server"`)**: `./modules/profiles/proxmox-vm` (default: shared VirtIO hardware config, `systemd-networkd` DHCP or optional static IPv4 via `custom.proxmoxVm.network`, `qemu-guest-agent`, `i6300esb` hardware watchdog with `RuntimeWatchdogSec = 30s` + `panic=10`, serial console, `fstrim`, weekly GC, passwordless wheel `sudo`, `keys.ci.runnerDeployKey` SSH authorization, nightly HA-staggered (`04:00`/`04:20`/`04:40` + `10m`) `nixos-pending-reboot.timer`, and UEFI `ext4` Disko layout) or `./modules/profiles/proxmox-lxc` (when `profile = "proxmox-lxc"`: upstream `proxmox-lxc.nix` tarball builder, optional static IPv4 via `custom.proxmoxLxc.network`, weekly GC, passwordless wheel `sudo`, and `keys.ci.runnerDeployKey` SSH authorization).
4. **Home Manager (`modules/home-manager/default.nix`)**: On workstations, binds Home Manager to the host's `username`, imports `./home` (unified user applications and dotfiles), and auto-imports `./hosts/<hostname>/home/` if present.
5. **Host Specifics**: Imports `./hosts/<hostname>` alongside any host-specific `extraModules`.

In addition to physical `nixosConfigurations`, `outputs.nix` exports `nixosConfigurations.installer` (custom live ISO), `packages`/`apps` from `hosts/installer/outputs.nix` (`install-nixos`), `formatter.x86_64-linux` (`treefmt-nix`), and `lib.hostInfo` (consumed by shell scripts such as `rebuild`).
