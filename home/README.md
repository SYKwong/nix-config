# Home Manager User Configuration (`home/`)

This directory contains pure **Home Manager** user-space configurations. Everything defined here operates within the user environment (`programs.*`, `home.*`, `xdg.*`) and is imported automatically across all hosts via [`modules/home-manager/default.nix`](../modules/home-manager/default.nix).

---

## Directory Taxonomy

| Category        | Description                                                                                                                              |
| :-------------- | :--------------------------------------------------------------------------------------------------------------------------------------- |
| **`ai/`**       | AI agent tooling (Antigravity CLI, Antigravity Hub).                                                                                     |
| **`core/`**     | Baseline user environment configuration (`xdg.userDirs`, default folder structures).                                                     |
| **`cli/`**      | Terminal utilities and CLI tools (`atuin`, `bat`, `btop`, `direnv`, `eza`, `fastfetch`, `fzf`, `git`, `yazi`, `yt-dlp`, `zoxide`).       |
| **`desktop/`**  | Noctalia desktop shell (status bar, OSD, lockscreen, runner, idle management, `git_sync` plugin).                                        |
| **`browsers/`** | Web browsers (Zen Browser, Helium).                                                                                                      |
| **`editors/`**  | Text editors, primarily NixVim (declarative Neovim configuration) and Zed.                                                               |
| **`media/`**    | Media players and desktop streaming clients (`feishin`, `mpv`, `jellyfin-desktop`).                                                      |
| **`shell/`**    | Fish shell functions/theme/history merge, Starship prompt (`fish.nix`), and shell aliases (`alias.nix`).                                 |
| **`social/`**   | Messaging and social clients (`vesktop`).                                                                                                |
| **`theme/`**    | GTK dark-mode defaults and opt-in Stylix user targets (`gtk`, `kde`, `qt`).                                                              |
| **`misc/`**     | System glue: out-of-store dotfiles (`dotfile.nix`), custom/hidden `.desktop` entries, and KDE Sycoca invalidation (`desktop-cache.nix`). |

---

## Key Conventions

### 1. User Scope Purity

Files in this directory operate strictly within user space (`home.packages`, `programs.*`, Home Manager's `services.*`, and `systemd.user.services`). System-wide drivers, kernel options, and root services belong in [`modules/`](../modules). Apply user changes via `nrs` (the `rebuild` wrapper).

### 2. Live Out-of-Store Dotfiles

Fast-iterating configuration files (such as Hyprland Lua scripts, Kitty, and Foot configurations) are **not** baked into the read-only Nix store. Instead, they reside in [`config/`](../config) and are symlinked out-of-store via [`home/misc/dotfile.nix`](./misc/dotfile.nix). This allows making live edits and reloading applications instantly without rebuilding NixOS.

### 3. Desktop Entries

Custom desktop launchers and rules for hiding unwanted third-party app shortcuts are managed in [`home/misc/`](./misc). See [`home/misc/README.md`](./misc/README.md) for documentation on the two-tier hiding mechanism.

### 4. Host-Specific User Extensions

All machines import this common [`home/`](./) directory directly via [`modules/home-manager/default.nix`](../modules/home-manager/default.nix). If a machine requires user packages or settings unique to that host, place them in `hosts/<hostname>/home/` (with a `default.nix`), which is automatically imported if it exists.

### 5. Idle Management & Shell Navigation

Idle timeouts and power states are managed natively by Noctalia ([`home/desktop/noctalia.nix`](./desktop/noctalia.nix)) using the Wayland `ext_idle_notifier_v1` protocol, tailored for laptops vs. desktops/HTPCs:

- **Laptop (`framework16`)**: 2.5 min screen dim (`brightnessctl -s set 5%`) → 5 min lock → 5.5 min screen off (DPMS) & keyboard backlight off (`kb-backlight`) → 10 min suspend (`suspend-then-hibernate`).
- **Desktop (`mini-pc-k8`)**: 15 min lock (backlight dim and DPMS screen-off omitted on desktops/TVs).
- **Navigation Keybinds**: Built-in panel `Tab` / `Shift+Tab` (`tab_next` / `tab_previous`) and category (`category_next` / `category_previous`) shortcuts are mapped to unreachable `F24` / `Shift+F24` / `Ctrl+F24` / `Ctrl+Shift+F24` chords to disable default surface navigation overrides.

### 6. Opt-In Stylix Theming

Stylix runs with `autoEnable = false` globally (`modules/core/stylix.nix`), so user targets are enabled explicitly per module. Apps left outside Stylix manage their own built-in, native, or custom themes instead (for example, `bat` in [`home/cli/bat.nix`](./cli/bat.nix) uses its built-in `Catppuccin Mocha` theme rather than `stylix.targets.bat`, alongside self-themed apps such as `nixvim`, `fish`, `kitty`, and `vesktop`).

---

## Developer Quick Reference

### 1. Adding a New CLI Utility or App

- Create a dedicated module in `home/cli/<tool>.nix` and import it from [`home/cli/default.nix`](./cli/default.nix).
- For GUI or desktop apps, check the appropriate category (`ai/`, `browsers/`, `editors/`, `media/`, `social/`).

### 2. Modifying Shell Aliases & Functions

- Interactive shell aliases (`home.shellAliases`, e.g. `nrs`) are declared in [`home/shell/alias.nix`](./shell/alias.nix), with tool-specific aliases in [`home/cli/bat.nix`](./cli/bat.nix) (`cat`) and [`home/cli/eza.nix`](./cli/eza.nix) (`ls`, `ll`, `la`, `lt`, `tree`).
- Fish functions live in [`home/shell/fish.nix`](./shell/fish.nix); Git aliases (e.g. `git lazy`) live in [`home/cli/git.nix`](./cli/git.nix).

### 3. Applying Changes

- Rebuild and activate user generation:
  ```bash
  nrs
  ```

---

## Documentation

For full details on declarative state merging, Atuin sync, Zen Browser pins/routing, Antigravity CLI/Hub permissions, direnv, and Noctalia (`idle`, keybinds, `git_sync`), refer to the online guide:

📖 **[Home Manager User Configuration](https://nix.kyle-kwong.com/nix-config/home-manager/)**
