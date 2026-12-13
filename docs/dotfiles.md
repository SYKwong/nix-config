---
title: Out-of-Store Dotfiles
description: Fast-iterating dotfile workflow with live out-of-store symlinks into ~/.config/ without rebuilds.
---

The `config/` directory contains raw, non-Nix configuration files (Lua, Conf, TOML, INI, JSON, YAML, Python, and Kitty `.session` files). Most files are symlinked directly to `~/.config/` out-of-store via `home/misc/dotfile.nix`, while mutable templates like `dolphinstaterc` are seeded to `~/.local/state/` by `post-install`.

---

## The Out-of-Store Symlink Philosophy

Standard NixOS and Home Manager setups bake configuration files directly into `/nix/store/` as read-only symlinks. While deterministic, this creates significant friction: modifying a single keybinding, prompt style, or color scheme requires running `nrs` (`rebuild`) and waiting for full flake evaluation.

By utilizing Home Manager's `config.lib.file.mkOutOfStoreSymlink`, these files point directly to the live repository working tree (`~/nix-config/config/...`).

### Key Advantages:

1. **Instant Feedback:** You can edit a keybinding, window rule, or palette and reload the application immediately (e.g. `hyprctl reload` or Kitty `Ctrl + Shift + F5`) without rebuilding NixOS.
2. **Version Controlled:** All dotfiles remain tracked by git inside this repository.
3. **No Drift:** Changes made in the live configuration are already in your local git tree, ready to be committed with `git lazy`.

---

## Managed Configurations

| Application / Directory | Target Destination in `$HOME`                                                              | Description                                                                                                                                                                     |
| :---------------------- | :----------------------------------------------------------------------------------------- | :------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| **`hypr/`**             | `~/.config/hypr`                                                                           | Hyprland Lua config (keybindings, window/layer rules, animations, `scrolloverview` plugin, scrolling/master toggle, CWD-aware Kitty launcher, and gitignored `noctalia.lua`).   |
| **`kitty/`**            | `~/.config/kitty`                                                                          | Kitty terminal config (`allow_remote_control socket-only`), Catppuccin theme, `focus_watcher.py` (inactive pane dimming), and `.session` blueprints (`two-pane`, `three-pane`). |
| **`foot/`**             | `~/.config/foot`                                                                           | Minimal Foot terminal configuration used by `foot --server` / `footclient` for floating TUI wrappers (`tui-wrap`).                                                              |
| **`starship/`**         | `~/.config/starship.toml`                                                                  | Starship cross-shell prompt theme and format settings.                                                                                                                          |
| **`kde/dolphin/`**      | `~/.config/dolphinrc`, `~/.config/kservicemenurc` _(plus `~/.local/state/dolphinstaterc`)_ | KDE Dolphin preferences and context menus (`dolphinstaterc` is a mutable template seeded once to `~/.local/state/` by `post-install`, not symlinked).                           |
| **`feishin/`**          | `~/.config/feishin/config.json`                                                            | Feishin desktop music player preferences and lyrics sources.                                                                                                                    |
| **`qimgv/`**            | `~/.config/qimgv/qimgv.conf`                                                               | Fast image viewer preferences and keyboard bindings.                                                                                                                            |
| **`glow/`**             | `~/.config/glow`                                                                           | CLI Markdown viewer theme and pager settings.                                                                                                                                   |

---

## Live Reloading

Because symlinked dotfiles point directly into your working repository, most edits take effect without rebuilding NixOS:

| Application       | Config Path           | Live Reload Method                                                                                                                                                                  |
| :---------------- | :-------------------- | :---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **Hyprland**      | `config/hypr/`        | `hyprctl reload`                                                                                                                                                                    |
| **Kitty**         | `config/kitty/`       | `Ctrl + Shift + F5` reloads `kitty.conf` and themes in existing windows; edits to `focus_watcher.py` or `.session` files apply to newly launched Kitty instances.                   |
| **Foot**          | `config/foot/`        | Restart `foot --server` (`pkill foot && uwsm-app -- foot --server &`). Closing/relaunching `tui-wrap` (`footclient`) alone does not reload `foot.ini`.                              |
| **Starship**      | `config/starship/`    | Instant (reflected on the next shell prompt).                                                                                                                                       |
| **Dolphin / KDE** | `config/kde/dolphin/` | `systemctl --user try-restart plasma-dolphin.service` for `dolphinrc`/`kservicemenurc`. (`dolphinstaterc` is copied, not symlinked — copy manually to `~/.local/state/` if edited.) |
| **Feishin**       | `config/feishin/`     | Fully quit from the system tray and relaunch (`window_exit_to_tray = true`; editing `config.json` while hidden in the tray risks overwrite on exit).                                |
| **Qimgv / Glow**  | `config/<app>/`       | Close and relaunch application.                                                                                                                                                     |

---

## Adding a New Out-of-Store Dotfile

1. Create the configuration file or folder in `./config/<app>/`.
2. Register the mapping in `home/misc/dotfile.nix` under `files`, where the **key** is relative to `~/.config/` and the **value** is relative to `config/`:
   ```nix
   files = {
     "my-app/config.conf" = "my-app/config.conf";
   };
   ```
3. Run `nrs` once to establish the initial symlink in `~/.config/`.
4. Subsequent edits to `./config/my-app/config.conf` take effect immediately without rebuilding.

---

## Hyprland Window Rules & Media Rendering

### Selective Tab Opacity for Zen Browser (`config/hypr/hyprland/windowrule.lua`)

In Hyprland, global window decorations (`config/hypr/hyprland/looknfeel.lua`) enforce an active opacity multiplier (`active_opacity = 0.95`) and single-pass dual-kawase blur. While this provides a clean frosted-glass aesthetic for terminal buffers and code editors, it degrades in-tab video playback by allowing desktop wallpaper patterns and underlying windows to bleed into the video frame, crushing black levels.

#### The Architectural Difference: Gecko vs. Chromium

- **Chromium / Helium (`--ozone-platform-hint=auto`)**: Promotes video players into independent Wayland subsurfaces (`wl_subsurface`). Video quads remain 100% opaque regardless of the compositor's window-level alpha multiplier.
- **Gecko / Zen Browser (`WebRender`)**: Flattens the entire web page, DOM overlays, and `<video>` tags into a single unified top-level `wl_surface`. Hyprland applies the 0.95 alpha multiplier across the entire buffer indiscriminately, which previously forced users to fullscreen videos to trigger `fullscreen-force-opaque`.

#### The Declarative Helper (`make_browser_tab_opaque`)

Rather than forcing the entire browser permanently opaque—which sacrifices translucency during normal browsing—`config/hypr/hyprland/windowrule.lua` implements `make_browser_tab_opaque`:

```lua
local function make_browser_tab_opaque(title_keyword, browser_class)
	local target_browser_class <const> = browser_class or "zen-beta"

	hl.window_rule({
		name = "opaque-zen-tab-" .. string.lower(title_keyword),
		match = {
			class = target_browser_class,
			title = ".*" .. title_keyword .. " — Zen Browser.*",
		},
		opacity = 1.0,
		opaque = true,
	})
end

make_browser_tab_opaque("YouTube")
```

- **Scoped Title Regex**: Scopes title matching to `.*<Keyword> — Zen Browser.*` to prevent false positives from other desktop applications while matching both browse and video playback pages (e.g., `<Video Title> - YouTube — Zen Browser`).
- **Targeted Opacity Override**: Forces `opacity = 1.0` and `opaque = true` only when a targeted media tab is active, delivering true black levels and solid video in tiled/windowed mode.
- **Extensible Site Registration**: New media streaming services can be registered one by one:
  ```lua
  make_browser_tab_opaque("Twitch")
  make_browser_tab_opaque("Netflix")
  ```

### Forced Opacity & Blur Elimination for MPV (`config/hypr/hyprland/windowrule.lua`)

Hyprland executes dual-kawase blur passes across translucent or floating window boundaries by default. For video rendering in `mpv`, this introduces unnecessary compositor shader overhead and degrades video presentation. Following the same pattern as `fullscreen-force-opaque`, `config/hypr/hyprland/windowrule.lua` enforces solid opacity and drops the alpha channel across all `mpv` surfaces:

```lua
hl.window_rule({
	name = "mpv-force-opaque",
	match = { class = "^(mpv)$" },
	force_rgbx = true,
	opaque = true,
})
```

### Unobtrusive Dolphin Dialogs & File Progress (`config/hypr/hyprland/windowrule.lua`)

When running under a standalone Wayland compositor outside full KDE Plasma, KDE applications cannot delegate file operation progress to Plasma's `JobViewServer` DBus interface. As a result, Dolphin's archive extraction and file operations (e.g. `Extracting Files`, `Copying Files`, `Deleting Files`) spawn standalone progress dialogs under `org.kde.dolphin`, which Hyprland centers on the screen by default. Additionally, modal confirmation prompts (such as `Empty Trash`, `Delete Permanently`, and file properties) lack transient parent relationships and tile across the workspace by default.

To prevent progress popups from obstructing the screen center and file manager view, while ensuring confirmation prompts float centered as expected, `config/hypr/hyprland/windowrule.lua` defines dedicated rules for Dolphin:

```lua
hl.window_rule({
	name = "dolphin-progress-dialog",
	match = {
		class = "org.kde.dolphin",
		title = "^(Extracting|Compressing|Copying|Moving|Deleting|Emptying|Cleaning).*",
	},
	float = true,
	move = "(monitor_w-450) (monitor_h-210)",
	no_initial_focus = true,
})

hl.window_rule({
	name = "dolphin-confirmation-dialog",
	match = {
		class = "org.kde.dolphin",
		title = "^(Empty Trash|Delete|Move to Trash|Delete Permanently|Confirm|Warning|Error|Confirmation|Properties|Preferences|Create New|Overwrite).*",
	},
	float = true,
	center = true,
	dim_around = true,
})
```

### Opt-In `dim_around` for Floating Windows (`config/hypr/hyprland/windowrule.lua`)

Background dimming (`dim_around = true`) is opt-in rather than applied globally to all floating windows, since dimming the surrounding desktop works poorly for floating media viewers, TUIs, and compatibility tools.

- **`apply_centered_float` & `float_and_center`**: Both helpers center and size floating windows without enabling `dim_around` by default.
- **Opt-In Rules (`dim_around = true`)**: Enabled explicitly for modal dialogs and focused utility popups—`noctalia`, `zen-popups`, `vpn` (`Nordvpn-gui`), `hyprland-file-chooser` (`xdg-desktop-portal-gtk` and `dev.noctalia.luciole-chooser`), `dolphin-confirmation-dialog`, and secondary LINE popout windows (`float_and_center(..., { dim_around = true })`).
- **Un-Dimmed Floats**: Floating TUI wrappers (`tui-float.*`), media viewers (`qimgv`, `mpv`), `little-zen` (`class = "zen-beta"`, `initial_title = "^Little Zen$"` uses `float_full_height` on `window.open` for 50% width × full usable height below the bar/reserved area, excluded from Workspace 1 via `initial_title = "negative:^Little Zen$"`), Dolphin progress dialogs, Steam subwindows (`steam-subwindows`), and Wine/Proton tools (`gaming_float`) omit `dim_around`.
