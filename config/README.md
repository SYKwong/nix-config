# Application Configurations (`config/`)

This directory contains raw, non-Nix configuration files (Lua, Conf, TOML, INI, JSON, YAML, Python, and Kitty `.session` files). Most files are symlinked directly to `~/.config/` out-of-store via [`home/misc/dotfile.nix`](../home/misc/dotfile.nix), while mutable templates like `dolphinstaterc` are seeded by `post-install`.

---

## Out-of-Store Symlinks

Standard NixOS / Home Manager configurations bake dotfiles directly into `/nix/store/` as read-only files. Modifying a setting would require running `nrs` (`rebuild`) and waiting for evaluation.

By using `config.lib.file.mkOutOfStoreSymlink` in [`home/misc/dotfile.nix`](../home/misc/dotfile.nix), these files point directly back to this repository directory (`./config/...`).

### Advantages:

1. **Instant Feedback:** You can edit a keybinding or color scheme and reload the application immediately (e.g. `hyprctl reload` or Kitty `Ctrl + Shift + F5`) without rebuilding NixOS.
2. **Version Controlled:** All dotfiles remain tracked by git inside this repository.

---

## Managed Configurations

| Directory          | Target Destination                                                                         | Description                                                                                                                                                         |
| :----------------- | :----------------------------------------------------------------------------------------- | :------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| **`hypr/`**        | `~/.config/hypr`                                                                           | Hyprland Lua config (keybinds, window/layer rules, animations, `scrolloverview`, scrolling/master toggle, CWD-aware Kitty launcher, and gitignored `noctalia.lua`). |
| **`kitty/`**       | `~/.config/kitty`                                                                          | Kitty terminal config, Catppuccin theme, `focus_watcher.py` (inactive pane dimming), and `.session` blueprints (`two-pane.session`, `three-pane.session`).          |
| **`foot/`**        | `~/.config/foot`                                                                           | Minimal Foot terminal configuration used by `foot --server` / `footclient` for floating TUI wrappers (`tui-wrap`).                                                  |
| **`starship/`**    | `~/.config/starship.toml`                                                                  | Starship cross-shell prompt theme and format settings.                                                                                                              |
| **`kde/dolphin/`** | `~/.config/dolphinrc`, `~/.config/kservicemenurc` _(plus `~/.local/state/dolphinstaterc`)_ | KDE Dolphin preferences and context menus (`dolphinstaterc` is a mutable template seeded once to `~/.local/state/` by `post-install`, not symlinked).               |
| **`feishin/`**     | `~/.config/feishin/config.json`                                                            | Feishin desktop music player preferences and lyrics sources.                                                                                                        |
| **`qimgv/`**       | `~/.config/qimgv/qimgv.conf`                                                               | Fast image viewer settings and keyboard bindings.                                                                                                                   |
| **`glow/`**        | `~/.config/glow`                                                                           | CLI Markdown viewer theme and pager settings.                                                                                                                       |

---

## Live Reload Cheatsheet

Because files are symlinked out-of-store directly to the working repository, edits take effect without rebuilding NixOS:

| Application       | Config Path           | Live Reload Method                                                                                                                  |
| :---------------- | :-------------------- | :---------------------------------------------------------------------------------------------------------------------------------- |
| **Hyprland**      | `config/hypr/`        | `hyprctl reload`                                                                                                                    |
| **Kitty**         | `config/kitty/`       | `Ctrl + Shift + F5` for `kitty.conf`/themes; new Kitty instance for `focus_watcher.py` or `.session` files                          |
| **Foot**          | `config/foot/`        | Restart `foot --server` (`pkill foot && uwsm-app -- foot --server &`); relaunching `tui-wrap` (`footclient`) does not reload config |
| **Starship**      | `config/starship/`    | Instant (reflected on next terminal prompt)                                                                                         |
| **Dolphin / KDE** | `config/kde/dolphin/` | `systemctl --user try-restart plasma-dolphin.service` (`dolphinstaterc` is copied, not symlinked — copy manually if editing)        |
| **Feishin**       | `config/feishin/`     | Fully quit from the system tray (`window_exit_to_tray = true`) and relaunch                                                         |
| **Qimgv / Glow**  | `config/<app>/`       | Close and restart application                                                                                                       |

---

## Adding a New Out-of-Store Dotfile

1. Create the configuration file or folder in `./config/<app>/`.
2. Register the mapping in [`home/misc/dotfile.nix`](../home/misc/dotfile.nix) under `files` (key relative to `~/.config/`, value relative to `config/`):
   ```nix
   files = {
     "my-app/config.conf" = "my-app/config.conf";
   };
   ```
3. Run `nrs` once to establish the initial symlink in `~/.config/`.

---

## Documentation

For full details on live reloading, out-of-store symlink mechanics, and application-specific settings, refer to the online guide:

📖 **[Out-of-Store Dotfiles Documentation](https://nix.kyle-kwong.com/nix-config/dotfiles/)**
