# nix-config

[![Documentation](https://img.shields.io/badge/docs-nix.kyle--kwong.com-blue?style=flat-square)](https://nix.kyle-kwong.com)
[![License: MIT-0](https://img.shields.io/badge/license-MIT--0-green?style=flat-square)](https://spdx.org/licenses/MIT-0.html)

Declarative multi-host **NixOS** and **Home Manager** configuration fleet managing workstations, laptops, and gaming consoles.

📚 **Documentation & Wiki:** [**nix.kyle-kwong.com**](https://nix.kyle-kwong.com)

---

## Active Fleet

| Host              | Form Factor        | Hardware                                            | Highlights                                                      | Config                                                                           |
| :---------------- | :----------------- | :-------------------------------------------------- | :-------------------------------------------------------------- | :------------------------------------------------------------------------------- |
| **`framework16`** | Workstation Laptop | Framework Laptop 16 (Ryzen 7840HS, 96GB RAM)        | LUKS + TPM2, Lanzaboote Secure Boot, 100GB swap hibernation     | [`hosts/framework16`](./hosts/framework16/)                                      |
| **`mini-pc-k8`**  | Living Room HTPC   | GMKtec NucBox K8 Plus (Ryzen 8845HS, 64GB RAM)      | Btrfs, custom ALSA profile, flake update verifier               | [`hosts/mini-pc-k8`](./hosts/mini-pc-k8/)                                        |
| **`ai`**          | Proxmox Server LXC | Unprivileged ROCm LXC (CT `50040`, `home.arpa`)     | Gufo (`gfx1150`) + `llama-swap` (`qwen4-35b-a3b-q4`, `:8080`)   | [`hosts/server/ai`](./hosts/server/ai/)                                          |
| **`hermes`**      | Proxmox Server VM  | Headless KVM guest (VM `50041`, `home.arpa`)        | Isolated Hermes Agent Discord assistant → local `qwen4`         | [`hosts/server/hermes`](./hosts/server/hermes/)                                  |
| **`ha-apps-1`**   | Proxmox Server VM  | Headless KVM guest (VM `50021`, `pve-n150`)         | HA primary Glance (`:8088`), `glance-helper` & Gatus (`:8080`)  | [`hosts/server/ha-apps/ha-apps-1.nix`](./hosts/server/ha-apps/ha-apps-1.nix)     |
| **`ha-apps-2`**   | Proxmox Server VM  | Headless KVM guest (VM `50022`, `pve-aix1pro`)      | HA backup peer of `ha-apps-1` (Nginx upstream failover)         | [`hosts/server/ha-apps/ha-apps-2.nix`](./hosts/server/ha-apps/ha-apps-2.nix)     |
| **`dns-1`**       | Proxmox Server LXC | Unprivileged LXC (CT `1010`, `Main`, `pve-n150`)    | Blocky (`:53`, HaGeZi Pro) → recursive Unbound (`:5335`)        | [`hosts/server/dns/dns-1.nix`](./hosts/server/dns/dns-1.nix)                     |
| **`dns-2`**       | Proxmox Server LXC | Unprivileged LXC (CT `1011`, `Main`, `pve-aix1pro`) | HA peer of `dns-1` (Blocky → recursive Unbound)                 | [`hosts/server/dns/dns-2.nix`](./hosts/server/dns/dns-2.nix)                     |
| **`proxy-1`**     | Proxmox Server VM  | Headless KVM guest (VM `50003`, `pve-n150`)         | HA primary Nginx + `keepalived` VIP (`192.168.50.2`) + ACME     | [`hosts/server/proxy/proxy-1.nix`](./hosts/server/proxy/proxy-1.nix)             |
| **`proxy-2`**     | Proxmox Server VM  | Headless KVM guest (VM `50004`, `pve-aix1pro`)      | HA peer of `proxy-1` (Nginx + `keepalived` VIP + ACME)          | [`hosts/server/proxy/proxy-2.nix`](./hosts/server/proxy/proxy-2.nix)             |
| **`runner`**      | Proxmox Server VM  | Headless KVM guest (VM `50030`, `home.arpa`)        | Podman + Docker socket, native `gitlab-runner`                  | [`hosts/runner`](./hosts/runner/)                                                |
| **`ssh-jump-1`**  | Proxmox Server VM  | Headless KVM guest (VM `50051`, `pve-n150`)         | HA primary WAN SSH bastion + `keepalived` VIP (`192.168.50.50`) | [`hosts/server/ssh-jump/ssh-jump-1.nix`](./hosts/server/ssh-jump/ssh-jump-1.nix) |
| **`ssh-jump-2`**  | Proxmox Server VM  | Headless KVM guest (VM `50052`, `pve-aix1pro`)      | HA peer of `ssh-jump-1` (`keepalived` VIP + shared host key)    | [`hosts/server/ssh-jump/ssh-jump-2.nix`](./hosts/server/ssh-jump/ssh-jump-2.nix) |
| **`unifi`**       | Proxmox Server VM  | Headless KVM guest (VM `1002`, `home.arpa`)         | Podman + `unifi-os-server` controller (`:11443`)                | [`hosts/unifi`](./hosts/unifi/)                                                  |

---

## Quick Start

### 1. Adopting for Your Own Hardware

Before installing, **fork this repository** to your own GitLab or GitHub account, then sanitize personal credentials and scaffold your target machine profile using the automated adoption script:

```bash
# 1. Clone YOUR fork:
git clone https://github.com/<your-username>/nix-config.git  # or https://gitlab.com/<your-username>/nix-config.git
cd nix-config

# 2. Sanitize personal credentials and scaffold your machine:
./adopt.sh <your-hostname> <your-username> [--laptop | --desktop] [--luks]

# 3. Verify or edit your persistent drive ID in hosts/<your-hostname>/disko.nix:
#    device = "/dev/disk/by-id/..." (discover via: ls -l /dev/disk/by-id/)

# 4. Commit and push to your fork:
git add .
git commit -m "feat: adopt configuration for <your-hostname>"
git push origin main
```

> 📖 **Full Guide:** [**Adoption & Forking Guide**](https://nix.kyle-kwong.com/nix-config/adoption/)

---

### 2. Bootstrapping a New Machine

Boot into a **NixOS Live USB** environment with active networking:

```bash
# 1. Clone your fork in the live environment:
git clone https://github.com/<your-username>/nix-config.git  # or https://gitlab.com/<your-username>/nix-config.git
cd nix-config

# 2. Run the automated installer (pre-installed on custom ISO, or via nix run):
sudo install-nixos "<your-hostname>" "<user_password>" ["<luks_password>"]
# Or on generic live media:
sudo nix --extra-experimental-features 'nix-command flakes' run .#install-nixos -- "<your-hostname>" "<user_password>" ["<luks_password>"]
```

After installation and rebooting into your new system, complete automated onboarding:

```bash
post-install
```

> 📖 **Full Guides:** [**System Installation Guide**](https://nix.kyle-kwong.com/nix-config/installation/) • [**Post-Installation Setup**](https://nix.kyle-kwong.com/nix-config/post-installation/)

---

## Daily Driver Cheatsheet

```bash
# List all repository tasks (switch, boot, deploy, format, check, eval, build-iso, wallpaper, rekey, verify, sync, timers, logs)
just

# Rebuild and activate live system generation (or `just switch`)
nrs

# Build locally and deploy NixOS server VMs (defaults to all VMs; pass host names to filter)
just deploy                           # All NixOS server VMs
just deploy ssh-jump-1 ssh-jump-2     # Specific hosts

# Connect to mini-pc-k8 over WAN via the HA ssh-jump bastion (from framework16)
ssh k8-wan                            # ProxyJump via jump-home (VIP 192.168.50.50:2222 -> mini-pc-k8:22)
ssh ssh-jump-1                        # Direct LAN admin shell on primary bastion (:22)

# Format and lint code (Nix, Bash, C/C++, Just, Lua, Markdown, TOML via treefmt)
just format

# Formatting and flake evaluation check
just check

# Sync configured Git repositories (`git-auto-sync`)
just sync --list                      # List enabled repositories and modes
just sync                             # Sync all enabled repositories
just sync dev-notes                   # Sync a single repository
just sync -p dev-notes                # Fast-forward pull only (-p / --pull-only)

# Inspect background systemd timers and logs
just timers                           # List git-auto-sync timers
just logs                             # Recent logs for git-auto-sync-* (50 lines)

# Stage, commit with Conventional Commits, and push
git lazy "<commit message>"
```

---

## Documentation Index

The complete documentation is maintained in-tree under [`docs/`](./docs/) and deployed to [**nix.kyle-kwong.com**](https://nix.kyle-kwong.com):

| Category                 | Key Pages                                                                                                                                                                                                                                                                                                                                                                                                                                                               |
| :----------------------- | :---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **Getting Started**      | [System Installation](https://nix.kyle-kwong.com/nix-config/installation/) • [Adoption & Forking](https://nix.kyle-kwong.com/nix-config/adoption/) • [Post-Installation Setup](https://nix.kyle-kwong.com/nix-config/post-installation/) • [BIOS & Firmware Updates](https://nix.kyle-kwong.com/nix-config/bios-update/)                                                                                                                                                |
| **Architecture & Fleet** | [Flake Architecture](https://nix.kyle-kwong.com/nix-config/architecture/) • [Split CI Architecture](https://nix.kyle-kwong.com/nix-config/split-ci/) • [Host Configurations](https://nix.kyle-kwong.com/nix-config/hosts/) • [Home Manager](https://nix.kyle-kwong.com/nix-config/home-manager/) • [Out-of-Store Dotfiles](https://nix.kyle-kwong.com/nix-config/dotfiles/)                                                                                             |
| **Modules & Features**   | [System Modules](https://nix.kyle-kwong.com/nix-config/modules/) • [Gaming & Gamescope](https://nix.kyle-kwong.com/nix-config/gaming/) • [Sunshine Streaming & Tablet Display](https://nix.kyle-kwong.com/nix-config/sunshine/) • [Declarative Flatpak (Archived)](https://nix.kyle-kwong.com/nix-config/flatpak/) • [Custom Shell Scripts](https://nix.kyle-kwong.com/nix-config/shell-scripts/) • [Nixpkgs Overlays](https://nix.kyle-kwong.com/nix-config/overlays/) |
| **Guides & Operations**  | [Secrets Management (Agenix)](https://nix.kyle-kwong.com/nix-config/secrets/) • [SSH Bastion & ProxyJump](https://nix.kyle-kwong.com/nix-config/ssh-bastion/) • [Managing Desktop Entries](https://nix.kyle-kwong.com/nix-config/desktop-entries/) • [Code Quality & Evaluation](https://nix.kyle-kwong.com/nix-config/code-quality/)                                                                                                                                   |

---

## License & Attributions

- Configuration files and scripts are licensed under [MIT-0](https://spdx.org/licenses/MIT-0.html) (no attribution required, but appreciated).
- Repository icon: NixOS logo, licensed under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) by the NixOS project.
- `icons/Line.png`: LINE messaging brand icon (used for the local Helium web app launcher).
- `icons/protontricks.svg`: Wine icon from KDE Breeze Icons, licensed under [LGPL-3.0-or-later](https://invent.kde.org/frameworks/breeze-icons/-/blob/master/COPYING-ICONS).
- `cursors/isekaijoucho/`: "Isekaijoucho" custom XCursor theme ([Ko-fi](https://ko-fi.com/s/46c5a34fd5)) by 乱涂乱画ben ([Bilibili](https://space.bilibili.com/4341403) • [X](https://x.com/ben404yg) • [VGen](https://vgen.co/ben404yg)); free from the creator, reselling or re-sharing under a different name is prohibited (see [`cursors/README.md`](./cursors/README.md)).
- `wallpaper/Exodus-by-dpcdpc11.png`: Artwork "Exodus" by dpcdpc11.
