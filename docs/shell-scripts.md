---
title: Custom Shell Scripts
description: Custom CLI tools and system management utilities packaged as native Nix derivations.
---

The `modules/shell-scripts/` directory contains custom CLI tools and system management utilities packaged as native Nix derivations and added directly to `environment.systemPackages`.

---

## Existing Scripts

| Script                                      | Entrypoint File                                  | Builder                             | Description                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  |
| :------------------------------------------ | :----------------------------------------------- | :---------------------------------- | :----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **`rebuild`** (alias: **`nrs`**)            | `modules/shell-scripts/rebuild.nix`              | `writeShellApplication`             | NixOS rebuild engine: formats code, syncs Atuin history (`atuin-to-fish`), evaluates all physical fleet hosts, stages via `nh os boot`, activates live via `switch-to-configuration`, refreshes Noctalia `git_sync`, and checks for pending kernel reboots (10s auto-skip prompt). Run via alias `nrs`.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      |
| **`post-install`**                          | `modules/shell-scripts/post-install.nix`         | `writeShellApplication`             | Post-installation onboarding engine: runs hands-off by default (HTTPS→SSH remote, Dolphin state seeding, TPM2 auto-unlock, passphrase-protected ECDSA P-384 + legacy Ed25519 SSH keys via `--passphrase`/`--passphrase-file`/`SSH_PASSPHRASE` or TTY prompt, agenix rekey attempt) with opt-in `--auth` / `--auth-only` service authentication (Atuin, GitHub, GitLab, NordVPN).                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                             |
| **`hypr-virtual-monitor`**                  | `modules/shell-scripts/hypr-virtual-monitor.nix` | `writeShellApplication`             | Dynamic headless virtual monitor controller and idle socket watchdog for Hyprland and Sunshine streaming (`start`, `stop`, `toggle`, `watchdog`).                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                            |
| **`display-brightness`**                    | `modules/shell-scripts/display-brightness.nix`   | `writeShellApplication`             | Display brightness manager (`display-brightness up [step]` / `down`, default step `10`) targeting focused internal backlight with automatic fallback to `hyprsunset` software gamma (`10–100`) and Noctalia OSD updates.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                     |
| **`update-homelab`**                        | `modules/shell-scripts/update-homelab.nix`       | `writeShellApplication`             | Declarative SSH `apt` and Docker Compose updater/checkup tool for homelab hosts (`docker`, `nas`, `proxmox`, `ssh-jump`, `unifi`, derived from `secrets/keys.nix` `externalHosts`): pre-checks actionable `apt` upgrades passwordlessly via `apt-get -s upgrade` (skipping up-to-date and phased/held-back hosts without requesting `sudo`), updates running Docker Compose stacks on `docker` (`pull --ignore-buildable`, `up -d`, `docker image prune -f`) by default or standalone via `-d`/`--docker`, supports read-only `-c`/`--check`, `-i`/`--interactive`, standalone reboot-only `-r`/`--reboot` for explicit host(s) and `-ra`/`--reboot-all` for default hosts flagging `/var/run/reboot-required` (cannot be combined with other flags; no `apt` changes), strict in-place `apt-get upgrade` (no `dist-upgrade`; major upgrades stay manual), safe non-interactive `dpkg` defaults, and pending-reboot reminders (never reboots automatically). |
| **`update-system`**                         | `modules/shell-scripts/update-system.nix`        | `writeShellApplication`             | Fast-forwards local `main` from `origin` (stashing/restoring dirty state and returning to the starting branch or detached `HEAD` on exit); short-circuits if already up to date, otherwise runs `sudo /run/current-system/sw/bin/rebuild` (skipping non-root pre-checks) and auto-closes on success, refreshing Noctalia `git_sync` after restoring the starting checkout — launched via `tui-wrap update-system` from Noctalia's `git_sync` panel.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          |
| **`update-wallpaper`** (alias: **`nwall`**) | `modules/shell-scripts/update-wallpaper.nix`     | `writeShellApplication`             | Automated wallpaper synchronization pipeline: auto-resolves wallpaper source repo (prioritizing `~/Projects/private-wallpaper`), rebase-pulls and pushes local changes, updates `wallpapers` flake input, rebuilds system live (`nrs`), submits an auto-merging MR, waits for auto-merge, fast-forwards local `main`, and cleans up the temporary branch.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                    |
| **`safe-python`**                           | `modules/shell-scripts/safe-python.nix`          | `writeShellApplication`             | Kernel-sandboxed Python test runner using Bubblewrap (`bwrap`). Runs Python with an immutable read-only root (`--ro-bind / /`), memory tmpfs (`/tmp`), unshared network/PID namespaces, scrubbed environment (`--clearenv`), and masked user credentials.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                    |
| **`safe-npm`**                              | `modules/shell-scripts/safe-npm.nix`             | `writeShellApplication`             | Supply-chain protected NPM runner using Bubblewrap. Confines writes to `$PWD`, `/tmp` (tmpfs), and the persistent NPM cache (`~/.cache/npm` → `~/.npm`), retains network access for registries, scrubs environment secrets (`--clearenv`), and masks credentials (`~/.ssh`, `~/.gnupg`, etc.).                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                               |
| **`safe-npx`**                              | `modules/shell-scripts/safe-npx.nix`             | `writeShellApplication`             | Supply-chain protected NPX tool executor using Bubblewrap. Confines writes to `$PWD`, `/tmp` (tmpfs), and the persistent NPM cache (`~/.cache/npm` → `~/.npm`), retains network access for registries, scrubs environment secrets, and masks user credentials.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                               |
| **`rofi-keybinds`**                         | `modules/shell-scripts/rofi-keybinds.nix`        | `writeShellApplication`             | Dynamic cheat sheet parsed from `hyprctl binds` and displayed in an interactive Rofi dmenu (`SUPER + SHIFT + /` or `SUPER + F1`).                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                            |
| **`kb-light-manager`**                      | `modules/shell-scripts/kb-light-manager.nix`     | `writeShellApplication`             | QMK keyboard backlight `off`/`on` state saver and restorer (`kb-light-manager off <vid> <pid>` / `on`) using `qmk_hid`.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      |
| **`tui-wrap`**                              | `modules/shell-scripts/tui-wrap.nix`             | `writeShellScriptBin` _(Exception)_ | Spawns arbitrary CLI/TUI tools inside floating `footclient` surfaces (`--app-id="tui-float.<app>"`), centering the cursor and focusing an existing instance instead of spawning duplicates. Dynamically resolves commands from runtime `PATH`.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                               |

---

## System Rebuild Workflow (`rebuild` / `nrs`)

The system rebuild engine standardizes configuration deployment across all hosts:

1. **Formatting**: Runs `nix fmt` automatically prior to building (when invoked as a non-root user) to keep the repository formatted.
2. **Atuin Sync**: Bridges newly synced shell history into local Fish suggestions via `atuin-to-fish`.
3. **Fleet Evaluation Gate**: Evaluates `system.build.toplevel.drvPath` across all physical fleet hosts (excluding `installer`) via `nix eval` to guarantee cross-host configuration integrity before staging changes.
4. **Passwordless Sudo Re-exec & Antigravity Backup Cleanup**: Re-executes privileged rebuild steps via passwordless `sudo` (`modules/core/no_password_rebuild.nix`) and removes stale `~/.gemini/antigravity-cli/settings.json.backup` files before activation so Home Manager can rewrite managed settings cleanly.
5. **Staging, Live Activation & Noctalia Refresh**: Creates a new bootloader entry via `nh os boot`, activates live system changes via `switch-to-configuration switch`, and sends `noctalia msg plugin local/git_sync:git_sync all refresh` so the bar indicator clears immediately.
6. **Pending Kernel Reboot Check**: Compares the running kernel (`uname -r`) against the newly staged kernel in `/nix/var/nix/profiles/system/kernel`. If a kernel update is pending, prompts the user to reboot immediately with an automatic **10-second timeout** (`read -r -t 10`) to prevent blocking unattended or automated rebuilds.

---

## Wallpaper Synchronization Workflow (`update-wallpaper` / `nwall`)

The `update-wallpaper` pipeline automates the end-to-end synchronization of private wallpapers into the NixOS configuration:

> [!NOTE]
> Daily background commits and pushes for `~/Projects/private-wallpaper` are handled automatically by `git-auto-sync` (`modules/systemd-services/git-auto-sync.nix`). `update-wallpaper` (`nwall`) remains the explicit command for updating `flake.lock`, rebuilding the system, and opening the auto-merge MR.

1. **Wallpaper Repo Sync & Push**: Inspects the local wallpaper repository (resolved via path priority), runs `git pull --rebase --autostash origin <branch>`, commits uncommitted changes (if present), and pushes `HEAD` to `origin` (`private-wallpaper.git`).
2. **Branching & Flake Update**: Aborts if `nix-config` has uncommitted changes. When starting on `main`, fast-forwards local `main` and branches `wallpaper-update-<timestamp>` from it (when starting on another branch, fetches and branches from `origin/main`), then runs `nix flake update wallpapers`. If `flake.lock` has no diff, the temporary branch is deleted and the script exits early.
3. **Local Rebuild Verification**: Executes `rebuild` (`nrs`) live on the workstation to verify that the updated wallpaper assets evaluate, build, and switch cleanly.
4. **Auto-Merge Request via Git Push Options**: Formats code with `nix fmt`, commits `flake.lock`, and pushes the branch directly to GitLab using native push options:
   ```bash
   git push -u origin "$UPDATE_BRANCH" \
     -o merge_request.create \
     -o merge_request.target=main \
     -o merge_request.title="chore(flake): update wallpapers $(date +'%Y-%m-%d')" \
     -o merge_request.description="Automated wallpaper update via update-wallpaper script." \
     -o merge_request.auto_merge \
     -o merge_request.remove_source_branch \
     -o merge_request.squash
   ```
5. **CI Gate Optimization**: GitLab CI (`.gitlab-ci.yml`) matches source branches against `/^[a-z0-9-]+-update-/` (such as `wallpaper-update-*` and `flake-update-*`) and sets `verify-flake` to `when: manual` with `allow_failure: true`, keeping a non-blocking MR pipeline so GitLab can immediately auto-merge locally verified updates.
6. **State Restoration & Auto-Merge Sync**: Checks out the user's starting Git branch, polls `origin` up to 60 seconds for GitLab auto-merge to land on `origin/main`, fast-forwards local `main` (via `pull --ff-only` when on `main`, or fast-forward `update-ref` when on another branch), deletes the temporary `wallpaper-update-*` branch, and refreshes Noctalia's `git_sync` indicator.

### Wallpaper Repository Path Priority

The script automatically detects the local wallpaper source repository by probing for an existing `.git` directory in descending order of precedence:

| Priority | Path                                             | Category             | Rationale                                                                                                                               |
| :------: | :----------------------------------------------- | :------------------- | :-------------------------------------------------------------------------------------------------------------------------------------- |
|  **0**   | `$WALLPAPER_DIR`                                 | Environment Variable | Explicit runtime override passed by caller.                                                                                             |
|  **1**   | `~/Projects/private-wallpaper`                   | **Primary Default**  | Local development workspace in `~/Projects` matching upstream repo name. Fast NVMe storage eliminates prompt/listing latency.           |
|  **2**   | `~/Projects/[Ww]allpaper[s]`                     | Workspace            | Local development directory (accepts `wallpaper`, `Wallpaper`, `wallpapers`, `Wallpapers`).                                             |
|  **3**   | `~/Pictures/{private-wallpaper,[Ww]allpaper[s]}` | User Media           | Standard XDG Pictures directory (checks `private-wallpaper` first, then `wallpaper`, `Wallpaper`, `wallpapers`, `Wallpapers`).          |
|  **4**   | `~/[Ww]allpaper[s]`                              | Legacy Local         | Home directory legacy path (accepts `Wallpaper`, `wallpaper`, `Wallpapers`, `wallpapers`) for backwards compatibility during migration. |

If none of the candidate paths contain an initialized `.git` repository, the script falls back to `~/Projects/private-wallpaper` and exits with an error.

---

## Homelab Update Workflow (`update-homelab`)

`update-homelab` updates Debian/Ubuntu homelab hosts (`apt`) and running Docker Compose stacks sequentially over your declarative SSH aliases (`modules/core/ssh.nix`) without replacing each guest's default `unattended-upgrades` setup:

- **Target Resolution & `./adopt.sh` Compatibility:** Default targets (`docker`, `nas`, `proxmox`, `ssh-jump`, `unifi`) are filtered against `keys.externalHosts` in `secrets/keys.nix`, so adopted forks start cleanly with an empty list unless hosts are passed on the command line (e.g., `update-homelab docker unifi`). Running Docker Compose stacks on `docker` are also updated whenever `docker` is among the targets (including default no-argument runs). Passing `truenas` logs a warning and skips it cleanly because TrueNAS is updated via WebUI.
- **Modes & Flags:**
  - `-c`, `--check`: Read-only status table across targets showing `UPGRADABLE`, `HELD` (phased/kept-back), and `REBOOT` (`/var/run/reboot-required`) via passwordless `apt-get -s upgrade`, plus running Docker Compose stacks when `docker` is targeted (no `sudo`).
  - `-d`, `--docker`: Docker-only mode (skips `apt` updates): checks (`-c`) or updates running Docker Compose stacks on `docker`, accepting optional stack name filters (e.g., `update-homelab -d -i jellyfin navidrome`).
  - `-i`, `--interactive`: Prompts `[y/N]` before requesting `sudo` and upgrading each host with actionable updates, or before updating each Docker stack.
  - `-r`, `--reboot`: Standalone reboot-only mode that performs no `apt` updates and reboots the explicitly specified host(s) via `systemd-run --on-active=1s systemctl reboot` (requires explicit host arguments and cannot be combined with any other flags).
  - `-ra`, `--reboot-all`: Standalone reboot-only mode (cannot be combined with any other flags or host arguments) that probes all default targets for `/var/run/reboot-required` and reboots only hosts requiring a reboot, ordering `proxmox` last so hosted VMs schedule their reboots before the hypervisor.
- **Docker Compose Updates (`docker`):** Running stacks are auto-discovered via `docker compose ls --format json` (stopped stacks remain stopped), pulled with `--ignore-buildable` so locally built services (such as `glance-helper`) do not fail, recreated with `up -d`, and followed by `docker image prune -f` when one or more stacks were updated (all without `sudo`).
- **Safe Remote Execution (`apt`):** Update mode pre-checks each host's `apt-daily.timer` cache passwordlessly via `LC_ALL=C apt-get -s upgrade` and skips hosts with `0` actionable upgrades (including phased/held-back packages), so `sudo` and `apt-get upgrade` only run when packages are actually installable. Strictly runs in-place `apt-get upgrade` (never `dist-upgrade`/`full-upgrade`), so major or breaking transitions (including Proxmox major/kernel transitions) remain 100% manual. Never reboots hosts automatically—reminds you when `/var/run/reboot-required` is pending so you can run `update-homelab -r <host>` or `update-homelab -ra` when ready. Executes under `DPkg::Lock::Timeout=60` with `env DEBIAN_FRONTEND=noninteractive`, `--force-confdef`, and `--force-confold` (keeping `sudo` credentials inside the `ssh -t` TTY session and running directly when already `root`, such as on `proxmox`).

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

1. **Build-Time ShellCheck Verification:** `writeShellApplication` runs `shellcheck` during evaluation and build, catching syntax errors, unquoted variables, and bash anti-patterns early.
2. **Deterministic `PATH` Wrapping:** Binaries listed in `runtimeInputs` are wrapped into the script's `PATH`, eliminating runtime "command not found" errors regardless of the user's interactive environment.
3. **No Redundant PATH Checks:** Avoid defensive `command -v` checks inside the script for tools declared in `runtimeInputs`.

### Exception: `tui-wrap` (`writeShellScriptBin` + NixOS Module)

`tui-wrap.nix` is an intentional exception: it uses `pkgs.writeShellScriptBin` (because it executes arbitrary runtime commands resolved via `command -v "$APP_NAME"` that cannot be statically listed in `runtimeInputs`) and is imported as a full NixOS module via `imports = [ ./tui-wrap.nix ]` in `modules/shell-scripts/default.nix` so it can also install `pkgs.foot`.

---

## Registering a New Script

1. Create `modules/shell-scripts/<script-name>.nix`.
2. Import it in `modules/shell-scripts/default.nix` under the `scripts` set, which automatically passes the shared `common` helper set (`pkgs`, `hostname`, `username`, `config_path`, `logHelpers`, `bwrapMaskSecrets`, `mkSafeNodeSandbox`) and exposes the derivation in `environment.systemPackages`.
3. Run `nrs` to build and link the script into your system profile.
