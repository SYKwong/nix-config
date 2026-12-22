---
title: Home Manager User Configuration
description: Declarative user-space environment, Noctalia desktop shell, live dotfiles, and application suites.
---

The `home/` directory contains declarative user-space configurations managed by [Home Manager](https://github.com/nix-community/home-manager). Everything defined here operates strictly within the user environment (`programs.*`, `home.*`, `xdg.*`) and is imported across all hosts via `modules/home-manager/default.nix`.

---

## Directory Taxonomy

| Category        | Path             | Description                                                                                                                           |
| :-------------- | :--------------- | :------------------------------------------------------------------------------------------------------------------------------------ |
| **`ai/`**       | `home/ai/`       | AI agent tooling (Antigravity CLI, Antigravity Hub).                                                                                  |
| **`core/`**     | `home/core/`     | Baseline user environment (`xdg.userDirs`, default folder structures).                                                                |
| **`cli/`**      | `home/cli/`      | Terminal utilities (`atuin`, `bat`, `btop`, `direnv`, `eza`, `fastfetch`, `fzf`, `git`, `yazi`, `yt-dlp`, `zoxide`).                  |
| **`desktop/`**  | `home/desktop/`  | Noctalia desktop shell (status bar, OSD, lockscreen, runner, idle management, `git_sync` plugin).                                     |
| **`browsers/`** | `home/browsers/` | Web browsers (Zen Browser, Helium).                                                                                                   |
| **`editors/`**  | `home/editors/`  | Text editors, primarily NixVim (declarative Neovim) and Zed.                                                                          |
| **`media/`**    | `home/media/`    | Media players and desktop streaming (`feishin`, `mpv`, `jellyfin-desktop`).                                                           |
| **`shell/`**    | `home/shell/`    | Fish shell functions/theme/history merge, Starship prompt (`fish.nix`), and shell aliases (`alias.nix`).                              |
| **`social/`**   | `home/social/`   | Messaging and social clients (`vesktop`).                                                                                             |
| **`theme/`**    | `home/theme/`    | GTK dark-mode defaults and opt-in Stylix user targets (`gtk`, `kde`, `qt`; `autoEnable = false` globally).                            |
| **`misc/`**     | `home/misc/`     | System glue: out-of-store dotfiles (`dotfile.nix`), custom/hidden desktop entries, and KDE Sycoca invalidation (`desktop-cache.nix`). |

---

## Key Conventions

### 1. User Scope Purity

Modules in `home/` operate strictly within user space. Packages are declared via `home.packages` (or program-specific `programs.<name>.enable` options), and user-level background daemons are managed via Home Manager's own `services.*` options or user systemd units (`systemd.user.services`). System-wide configuration (such as hardware drivers, kernel parameters, and root-level system services) belongs in `modules/`.

### 2. Live Out-of-Store Dotfiles

Fast-iterating configuration files (such as Hyprland Lua scripts, Kitty, and Foot configurations) are not baked into the read-only Nix store. Instead, they reside in `config/` and are symlinked directly via `config.lib.file.mkOutOfStoreSymlink` in `home/misc/dotfile.nix`. See the [Out-of-Store Dotfiles](/nix-config/dotfiles/) guide for details.

### 3. Desktop Entries & Application Hiding

Custom `.desktop` launchers and hiding rules for unwanted third-party app shortcuts are managed in `home/misc/`. See the [Managing Desktop Entries](/nix-config/desktop-entries/) guide.

### 4. Host-Specific User Extensions

Common configurations are shared by all machines. If a machine requires unique user packages or settings, place them in `hosts/<hostname>/home/default.nix`, which is automatically discovered and imported.

### 5. Declarative Application State Merging

For applications that persist mutable JSON state directly in profile paths (such as Helium Browser's Chromium `Preferences` and Antigravity Hub's `~/.gemini/config/config.json`), configuration values are declared as Nix attribute sets, rendered via `pkgs.writeText`, and merged into `$HOME` during Home Manager activation hooks (`home.activation.<name>`) using `jq` deep-merging to prevent user profile state erasure.

### 6. Workload-Segmented Media Players

Desktop media players are segmented by workload:

- **`feishin`**: Navidrome / Subsonic music streaming client with out-of-store configuration.
- **`mpv`**: General media player configured with `autocreate-playlist = "same"` (enqueuing neighboring tracks) and `vo = "gpu-next"` with `target-colorspace-hint = true` / `target-colorspace-hint-mode = "source"` (note: Hyprland HDR output is currently disabled on `mini-pc-k8` via `supports_hdr = -1`, while `framework16` runs SDR `dcip3`). Compositor blur and transparency are eliminated via Hyprland window rules (`force_rgbx = true` and `opaque = true`).
- **`jellyfin-desktop`**: TV and movie streaming from local Jellyfin media servers.

### 7. Shell History & Smart Suggestions (`atuin` + `atuin-to-fish`)

Shell history is synchronized across devices headlessly via Atuin (`home/cli/atuin.nix`):

- **Headless Sync**: Atuin operates purely as a background synchronization engine without intercepting terminal keybindings (`Ctrl+R` and Up-arrow remain native to FZF and Fish).
- **Declarative Authentication**: Atuin automatically authenticates across the fleet using credentials stored in `secrets/atuin-credentials.age` via `atuin-auto-login` (invoked by `systemd.user.services.atuin-auto-login`, `atuin-to-fish` during `rebuild`, and `post-install --auth` / `--auth-only`), eliminating interactive login prompts. See [Atuin Shell History Sync Setup](/nix-config/secrets/#4-atuin-shell-history-sync-setup-atuin-credentialsage) for instructions on registering or obtaining your 24-word encryption key.
- **Autosuggestion Bridging**: Fish's inline ghost-text autosuggestions query local Fish history. To keep suggestions populated with synced commands across machines, `atuin-to-fish` runs automatically at the start of `rebuild` (`nrs`), extracting newly synced commands from Atuin and merging them into Fish history.
- **Live Prompt Sync**: `fish/conf.d/history-merge.fish` merges newly written commands on prompt, ensuring open sessions immediately reflect incoming suggestions.

### 8. Declarative Zen Browser Pins, Essentials & Space Routing (`home/browsers/zen.nix`)

Zen Browser pinned tabs and global essentials are managed declaratively via `programs.zen-browser.profiles.<name>.pins` through `inputs.zen-browser.homeModules.beta`:

- **Pin Identification (`id`)**: Leave `id` unset on pins and spaces; `zen-browser-flake` deterministically derives each UUID from its attribute path (renaming an attribute changes its derived UUID) and injects it as `zenSyncId` (`"{<uuid>}"`) inside `zen-sessions.jsonlz4` to track tab identity across window lifecycles, workspace switches, and nested folders (`folderParentId`). When cross-referencing an ID (for example, assigning `workspace` or `folderParentId`), reference `spaces."<name>".id` or `pins."<name>".id` rather than hardcoding UUIDs.
- **Session Reconciliation (`pinsForce`)**: When `pinsForce = true` and `pinsForceAction = "remove"`, Home Manager compares existing session tabs against declared pins during activation. Undeclared pinned tabs are pruned from the session, while declared pins have their URLs, labels, and ordering (`position`) reconciled without duplicating tabs.
- **Global Essentials (`isEssential = true`)**: Pins with `isEssential = true` are pinned globally across all Zen workspaces (displayed at the top of the sidebar or in SuperPins grids). Pins without this flag are workspace-scoped.
- **External Link Routing (`spaceRouting`)**: `programs.zen-browser.profiles.<name>.spaceRouting.defaultExternalRoute = "little-window"` routes links opened from external applications (such as Kitty or desktop apps) into Little Zen via `zen-space-routing.jsonlz4`. Leaving `spaceRouting.force = false` preserves any manually configured domain rules; close Zen Browser before running `nrs` so activation edits to `zen-space-routing.jsonlz4` are not overwritten on exit.
- **Chrome-Free Little Zen Popup (`userChrome`)**: `userChrome` hides `#zen-appcontent-navbar-wrapper` and resets `#zen-tabbox-wrapper` margins and `.browserSidebarContainer` inner rounding/shadow on `:root[zen-little-window]:not([zen-little-window-urlbar-only])` so Little Zen opens as a border-to-border popup while keeping the URL-bar-only quick-search mode intact. Because hiding the top bar also hides the "Open in Space" button, press `Ctrl + O` (`zen-glance-expand`, rebindable via `keyboardShortcuts` in `home/browsers/zen.nix`) to promote the page into the main Zen window and close Little Zen (focused automatically via Hyprland's `misc.focus_on_activate = true`), or `Ctrl + W` to dismiss it.

### 9. Antigravity Agent Memory & Just-in-Time Sync (`home/ai/antigravity.nix`)

Antigravity CLI (`agy`) persistent memory and cross-machine knowledge synchronization is managed through two complementary mechanisms:

- **In-Tree Memory (`.agents/memory.md` / `AGENTS.md`)**: Used for repositories that accept in-tree agent memory and documentation. Memories are committed and travel natively alongside codebase changes via Git.
- **Out-of-Tree Dev Notes (`~/Projects/dev-notes`)**: For external, upstream, or client repositories where adding `.agents/` or `AGENTS.md` is forbidden or would pollute upstream pull requests.

#### Setting Up the Private `dev-notes` Repository

To initialize cross-machine agent memory across your fleet:

1. **Create a Private Repository**: Create a private repository named `dev-notes` on GitLab (or GitHub).
2. **Clone to Workstations**:
   ```bash
   git clone git@gitlab.com:<your-username>/dev-notes.git ~/Projects/dev-notes
   ```
3. **Scaffold Directory Structure**:
   ```bash
   mkdir -p ~/Projects/dev-notes/projects
   ```
   - **`projects/<repo-name>.md`**: Per-project learnings, environment notes, and architecture workarounds for external codebases (e.g. `nixpkgs.md`, `linux-kernel.md`).

#### Just-in-Time Lifecycle Hooks

Instead of continuous background daemons, synchronization is automated just-in-time via `home/ai/antigravity.nix`:

- **`SessionStart`**: Automatically runs `git pull --rebase --autostash -q` in `~/Projects/dev-notes` before your first prompt.
- **`Stop`**: Checks `git status --porcelain` (detecting untracked, unstaged, and staged changes) upon conversation completion, stages with `git add -A`, commits, and pushes to remote.
- **Scheduled Fallback (`git-auto-sync`)**: In addition to session hooks, `modules/systemd-services/git-auto-sync.nix` runs `git-auto-sync-dev-notes.timer` daily in the background (`Nice = 19`, `flock` + `index.lock` wait guards) so manual edits made outside Antigravity sessions and previously offline commits are synchronized automatically.
- **Offline Resilient**: Uses SSH guards (`BatchMode=yes`, `ConnectTimeout=3`). If working offline (or before `dev-notes` is cloned), the hooks safely bypass in milliseconds without blocking prompt execution.

#### Execution Mode, Default Model & Permission Policy

Since Antigravity CLI v1.5.7+ defaults `agentMode` to `"auto"` (which auto-approves workspace edits, reads outside the workspace, and auto-evaluates commands outside the terminal sandbox), `home/ai/antigravity.nix` explicitly pins `agentMode = ""` (`default` mode), `toolPermission = "request-review"`, `model = "Orchestrator (Neon)"`, and `orchestrator` (`planner = "Gemini 4 Neon (XHigh)"`, `executor = "Gemini 4 Hydrogen (High)"`). `~/.gemini/antigravity-cli/settings.json` remains declaratively managed by Home Manager (with `rebuild` cleaning up stale `.backup` files on activation). This ensures only commands and workspace paths explicitly permitted by `allowRules` and `pipelineAllowHook` run without prompting, while `permissions.ask` guards destructive/mutating actions (`git commit/push/reset/restore`, `nixos-rebuild`, `rm`) and `permissions.deny` hard-blocks `sudo`, `dd`, `mkfs.*`, `rm -rf /`, `~/.ssh`, and `.git` directories.

Because interactive `/model` switches persist to `settings.json`, `home/ai/antigravity.nix` wraps `pkgs.antigravity-cli` to inject `--settings` with both `model` and `orchestrator` (`planner` and `executor`) automatically on new sessions while deferring to subcommands (`models`, `changelog`, `mcp`, `plugin`, etc.), explicit `--model` / `--settings` overrides, and resumed conversations (`-c`/`--continue`, `--conversation`, `-r`/`--resume`).

#### Antigravity Hub Sync (`~/.gemini/config/config.json`)

`home/ai/antigravity.nix` also installs `pkgs.antigravity-hub` and deep-merges the shared `allowRules` / `askRules` / `denyRules` (`userSettings.globalPermissionGrants`) plus Hub policy settings (`permissionPreset = "AGENT_PERMISSION_PRESET_DEFAULT"`, `autoExecutionPolicy = "CASCADE_COMMANDS_AUTO_EXECUTION_PROCEED_IN_SANDBOX"`, `enableTerminalSandbox`, `nonWorkspaceFileAccessPolicy = "AGENT_SETTING_POLICY_ASK"`, `enableNotificationsForSpecialEvents`, and `remoteControlEnabled`) into `~/.gemini/config/config.json` via `home.activation.antigravityHubConfig` (`jq -s '.[0] * .[1]'` under `umask 077` to preserve `0600` permissions). This preserves per-host runtime fields (`plugins`, `sidecars`, `remoteControlHostname`) while `~/.gemini/GEMINI.md` and `~/.gemini/config/hooks.json` are shared natively between CLI and Hub. Close Antigravity Hub before running `nrs` so activation merges are not overwritten on exit.

#### Pre-Approved Git Workspaces

To streamline multi-repo workflows without interactive permission prompts, `home/ai/antigravity.nix` pre-approves safe read, staging, branch/working-tree (`status`, `diff`, `log`, `branch`, `checkout`, `switch`, `fetch`, `rebase`, `add`, `rm`, `stash`), and hook-disabled `--ff-only` trunk pull subcommands both unscoped and via `git -C <dir>` across `~/nix-config` and the explicit `projectRepos` allowlist (`3d/minisforum-ai-x1-pro-1u-tray`, `dev-notes`, `flake-templates`, `homelab-docs`, `homelab-stacks`, `nix-docs`, `nixos-hardware`, `noctalia` under `~/Projects`). History-publishing and reset operations (`commit`, `push`, `reset`, `restore`) remain strictly guarded.

#### Pre-Approved Build Tools in Development Shells

To avoid host toolchain pollution and ensure reproducible native builds, C/C++/Meson build tools are omitted from the global host PATH (while `just`, `nodejs`, and `python3` remain globally installed via `modules/profiles/workstation/packages.nix`). `command(nix develop)` is included in `allowRules` so the CLI engine accepts hook-approved devshell launches, while `pipelineAllowHook` strips `"nix develop"` from its generic `allowedCommands` so every invocation passes through `extract_nix_develop_inner` (`nix develop -c <cmd>`, `--command bash|sh -c "<cmd>"`, or `--command <cmd>`):

- **Approved Dev Tools**: `just`, `ninja`, `meson`, `node`, `openscad`, `clang-format`, `clang-tidy`, `pkg-config`, `run-clang-tidy`, and local build artifacts matching `./build*/*`.
- **Host Protection**: Running native build tools directly on the host (outside `nix develop`) prompts for interactive confirmation, except for explicitly pre-approved safe `just` recipes (`just --list`, `just check`, `just eval`, `just format`, plus `env -C` / `just -d ... -f ...` scoped to trusted directories) and sandboxed runners (`safe-npm`, `safe-npx`, `safe-python`).
- **Dangerous Commands Guarded**: Any destructive command (`sudo`, `rm`, shell redirections, or unvetted utilities) returns a hook denial or prompts for permission, even when wrapped within `nix develop`. Bare `nix develop` invocations without inner commands also prompt for confirmation (`"ask"`).
- **System & Desktop Inspection**: Read-only `systemctl` (`status`/`is-active`, system and `--user`), `journalctl`, `hyprctl`, and `noctalia` queries are pre-approved for diagnostics.

### 10. Automatic Per-Directory Devshells (`direnv` + `nix-direnv`)

Per-project and playground flake environments load automatically on `cd` via `home/cli/direnv.nix`:

- **Fish Integration**: `programs.direnv.enableFishIntegration = true` hooks directory changes in Fish, loading `.envrc` environments into the active shell and unloading them when leaving the directory. A `lib.mkOrder 2000` override in `programs.fish.interactiveShellInit` stubs out `__direnv_update_fish_complete_path` as a no-op after `direnv hook fish | source` so `direnv >= 2.38.1` does not mutate `$fish_complete_path` on devShell entry/exit and invalidate Fish's autoloaded tab completions.
- **Persistent Caching (`nix-direnv`)**: `programs.direnv.nix-direnv.enable = true` caches evaluated flake environments under `.direnv/` for instant subsequent loads and registers GC roots so `nix-collect-garbage` preserves project toolchains.
- **Trusted Prefixes**: `config.whitelist.prefix` auto-trusts `.envrc` files under `~/Projects/3d`, `~/Projects/flake-templates`, `~/Projects/homelab-docs`, `~/Projects/homelab-stacks`, `~/Projects/nix-docs`, and `~/Projects/playground` without requiring `direnv allow`, while untrusted directories elsewhere still prompt for approval.
- **Relaxed Slow-Load Warning**: `config.global.warn_timeout = "30s"` raises direnv's default 5-second `"is taking a while to execute"` warning threshold to accommodate cold flake devShell fetches/evaluations while still alerting on genuinely stuck hooks.
- **Usage**: Add `use flake` (or `use flake ..#<shell>`) to a project's `.envrc` and trust it once with `direnv allow` (when outside whitelisted prefixes).

### 11. Opt-In Stylix Theming & Native Theme Overrides

Stylix is configured globally with `stylix.autoEnable = false` (`modules/profiles/workstation/stylix.nix`), so user applications only follow Stylix when explicitly opted in (`gtk`, `kde`, and `qt` in `home/theme/default.nix`, plus per-app targets such as `btop`, `fzf`, `lazygit`, `yazi`, `zed`, and `zen-browser`).

Applications that do not opt into Stylix manage their own built-in, native, or custom themes instead—typically where Stylix's generic Base16 templates are a poor fit compared to an app's own theme support:

- **`bat` (`home/cli/bat.nix`)**: Leaves `stylix.targets.bat` disabled and uses `bat`'s built-in `Catppuccin Mocha` syntax theme directly via `programs.bat.config.theme = lib.mkForce "Catppuccin Mocha"`.
- **Other self-themed apps**: Tools such as `nixvim` (`home/editors/nixvim/ui.nix`), `fish` (`home/shell/fish.nix`), `kitty` (`config/kitty/`), and `vesktop` (`home/social/vesktop.nix`) similarly configure their own native or custom themes rather than following Stylix.

---

## Noctalia Idle Management

Idle timeouts and power states are managed natively by Noctalia (`home/desktop/noctalia.nix`) using the Wayland `ext_idle_notifier_v1` protocol, consolidating idle handling without requiring external daemons like `hypridle`.

### Desktop vs. Laptop Idle Profiles

To accommodate living-room HTPC and desktop workstation environments where aggressive power saving is disruptive, `home/desktop/noctalia.nix` adjusts idle behaviors based on host type (`is_desktop`):

- **Laptops (`framework16`, and default fallback for unlisted hosts):** Enables backlight dim (150s), screen lock (300s), DPMS screen-off (330s), keyboard backlight off (330s on `framework16`), and `suspend-then-hibernate` (600s on `framework16`).
- **Desktops / HTPCs (`mini-pc-k8`):** Omits backlight dim and DPMS screen-off, and extends the screen lock timeout to 15 minutes (`900` seconds).

### Timeline & Behaviors

| Laptop             | Desktop           | Target / Action                 | Behavior Name            | Description                                                                                                          |
| :----------------- | :---------------- | :------------------------------ | :----------------------- | :------------------------------------------------------------------------------------------------------------------- |
| **2.5 min** (150s) | _Omitted_         | Backlight Dim                   | `dim`                    | Reduces laptop backlight brightness to 5% (`brightnessctl -s set 5%`, restoring via `brightnessctl -r` on activity). |
| **5 min** (300s)   | **15 min** (900s) | Screen Lock                     | `lock`                   | Triggers Noctalia's built-in session lock.                                                                           |
| **5.5 min** (330s) | _Omitted_         | Screen Off                      | `screen-off`             | Powers down displays via Wayland DPMS on laptops; omitted on desktops/HTPCs to prevent TV standby.                   |
| **5.5 min** (330s) | _N/A_             | Keyboard Light _(Framework 16)_ | `kb-backlight`           | Turns off keyboard backlight (`kb-light-manager off 32ac 0012`); restores on activity.                               |
| **10 min** (600s)  | _N/A_             | Suspend _(Framework 16)_        | `suspend-then-hibernate` | Executes `systemctl suspend-then-hibernate`.                                                                         |

> [!NOTE]
> Sleep and lid-close events are monitored directly via `systemd-logind` (`PrepareForSleep` delay inhibitors), ensuring the screen is locked before the system suspends regardless of idle status.

---

## Noctalia Navigation Keybind Overrides

Noctalia includes built-in keyboard navigation shortcuts for panel surfaces (such as Settings and Control Center). By default, `keybinds.tab_next` is bound to `Tab` and `keybinds.tab_previous` is bound to `Shift+ISO_Left_Tab`, which cycle focus between the sidebar navigation and active content pane.

### Unbinding Behavior & Unassigned F24 Chords

Setting `keybinds.tab_next` or `keybinds.tab_previous` to an empty list (`[ ]`) in `programs.noctalia.settings` causes Noctalia's configuration parser to treat the key list as unset and fall back to its hardcoded defaults. Noctalia's chord parser also rejects empty or non-chord values like `""` or `"none"`.

To effectively disable these default navigation shortcuts without triggering parsing errors or default fallbacks, `home/desktop/noctalia.nix` remaps them to unassigned function key chords:

```nix
keybinds = {
  tab_next = [ "F24" ];
  tab_previous = [ "Shift+F24" ];
  category_next = [ "Ctrl+F24" ];
  category_previous = [ "Ctrl+Shift+F24" ];
};
```

---

## Noctalia Multi-Repo Sync Indicator

A declarative local Noctalia Luau plugin (`local/git_sync`, authored in `home/desktop/noctalia-plugins/git_sync/` and installed to `~/.local/share/noctalia/plugins/git_sync/` via `xdg.dataFile`) monitors configured Git repositories for remote branch updates:

- **Configurable Settings**: Exposes `repos` (`string_map`, empty by default), `update_commands` (`string_map`, optional per-repo update commands), default `remote`/`branch` with optional per-repo `remotes`/`branches` (`string_map`) overrides, and `interval_seconds` under **Settings → Plugins → Git Sync** and `plugin_settings."local/git_sync"` in `home/desktop/noctalia.nix`.
- **Polling**: Inspects `HEAD` branch/commit state (`symbolic-ref --quiet --short HEAD` and `rev-parse --verify --quiet HEAD`), resolves the tracked branch (`refs/heads/<branch>`, falling back to `refs/remotes/<remote>/HEAD` when no per-repo `branches` override is configured), and compares against `git ls-remote <remote> -h refs/heads/<branch>` asynchronously (`noctalia.runAsync`) on the configured interval (`3600s` default) while queuing concurrent refresh requests. When hashes differ, runs hook-disabled `git fetch --no-tags <remote> <branch>` without touching the working tree or local branches, suppresses false positives when the local tracked branch is ahead or when a checked-out non-tracked branch / detached `HEAD` already contains the remote changes (via commit match, identical tree `HEAD^{tree}`, or `--cherry-pick --right-only --no-merges HEAD...FETCH_HEAD` patch equivalence), and collects up to 3 incoming commit subjects.
- **Bar Placement & Dropdown Panel**: Positioned between `clipboard` and `notifications` inside `group:utilities`. Stays hidden when all repositories are synced or dismissed, displays a `refresh` glyph and active out-of-sync count (plus checked-out branch / detached `HEAD` notes in the tooltip) when behind, and opens a floating panel (`local/git_sync:panel`, `525 × 520` near click, matching Control Center) showing all tracked repositories, honest status labels for unborn or missing-branch repos, checked-out branch / detached `HEAD` lines when off the tracked branch, behind counts, incoming commit previews, per-repo **Update** and dismiss (`close`) buttons (running custom `update_commands` such as `uwsm app -- tui-wrap update-system` for `nix-config`, or branch-safe `git pull --ff-only` / dual-refspec `git fetch --no-tags <remote> refs/heads/<branch>:refs/heads/<branch> +refs/heads/<branch>:refs/remotes/<remote>/<branch>` for other repos), plus header **Clear** and **Update All** buttons.
- **Commit-Keyed Dismissal**: Dismissing a repository (or clicking **Clear**) persists its current remote commit hash to `dismissed.json` in `noctalia.pluginDataDir()`, hiding the bar indicator across hourly polls and Noctalia restarts until a newer remote commit arrives or the repository is updated locally.
- **IPC Control**: `rebuild`, `update-system`, and `update-wallpaper` discover active Noctalia Wayland IPC sockets (`noctalia-<WAYLAND_DISPLAY>.sock`) in `/run/user/$UID` and dispatch `noctalia msg plugin local/git_sync:git_sync all refresh` reliably even under `sudo` or after `update-system` restores the starting branch, clearing `nix-config` immediately; `clear` and `reset` events also dismiss or restore all active updates from CLI.
