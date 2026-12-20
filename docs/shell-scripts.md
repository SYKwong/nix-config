---
title: Custom Shell Scripts
description: Custom CLI tools and system management utilities packaged as native Nix derivations.
---

The `modules/shell-scripts/` directory contains custom CLI tools and system management utilities packaged as native Nix derivations and added directly to `environment.systemPackages`.

---

## Existing Scripts

| Script                                      | Entrypoint File                                  | Builder                             | Description                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                         |
| :------------------------------------------ | :----------------------------------------------- | :---------------------------------- | :------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| **`rebuild`** (alias: **`nrs`**)            | `modules/shell-scripts/rebuild.nix`              | `writeShellApplication`             | NixOS rebuild engine: formats code, syncs Atuin history (`atuin-to-fish`), evaluates all physical fleet hosts, stages via `nh os boot`, activates live via `switch-to-configuration`, refreshes Noctalia `git_sync`, and checks for pending boot reboots across `kernel`, `initrd`, `kernel-modules`, `firmware`, `kernel-params`, or failed live switch (10s auto-skip prompt). Run via alias `nrs`.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                               |
| **`post-install`**                          | `modules/shell-scripts/post-install.nix`         | `writeShellApplication`             | Post-installation onboarding engine: runs hands-off by default (HTTPS→SSH remote, Dolphin state seeding, TPM2 auto-unlock, passphrase-protected ECDSA P-384 + legacy Ed25519 SSH keys via `--passphrase`/`--passphrase-file`/`SSH_PASSPHRASE` or TTY prompt, agenix rekey attempt) with opt-in `--auth` / `--auth-only` service authentication (Atuin, GitHub, GitLab, NordVPN).                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                    |
| **`hypr-virtual-monitor`**                  | `modules/shell-scripts/hypr-virtual-monitor.nix` | `writeShellApplication`             | Dynamic headless virtual monitor controller and idle socket watchdog for Hyprland and Sunshine streaming (`start`, `stop`, `toggle`, `watchdog`).                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                   |
| **`display-brightness`**                    | `modules/shell-scripts/display-brightness.nix`   | `writeShellApplication`             | Display brightness manager (`display-brightness up [step]` / `down`, default step `10`) targeting focused internal backlight with automatic fallback to `hyprsunset` software gamma (`10–100`) and Noctalia OSD updates.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                            |
| **`update-homelab`**                        | `modules/shell-scripts/update-homelab.nix`       | `writeShellApplication`             | Hybrid NixOS server VM + Debian/Ubuntu (`apt`) + Docker Compose stack updater over SSH: checks and upgrades remaining `apt` hosts (`externalHosts`, skipping up-to-date and phased/held-back hosts cleanly without `sudo`), compares and deploys `role = "server"` NixOS VMs from `outputs.nix` via `nixos-rebuild switch --target-host --sudo`, passwordlessly probes `/mnt/apps/stacks/*` Docker Compose images and updates outdated stacks (or all stacks via `-d`/`--docker`), skips TrueNAS OS and native TrueNAS middleware apps (`dockge`) which remain WebUI-managed, supports read-only `-c`/`--check`, `-i`/`--interactive`, standalone reboot-only `-r`/`--reboot` and `-ra`/`--reboot-all` (reboots VMs before `proxmox`), and tracks pending reboots (`reboot-required` or NixOS boot mismatches across `kernel`, `initrd`, `kernel-modules`, `firmware`, and `kernel-params`) without auto-rebooting. |
| **`update-system`**                         | `modules/shell-scripts/update-system.nix`        | `writeShellApplication`             | Fast-forwards local `main` from `origin` (stashing/restoring dirty state and returning to the starting branch or detached `HEAD` on exit); short-circuits if already up to date, otherwise runs `sudo /run/current-system/sw/bin/rebuild` (skipping non-root pre-checks) and auto-closes on success, refreshing Noctalia `git_sync` after restoring the starting checkout — launched via `tui-wrap update-system` from Noctalia's `git_sync` panel.                                                                                                                                                                                                                                                                                                                                                                                                                                                                 |
| **`update-wallpaper`** (alias: **`nwall`**) | `modules/shell-scripts/update-wallpaper.nix`     | `writeShellApplication`             | Automated wallpaper synchronization pipeline: auto-resolves wallpaper source repo (prioritizing `~/Projects/private-wallpaper`), rebase-pulls and pushes local changes, updates `wallpapers` flake input, rebuilds system live (`nrs`), submits an auto-merging MR, waits for auto-merge, fast-forwards local `main`, and cleans up the temporary branch.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                           |
| **`safe-python`**                           | `modules/shell-scripts/safe-python.nix`          | `writeShellApplication`             | Kernel-sandboxed Python test runner using Bubblewrap (`bwrap`). Runs Python with an immutable read-only root (`--ro-bind / /`), memory tmpfs (`/tmp`), unshared network/PID namespaces, scrubbed environment (`--clearenv`), and masked user credentials.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                           |
| **`safe-npm`**                              | `modules/shell-scripts/safe-npm.nix`             | `writeShellApplication`             | Supply-chain protected NPM runner using Bubblewrap. Confines writes to `$PWD`, `/tmp` (tmpfs), and the persistent NPM cache (`~/.cache/npm` → `~/.npm`), retains network access for registries, scrubs environment secrets (`--clearenv`), and masks credentials (`~/.ssh`, `~/.gnupg`, etc.).                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      |
| **`safe-npx`**                              | `modules/shell-scripts/safe-npx.nix`             | `writeShellApplication`             | Supply-chain protected NPX tool executor using Bubblewrap. Confines writes to `$PWD`, `/tmp` (tmpfs), and the persistent NPM cache (`~/.cache/npm` → `~/.npm`), retains network access for registries, scrubs environment secrets, and masks user credentials.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      |
| **`rofi-keybinds`**                         | `modules/shell-scripts/rofi-keybinds.nix`        | `writeShellApplication`             | Dynamic cheat sheet parsed from `hyprctl binds` and displayed in an interactive Rofi dmenu (`SUPER + SHIFT + /` or `SUPER + F1`).                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                   |
| **`kb-light-manager`**                      | `modules/shell-scripts/kb-light-manager.nix`     | `writeShellApplication`             | QMK keyboard backlight `off`/`on` state saver and restorer (`kb-light-manager off <vid> <pid>` / `on`) using `qmk_hid`.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                             |
| **`tui-wrap`**                              | `modules/shell-scripts/tui-wrap.nix`             | `writeShellScriptBin` _(Exception)_ | Spawns arbitrary CLI/TUI tools inside floating `footclient` surfaces (`--app-id="tui-float.<app>"`), centering the cursor and focusing an existing instance instead of spawning duplicates. Dynamically resolves commands from runtime `PATH`.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      |

---

## System Rebuild Workflow (`rebuild` / `nrs`)

The system rebuild engine standardizes configuration deployment across all hosts:

1. **Formatting**: Runs `nix fmt` automatically prior to building (when invoked as a non-root user) to keep the repository formatted.
2. **Atuin Sync**: Bridges newly synced shell history into local Fish suggestions via `atuin-to-fish`.
3. **Fleet Evaluation Gate**: Evaluates `system.build.toplevel.drvPath` across all physical fleet hosts (excluding `installer`) via `nix eval` to guarantee cross-host configuration integrity before staging changes.
4. **Passwordless Sudo Re-exec & Antigravity Backup Cleanup**: Re-executes privileged rebuild steps via passwordless `sudo` (`modules/core/no_password_rebuild.nix`) and removes stale `~/.gemini/antigravity-cli/settings.json.backup` files before activation so Home Manager can rewrite managed settings cleanly.
5. **Staging, Live Activation & Noctalia Refresh**: Creates a new bootloader entry via `nh os boot`, activates live system changes via `switch-to-configuration switch`, and sends `noctalia msg plugin local/git_sync:git_sync all refresh` so the bar indicator clears immediately.
6. **Pending Reboot Check**: Compares `/run/booted-system` against the staged `/nix/var/nix/profiles/system` across `kernel`, `initrd`, `kernel-modules`, `firmware`, and `kernel-params` (plus tracks `live-switch-failed`). If any reboot-requiring change is pending, lists the changed components (and running vs. staged kernel versions when `kernel` changed) and prompts the user to reboot immediately with an automatic **10-second timeout** (`read -r -t 10`) to prevent blocking unattended or automated rebuilds.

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

`update-homelab` updates remaining Debian/Ubuntu homelab hosts (`apt`), declarative NixOS server VMs (`nixos-rebuild`), and Docker Compose stacks under `/mnt/apps/stacks/*` sequentially over your declarative SSH aliases (`modules/profiles/workstation/ssh.nix`) without replacing each guest's baseline auto-updates:

- **Target Resolution & `./adopt.sh` Compatibility:**
  - `role = "server"` NixOS VMs are discovered dynamically from `hosts` in `outputs.nix`.
  - Remaining Debian/Ubuntu targets (`proxmox`) are filtered against `keys.externalHosts` in `secrets/keys.nix` (excluding hosts already migrated to NixOS `server` role), so adopted forks start cleanly with an empty list unless hosts are passed on the command line (e.g., `update-homelab proxmox`).
  - `truenas` is explicitly excluded from OS, reboot, and native middleware app updates (both TrueNAS OS and TrueNAS apps like Dockge remain WebUI-managed; passing `truenas` directly logs a warning and skips it). Only standalone Docker Compose stacks under `/mnt/apps/stacks/` are checked and updated.
- **Modes & Flags:**
  - `-c`, `--check`: Read-only status table across targets showing `UPGRADABLE`, `HELD`, `REBOOT`, and `DETAILS` (`apt-get -s upgrade` + `/var/run/reboot-required` on Debian/Ubuntu; `/run/current-system` vs. local flake evaluation + booted-vs-current comparison across `kernel`, `initrd`, `kernel-modules`, `firmware`, and `kernel-params` with mismatch reasons on NixOS VMs), plus a passwordless `/mnt/apps/stacks/*` Compose stack image-update table.
  - `-d`, `--docker`: Docker Compose mode (skips host updates): checks (`-c`) or live-pulls/updates running Compose stacks under `/mnt/apps/stacks/`, accepting optional stack filters (e.g., `update-homelab -d -i downloads jellyfin`).
  - `-i`, `--interactive`: Prompts `[y/N]` before applying host updates (`apt` upgrade or `nixos-rebuild switch`) or each Compose stack update.
  - `-r`, `--reboot`: Standalone reboot-only mode that performs no package/system updates and reboots the explicitly specified host(s) via `systemd-run --on-active=1s systemctl reboot` (requires explicit host arguments and cannot be combined with any other flags; skips `truenas`).
  - `-ra`, `--reboot-all`: Standalone reboot-only mode (cannot be combined with other flags or host arguments) that probes all default targets for pending reboots (`/var/run/reboot-required` or NixOS `kernel`/`initrd`/`kernel-modules`/`firmware`/`kernel-params` mismatches, logging specific reasons) and reboots only hosts requiring one, ordering `proxmox` last so hosted VMs schedule their reboots before the hypervisor.
- **NixOS Server VM Deployments:** Compares `/run/current-system` against `nixosConfigurations.<host>.config.system.build.toplevel.outPath` before deploying `nixos-rebuild switch --flake "$REPO#<host>" --target-host "<host>" --sudo` (equivalent to `just deploy <host>`).
- **Docker Compose Stacks (`/mnt/apps/stacks/*`):** Pre-checks read cached image update flags passwordlessly (`midclt call app.image.query` paired with `/mnt/apps/stacks/*/compose.yaml`) without mutating TrueNAS middleware or apps. When updates are needed (or when `-d`/`--docker` is passed), updates run in a single `ssh -t` session filtered strictly to running projects whose `ConfigFiles` reside under `/mnt/apps/stacks/` (never touching `ix-*` / `/mnt/.ix-apps/` middleware apps), running `pull --ignore-buildable`, `up -d`, and `docker image prune -f` (using `docker` directly if `/var/run/docker.sock` is writable, otherwise prompting `sudo -v` once). TrueNAS OS, reboots, and native TrueNAS apps (`dockge`) remain WebUI-managed.
- **Safe Remote Execution (`apt`):** Update mode pre-checks each Debian/Ubuntu host's `apt-daily.timer` cache passwordlessly via `LC_ALL=C apt-get -s upgrade` and skips hosts with `0` actionable upgrades (including phased/held-back packages), so `sudo` and `apt-get upgrade` only run when packages are actually installable. Strictly runs in-place `apt-get upgrade` (never `dist-upgrade`/`full-upgrade`), so major or breaking transitions (including Proxmox major/kernel transitions) remain 100% manual. Never reboots hosts automatically—reminds you when a reboot is pending so you can run `update-homelab -r <host>` or `update-homelab -ra` when ready. Executes under `DPkg::Lock::Timeout=60` with `env DEBIAN_FRONTEND=noninteractive`, `--force-confdef`, and `--force-confold` (keeping `sudo` credentials inside the `ssh -t` TTY session and running directly when already `root`, such as on `proxmox`).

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
2. Import it in `modules/shell-scripts/default.nix` under the `scripts` set, which automatically passes the shared `common` helper set (`pkgs`, `hostname`, `username`, `config_path`, `logHelpers`, `buildNixosRebootReasonsSnippet`, `noctaliaGitSyncRefreshHelper`, `bwrapMaskSecrets`, `mkSafeNodeSandbox`) and exposes the derivation in `environment.systemPackages`.
3. Run `nrs` to build and link the script into your system profile.
