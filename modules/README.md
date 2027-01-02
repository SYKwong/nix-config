# NixOS System Modules (`modules/`)

This directory contains modular, reusable **NixOS system-level** configurations. Unlike [`home/`](../home), configurations here operate in the root NixOS system scope (`config`, `pkgs`, `lib`) and manage hardware, systemd system (and occasional `systemd.user`) services, udev rules, security, and global packages.

---

## Directory Taxonomy

| Category                | Description                                                                                                                                                                                                                                                                                                                          |
| :---------------------- | :----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **`core/`**             | Truly universal NixOS settings applied across every host (`role = "workstation"` and `role = "server"`): `systemd-boot` UEFI, Nix flakes/optimise & timezone, hostname/IPv4 firewall & `systemd-resolved` `Cache=no-negative`, `systemd-oomd`, zram swap, primary user, hardened `sshd` server, and passwordless rebuild sudo.          |
| **`profiles/`**         | Role and form-factor profiles (`workstation` with nested `desktop`/`laptop`, and `proxmox-vm`) bundling workstation baseline/sleep/wireless/NAS mounts or headless Proxmox VM defaults (see [`modules/profiles/README.md`](./profiles/README.md)).                                                                                   |
| **`hyprland/`**         | Hyprland Wayland compositor, UWSM session integration, `hyprsunset`, custom `scrolloverview` plugin, PAM fingerprint disable, and Ly greeter with filtered Wayland sessions.                                                                                                                                                         |
| **`hardware/`**         | Vendor-specific hardware integrations and firmware utilities imported directly by file path (e.g. `framework.nix`).                                                                                                                                                                                                                  |
| **`wireless/`**         | `iwd` Wi-Fi backend (or full `wpa_supplicant`/`iwd`/`wireless-regdb` and NetworkManager Wi-Fi disable when `wifi.enable = false`) and Bluetooth/PipeWire audio priority & auto-switch via `custom.wireless.*` toggles (firewall lives in `core/networking.nix`; NetworkManager/Avahi live in `profiles/workstation/networking.nix`). |
| **`vpn/`**              | NordVPN service/firewall setup (`nordvpn.nix`) and on-demand WireGuard tunnel (`wireguard.nix` via `custom.vpn.wireguard.*` and `home-vpn-on`/`off`/`status`).                                                                                                                                                                       |
| **`gaming/`**           | Gaming platforms, compatibility runtimes, and graphics/system performance optimizations (see [`modules/gaming/README.md`](./gaming/README.md)).                                                                                                                                                                                      |
| **`sunshine/`**         | Low-latency Sunshine desktop and game streaming host for Moonlight clients (see [`modules/sunshine/README.md`](./sunshine/README.md)).                                                                                                                                                                                               |
| **`secrets/`**          | Fleet-wide secret decryption and credential provisioning via agenix (see [`secrets/README.md`](../secrets/README.md)).                                                                                                                                                                                                               |
| **`input-method/`**     | Input method engines (IME), internationalization, and character input mappings.                                                                                                                                                                                                                                                      |
| **`shell-scripts/`**    | Custom CLI utilities packaged via `writeShellApplication` (see [`modules/shell-scripts/README.md`](./shell-scripts/README.md)).                                                                                                                                                                                                      |
| **`systemd-services/`** | Standalone background services and scheduled timers not tied to specific domain modules (see [`modules/systemd-services/README.md`](./systemd-services/README.md)).                                                                                                                                                                  |
| **`home-manager/`**     | System-level Home Manager integration module binding user configurations and automatic per-host home extensions.                                                                                                                                                                                                                     |
| **`lanzaboote/`**       | UEFI Secure Boot integration and cryptographic bootloader signing.                                                                                                                                                                                                                                                                   |
| **`power-management/`** | Power management daemons and system power profile switching imported directly by file path (e.g. `ppd.nix`).                                                                                                                                                                                                                         |
| **`config/`**           | Pure Nix helper functions (not standalone NixOS modules) invoked directly by other modules (see [`modules/config/README.md`](./config/README.md)).                                                                                                                                                                                   |

---

## Guidelines for Authoring System Modules

1. **System vs. Home Manager Scope**:
   - If a tool requires root privileges, kernel modules, systemd system services, PAM, or udev rules, place it here in `modules/`.
   - If a tool is a user application, shell alias, terminal emulator, or editor, place it in [`home/`](../home).
2. **Reusability**:
   - Modules in this directory should be host-agnostic. Host-specific overrides or hardware bindings belong in [`hosts/<hostname>/`](../hosts).
3. **Packaging Scripts**:
   - Custom CLI utilities are standardly packaged with `pkgs.writeShellApplication` and declared `runtimeInputs` (see [`modules/shell-scripts/README.md`](./shell-scripts/README.md) for conventions and exceptions).

---

## Wiring Modules into Hosts

System modules are integrated into machine closures via [`outputs.nix`](../outputs.nix):

- **Universal Modules (`coreModules`)**: Imported across every host regardless of role (`disko`, `agenix`, `./modules/core`, `./overlays`).
- **Role-Based Modules (`roleModules`)**: Selected by `info.role` (defaults to `"workstation"`):
  - `workstation` (`workstationModules`): `home-manager`, `stylix`, `profiles/workstation/`, `hyprland/`, `gaming/`, `sunshine/`, `shell-scripts/`, etc.
  - `server`: `./modules/profiles/proxmox-vm` (Proxmox VM guest agent, `systemd-networkd` DHCP, serial console, `fstrim`, shared Disko layout).
- **Host-Specific Modules**: Appended to a host's `extraModules` list in `outputs.nix` (directory modules with `default.nix`, or single-file modules like `./modules/hardware/framework.nix` and `./modules/power-management/ppd.nix`):
  ```nix
  <hostname> = {
    role = "workstation";
    username = "<user>";
    extraModules = [
      # Choose the form-factor profile matching the host (mutually exclusive):
      ./modules/profiles/workstation/laptop     # Clamshell power management & dynamic NFSv4
      # ./modules/profiles/workstation/desktop  # Workstation networking & static NFSv4
    ];
  };
  ```

---

## Documentation

For system architecture diagrams, module organization, and cross-host configuration, refer to the online guide:

📖 **[NixOS System Modules Documentation](https://nix.kyle-kwong.com/nix-config/modules/)**
