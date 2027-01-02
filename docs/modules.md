---
title: NixOS System Modules
description: Modular NixOS system-level configurations, daemon management, hardware quirks, and security policies.
---

The `modules/` directory contains modular, reusable **NixOS system-level** configurations. Unlike `home/`, configurations here operate in the root NixOS system scope (`config`, `pkgs`, `lib`) and manage hardware devices, systemd system (and occasional `systemd.user`) services, PAM, udev rules, network interfaces, and security policies.

---

## Module Taxonomy

| Category                | Path                        | Description                                                                                                                                                                                                                                                                                                                                                                                   |
| :---------------------- | :-------------------------- | :-------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **`core/`**             | `modules/core/`             | Truly universal NixOS settings applied across all hosts (`workstation` and `server` roles): `systemd-boot` UEFI, Nix flakes/optimise & timezone, hostname/IPv4 firewall & `systemd-resolved` `Cache=no-negative`, `systemd-oomd`, zram swap, primary user, hardened `sshd` server, and passwordless rebuild sudo.                                                                                |
| **`profiles/`**         | `modules/profiles/`         | Role and form-factor profiles (`workstation/` with nested `desktop/` & `laptop/`, and `proxmox-vm/`) bundling workstation baseline/sleep/wireless/NFSv4 NAS mounts (`/mnt/nas`, `/mnt/media`, `/mnt/images`) or Proxmox VM guest/network/disko settings.                                                                                                                                      |
| **`hyprland/`**         | `modules/hyprland/`         | Hyprland Wayland compositor, UWSM session integration, `hyprsunset`, custom `scrolloverview` plugin, PAM fingerprint disable, and Ly greeter with filtered Wayland sessions.                                                                                                                                                                                                                  |
| **`hardware/`**         | `modules/hardware/`         | Vendor-specific hardware integrations and firmware utilities (imported directly by file path, e.g. `framework.nix`).                                                                                                                                                                                                                                                                          |
| **`wireless/`**         | `modules/wireless/`         | `iwd` Wi-Fi backend (or full `wpa_supplicant`/`iwd`/`wireless-regdb` and NetworkManager Wi-Fi disable when `wifi.enable = false`) and Bluetooth/PipeWire audio priority & auto-switch, controlled via `custom.wireless.{wifi.enable, bluetooth.enable, bluetooth.powerOnBoot}` (firewall lives in `core/networking.nix`; NetworkManager/Avahi live in `profiles/workstation/networking.nix`). |
| **`vpn/`**              | `modules/vpn/`              | VPN integrations: NordVPN (`services.nordvpn`, `nordvpn` group, loose reverse-path filtering, trusted interfaces) and on-demand WireGuard (`custom.vpn.wireguard.{enable, configFile}`, `wg-home` via `home-vpn-on`/`off`/`status`).                                                                                                                                                          |
| **`gaming/`**           | `modules/gaming/`           | Steam, Gamescope, and graphics/system performance optimizations (see [Gaming & Gamescope](/nix-config/gaming/)).                                                                                                                                                                                                                                                                              |
| **`sunshine/`**         | `modules/sunshine/`         | Low-latency Sunshine desktop and game streaming server with zero-touch tablet display automation (see [Sunshine Streaming](/nix-config/sunshine/)).                                                                                                                                                                                                                                           |
| **`secrets/`**          | `modules/secrets/`          | Fleet-wide secret decryption and credential provisioning via agenix (see [Secret Management](/nix-config/secrets/)).                                                                                                                                                                                                                                                                          |
| **`input-method/`**     | `modules/input-method/`     | Input method engines (Fcitx5), internationalization, and character input mappings.                                                                                                                                                                                                                                                                                                            |
| **`shell-scripts/`**    | `modules/shell-scripts/`    | Custom CLI utilities packaged via `writeShellApplication` (see [Custom Shell Scripts](/nix-config/shell-scripts/)).                                                                                                                                                                                                                                                                           |
| **`systemd-services/`** | `modules/systemd-services/` | Standalone background services and scheduled timers not tied to specific domain modules (scheduled repo auto-commit/sync via `git-auto-sync`).                                                                                                                                                                                                                                                |
| **`home-manager/`**     | `modules/home-manager/`     | System-level Home Manager integration module binding user configurations and automatic per-host home extensions.                                                                                                                                                                                                                                                                              |
| **`lanzaboote/`**       | `modules/lanzaboote/`       | UEFI Secure Boot integration and cryptographic bootloader signing.                                                                                                                                                                                                                                                                                                                            |
| **`power-management/`** | `modules/power-management/` | Power management daemons and profile switching (imported directly by file path, e.g. `ppd.nix`).                                                                                                                                                                                                                                                                                              |
| **`config/`**           | `modules/config/`           | Pure Nix helper functions (not standalone NixOS modules) invoked directly by other modules (e.g. `networkshare-config.nix` for TrueNAS NFSv4.2 `nconnect=4` mounts `/mnt/nas`, `/mnt/media`, `/mnt/images`).                                                                                                                                                                                  |

> [!IMPORTANT]
> **`modules/config/` Usage**: Files under `modules/config/` are pure Nix helper functions (e.g. `import ../../config/networkshare-config.nix { inherit lib; }`), **not** NixOS modules. Do **not** add them to a host's `extraModules` or `imports` list.

---

## Wiring Modules into Hosts (`outputs.nix`)

- **Universal (`coreModules`)**: `disko`, `agenix`, `./modules/core`, and `./overlays` are imported across every host regardless of role.
- **Role-Based (`roleModules`)**: Selected by `info.role` (defaults to `"workstation"`):
  - `workstation` (`workstationModules`): `home-manager`, `stylix`, `profiles/workstation/`, `gaming/`, `hyprland/`, `input-method/`, `secrets/`, `shell-scripts/`, `sunshine/`, `systemd-services/`, `vpn/`, and `wireless/`.
  - `server`: `./modules/profiles/proxmox-vm` (shared Proxmox VM guest agent, `systemd-networkd` DHCP or optional static IPv4 via `custom.proxmoxVm.network`, serial console, `fstrim`, weekly GC, passwordless wheel `sudo`, and UEFI `ext4` Disko layout).
- **Per-Host (`extraModules`)**: Directory modules (`profiles/workstation/laptop`, `profiles/workstation/desktop`, `lanzaboote/`) and single-file modules without a `default.nix` (`hardware/framework.nix`, `power-management/ppd.nix`) are added selectively per host in `outputs.nix`.

---

## Guidelines for Authoring System Modules

1. **System vs. Home Manager Scope:**
   - Place a tool in `modules/` if it requires root privileges, kernel modules, systemd system services, PAM, or udev rules.
   - Place a tool in `home/` if it is a user application, shell alias, terminal emulator, or editor.

2. **Reusability & Host Independence:**
   - Modules in `modules/` must remain host-agnostic. Avoid hardcoding device bus IDs or hostnames.
   - Host-specific overrides or hardware bindings belong in `hosts/<hostname>/`.

3. **Packaging Scripts Standard:**
   - Custom CLI utilities are standardly packaged with `pkgs.writeShellApplication` and declared `runtimeInputs` (see [Custom Shell Scripts](/nix-config/shell-scripts/) for conventions).

---

## Git Auto-Sync (`modules/systemd-services/git-auto-sync.nix`)

`custom.systemd-services.git-auto-sync` provides declarative per-repository `systemd.user` oneshot services and timers (`git-auto-sync-<name>.service` / `.timer`) alongside the `git-auto-sync` CLI helper (wrapped in `just sync`, with `just timers` and `just logs` for unit inspection).

- **Default Repositories**: `private-wallpaper` (`~/Projects/private-wallpaper`, commit scope `wallpaper`) and `dev-notes` (`~/Projects/dev-notes`, commit scope `notes`) run full sync, while `flake-templates` (`~/Projects/flake-templates`), `homelab-docs` (`~/Projects/homelab-docs`), and `nix-docs` (`~/Projects/nix-docs`) run with `pullOnly = true` on all hosts.
- **Sync Scope & Schedule**: Runs daily (`Persistent = true`, `RandomizedDelaySec = "15m"`, idle CPU/IO `Nice = 19`). Each run runs `git pull --rebase --autostash`, commits dirty changes as `sync(<commitScope>): <commitMessage> YYYY-MM-DD HH:MM` (`commitMessage` defaults to `"automated sync"`), and pushes any unpushed commits. Setting `pullOnly = true` on a repository (or passing `-p` / `--pull-only` to `git-auto-sync`) restricts synchronization to fast-forward pulls (`git pull --no-rebase --ff-only --no-autostash`) without staging, committing, or pushing. It only synchronizes the configured repository itself—updating `nix-config`'s `flake.lock` remains manual via `update-wallpaper` (`nwall`).
- **Graceful Skipping & Failure Handling**:
  - **Graceful skip (exit `0`, no failed systemd units)**: Skips missing or uninitialized local directories (`.git` absent), offline/unreachable remotes or unloaded SSH keys (`BatchMode=yes`, `ConnectTimeout=5`, `SSH_AUTH_SOCK=%t/gcr/ssh`), detached `HEAD`, in-progress Git operations (`rebase`, `merge`, `cherry-pick`, `revert`, `bisect`), lock contention (`flock` / `index.lock`), and missing remote branches in `pullOnly` mode. Newly installed hosts and forked/adopted systems without these repositories cloned never accumulate failed user units.
  - **Safe failure (exit `1`, non-destructive)**: Aborts conflicting rebases (`git rebase --abort`) in full-sync mode, aborts untouched on diverged history or conflicting local changes in `pullOnly` mode (`--no-rebase --ff-only --no-autostash`), and preserves local commits on failed pushes for automatic retry on the next run.
- **Extending or Overriding Repositories**: Add, customize, or disable entries via `custom.systemd-services.git-auto-sync.repositories`:

```nix
custom.systemd-services.git-auto-sync.repositories = {
  # Add an extra repository on a custom schedule
  assets = {
    path = "~/Projects/assets";
    commitScope = "assets";
    commitMessage = "update assets";
    onCalendar = "hourly";
  };

  # Track an upstream repo with fast-forward pulls only
  upstream-mirror = {
    path = "~/Projects/upstream-mirror";
    pullOnly = true;
  };

  # Disable a default repository on a specific host
  private-wallpaper.enable = false;
};
```
