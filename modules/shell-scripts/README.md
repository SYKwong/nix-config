# Custom Shell Scripts (`modules/shell-scripts/`)

This directory contains custom CLI tools and helper scripts packaged as native Nix derivations and added to `environment.systemPackages`.

---

## Existing Scripts

| Script                                      | Entry File                                               | Derivation Builder                  | Description                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                       |
| :------------------------------------------ | :------------------------------------------------------- | :---------------------------------- | :------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| **`rebuild`** (alias: **`nrs`**)            | [`rebuild.nix`](./rebuild.nix)                           | `writeShellApplication`             | NixOS rebuild engine: formats code, syncs Atuin history (`atuin-to-fish`), evaluates all physical fleet hosts, stages via `nh os boot`, activates live via `switch-to-configuration`, refreshes Noctalia `git_sync`, and checks for pending kernel reboots (10s auto-skip prompt). Run via alias `nrs`.                                                                                                                                                                                                                                                                                           |
| **`post-install`**                          | [`post-install.nix`](./post-install.nix)                 | `writeShellApplication`             | Post-installation onboarding engine: runs hands-off by default (HTTPS→SSH remote, Dolphin state seeding, TPM2 auto-unlock, passphrase-protected ECDSA P-384 + legacy Ed25519 SSH keys via `--passphrase`/`--passphrase-file`/`SSH_PASSPHRASE` or TTY prompt, agenix rekey attempt) with opt-in `--auth` / `--auth-only` service authentication (Atuin, GitHub, GitLab, NordVPN).                                                                                                                                                                                                                  |
| **`hypr-virtual-monitor`**                  | [`hypr-virtual-monitor.nix`](./hypr-virtual-monitor.nix) | `writeShellApplication`             | Dynamic headless virtual monitor controller and idle socket watchdog for Hyprland and Sunshine streaming (`start`, `stop`, `toggle`, `watchdog`).                                                                                                                                                                                                                                                                                                                                                                                                                                                 |
| **`display-brightness`**                    | [`display-brightness.nix`](./display-brightness.nix)     | `writeShellApplication`             | Display brightness manager (`display-brightness up [step]` / `down`, default step `10`) targeting focused internal backlight with automatic fallback to `hyprsunset` software gamma (`10–100`) and Noctalia OSD updates.                                                                                                                                                                                                                                                                                                                                                                          |
| **`update-homelab`**                        | [`update-homelab.nix`](./update-homelab.nix)             | `writeShellApplication`             | Hybrid NixOS server VM + Debian/Ubuntu (`apt`) updater/checkup tool over SSH: checks and upgrades remaining `apt` hosts (`externalHosts`, skipping up-to-date and phased/held-back hosts cleanly without `sudo`), compares and deploys `role = "server"` NixOS VMs from `outputs.nix` via `nixos-rebuild switch --target-host --sudo`, supports read-only `-c`/`--check`, `-i`/`--interactive`, standalone reboot-only `-r`/`--reboot` and `-ra`/`--reboot-all` (reboots VMs before `proxmox`), and tracks pending reboots (`reboot-required` or NixOS kernel mismatches) without auto-rebooting. |
| **`update-system`**                         | [`update-system.nix`](./update-system.nix)               | `writeShellApplication`             | Fast-forwards local `main` from `origin` (stashing/restoring dirty state and returning to the starting branch or detached `HEAD` on exit); short-circuits if already up to date, otherwise runs `sudo /run/current-system/sw/bin/rebuild` (skipping non-root pre-checks) and auto-closes on success, refreshing Noctalia `git_sync` after restoring the starting checkout — launched via `tui-wrap update-system` from Noctalia's `git_sync` panel.                                                                                                                                               |
| **`update-wallpaper`** (alias: **`nwall`**) | [`update-wallpaper.nix`](./update-wallpaper.nix)         | `writeShellApplication`             | Automated wallpaper synchronization pipeline: auto-resolves wallpaper source repo (prioritizing `~/Projects/private-wallpaper`), rebase-pulls and pushes local changes, updates `wallpapers` flake input, rebuilds system live (`nrs`), submits an auto-merging MR, waits for auto-merge, fast-forwards local `main`, and cleans up the temporary branch.                                                                                                                                                                                                                                         |
| **`safe-python`**                           | [`safe-python.nix`](./safe-python.nix)                   | `writeShellApplication`             | Kernel-sandboxed Python test runner using Bubblewrap (`bwrap`). Runs Python with an immutable read-only root (`--ro-bind / /`), memory tmpfs (`/tmp`), unshared network/PID namespaces, scrubbed environment (`--clearenv`), and masked user credentials.                                                                                                                                                                                                                                                                                                                                         |
| **`safe-npm`**                              | [`safe-npm.nix`](./safe-npm.nix)                         | `writeShellApplication`             | Supply-chain protected NPM runner using Bubblewrap. Confines writes to `$PWD`, `/tmp` (tmpfs), and the persistent NPM cache (`~/.cache/npm` → `~/.npm`), retains network access for registries, scrubs environment secrets (`--clearenv`), and masks credentials (`~/.ssh`, `~/.gnupg`, etc.).                                                                                                                                                                                                                                                                                                    |
| **`safe-npx`**                              | [`safe-npx.nix`](./safe-npx.nix)                         | `writeShellApplication`             | Supply-chain protected NPX tool executor using Bubblewrap. Confines writes to `$PWD`, `/tmp` (tmpfs), and the persistent NPM cache (`~/.cache/npm` → `~/.npm`), retains network access for registries, scrubs environment secrets, and masks user credentials.                                                                                                                                                                                                                                                                                                                                    |
| **`rofi-keybinds`**                         | [`rofi-keybinds.nix`](./rofi-keybinds.nix)               | `writeShellApplication`             | Dynamic cheat sheet parsed from `hyprctl binds` and displayed in an interactive Rofi dmenu (`SUPER + SHIFT + /` or `SUPER + F1`).                                                                                                                                                                                                                                                                                                                                                                                                                                                                 |
| **`kb-light-manager`**                      | [`kb-light-manager.nix`](./kb-light-manager.nix)         | `writeShellApplication`             | QMK keyboard backlight `off`/`on` state saver and restorer (`kb-light-manager off <vid> <pid>` / `on`) using `qmk_hid`.                                                                                                                                                                                                                                                                                                                                                                                                                                                                           |
| **`tui-wrap`**                              | [`tui-wrap.nix`](./tui-wrap.nix)                         | `writeShellScriptBin` _(Exception)_ | Spawns arbitrary CLI/TUI tools inside floating `footclient` surfaces (`--app-id="tui-float.<app>"`), centering the cursor and focusing an existing instance instead of spawning duplicates. Dynamically resolves commands from runtime `PATH`.                                                                                                                                                                                                                                                                                                                                                    |

---

## Authoring Standard: `writeShellApplication`

Custom scripts in this directory should standardly use `pkgs.writeShellApplication` rather than raw string scripts:

```nix
{ pkgs, ... }:

pkgs.writeShellApplication {
  name = "my-script";

  # Strictly declare all CLI binaries required by the script in PATH:
  runtimeInputs = with pkgs; [
    coreutils
    curl
    jq
  ];

  text = ''
    # writeShellApplication automatically prepends `set -euo pipefail`
    # and runs ShellCheck at build time.
    echo "Hello, world!"
  '';
}
```

### Why this standard is enforced:

1. **ShellCheck Verification**: `writeShellApplication` runs `shellcheck` during evaluation/build, catching syntax errors and unquoted variables early.
2. **Deterministic PATH**: Binaries listed in `runtimeInputs` are wrapped into the script's `PATH`, eliminating runtime "command not found" errors regardless of user environment.
3. **No Redundant PATH Checks**: Avoid defensive `command -v` checks inside the script for tools declared in `runtimeInputs`.

### Exception: `tui-wrap` (`writeShellScriptBin` + NixOS Module)

[`tui-wrap.nix`](./tui-wrap.nix) is an intentional exception: it uses `pkgs.writeShellScriptBin` (because it executes arbitrary runtime commands resolved via `command -v "$APP_NAME"` that cannot be statically listed in `runtimeInputs`) and is imported as a NixOS module via `imports = [ ./tui-wrap.nix ]` in [`default.nix`](./default.nix) so it can also install `pkgs.foot`.

---

## Registering a New Script

1. Create `./modules/shell-scripts/<script-name>.nix`.
2. Import it in [`modules/shell-scripts/default.nix`](./default.nix) under the `scripts` set, which injects the shared `common` helper set (`pkgs`, `hostname`, `username`, `config_path`, `logHelpers`, `bwrapMaskSecrets`, `mkSafeNodeSandbox`) and exposes the derivation in `environment.systemPackages`.

---

## Documentation

For workflow deep-dives (`rebuild`, `update-wallpaper` path precedence, `update-homelab`) and shared script conventions, refer to the online guide:

📖 **[Custom Shell Scripts Documentation](https://nix.kyle-kwong.com/nix-config/shell-scripts/)**
