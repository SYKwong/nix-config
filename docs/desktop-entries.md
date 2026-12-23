---
title: Managing Desktop Entries
description: Managing custom desktop application launchers and hiding unwanted shortcuts in Noctalia.
---

This guide explains how to manage custom desktop application launchers and how to hide unwanted shortcuts from application runners (such as Noctalia) via `home/misc/`.

---

## Architecture & Configuration Files

- **`add-desktop-entry.nix`**: Declares custom `.desktop` entries (such as the LINE web application wrapper, the `nordvpn-gui` XWayland override, and the `com.orcaslicer.OrcaSlicer` `%F` override so `file://` hyperlinks from Kitty/eza resolve to local paths).
- **`hide-desktop-entry.nix`**: Provides a two-tier mechanism to suppress unwanted application icons.
- **`desktop-cache.nix`**: Purges stale KDE Sycoca binary caches (`~/.cache/ksycoca6*`) and reloads the Dolphin background daemon on Home Manager activation.

---

## Two-Tier Hiding Mechanism

Different applications deploy `.desktop` files into different XDG system and user paths. To account for this, hiding is implemented in two tiers:

### Tier 1: `appsToHide` (Standard / Home Manager)

For standard NixOS system packages and Home Manager applications whose `.desktop` files live in `/run/current-system/sw/share/applications/` or `/etc/profiles/per-user/$USER/share/applications/`.

With `home-manager.useUserPackages = true`, adding an entry name to `appsToHide` generates a shadow `.desktop` entry in `/etc/profiles/per-user/$USER/share/applications/` with `OnlyShowIn = "X-None;"` via `xdg.desktopEntries`. Using `OnlyShowIn = "X-None;"` (instead of `Hidden=true`) hides the icon from desktop launchers like Noctalia while keeping the entry eligible as a MIME file handler:

```nix
appsToHide = [
  "btop"
  "mpv"
  "qimgv"
  "foot"
  # ...
];
```

> [!IMPORTANT]
> **Preserving MIME Handlers**: Because `xdg.desktopEntries` replaces the shadowed `.desktop` file with a minimal stub (`exec = name;`, no `MimeType=`), hiding an application registered as a default handler in `modules/profiles/workstation/xdg.nix` breaks file opening in file managers (Luciole/Dolphin) and `xdg-open` unless you preserve its fields. `home/misc/hide-desktop-entry.nix` uses `lib.optionalAttrs` blocks for `nvim`, `qimgv`, `mpv`, and `org.kde.ark` to retain their `exec` (`%F`/`%U`), `terminal = true`, and `mimeType` definitions.

### Tier 2: `annoyingApps` (Forced User-Level Override)

Some external runtimes (such as Steam shortcuts or local installs) write `.desktop` files directly into `~/.local/share/applications/`. Because XDG precedence is `~/.local/share/applications/` > `/etc/profiles/per-user/$USER/share/applications/` (Tier 1) > `/run/current-system/sw/share/applications/`, Tier 1 shadowing cannot override files written directly to `~/.local/share/applications/`.

For these stubborn entries, add the identifier (without `.desktop`) to `annoyingApps` (currently empty by default). It uses Home Manager's `home.file` with `force = true` to overwrite `~/.local/share/applications/<name>.desktop` with `NoDisplay=true` and `Hidden=true`:

```nix
annoyingApps = [
  # e.g. "steam-game-shortcut"
];
```

---

## Finding Desktop Entry Names

Desktop entries often use Reverse-DNS names that differ from their binary name or friendly title (e.g., Ark is `org.kde.ark.desktop`, Fcitx5 is `org.fcitx.Fcitx5.desktop`, Noctalia is `dev.noctalia.Noctalia.desktop`).

### Method 1: Search by Filename

Search across the system profile, Home Manager profile, and local directories simultaneously:

```bash
find /run/current-system/sw/share/applications \
     /etc/profiles/per-user/$USER/share/applications \
     ~/.local/share/applications \
     -name "*<app-name>*.desktop" 2>/dev/null
```

Or query specific directories:

1. **System packages (`environment.systemPackages`)**:
   ```bash
   ls /run/current-system/sw/share/applications | grep -i <app-name>
   ```
2. **Home Manager packages (`home.packages`)**:
   ```bash
   ls /etc/profiles/per-user/$USER/share/applications | grep -i <app-name>
   ```
3. **User-level runtimes (Steam shortcuts, local installs)**:
   ```bash
   ls ~/.local/share/applications | grep -i <app-name>
   ```

### Method 2: Search by Launcher Display Title

If you only know the friendly name displayed in your launcher (e.g. "Ark" or "Fcitx 5"), search for the `Name=` field inside all `.desktop` files:

```bash
grep -rn -i "^Name=<Display Name>" \
  /run/current-system/sw/share/applications \
  /etc/profiles/per-user/$USER/share/applications \
  ~/.local/share/applications 2>/dev/null
```

### Applying the Entry Name

Take the matched filename **excluding `.desktop`**:

- `/etc/profiles/per-user/$USER/share/applications/dev.noctalia.Noctalia.desktop` → `"dev.noctalia.Noctalia"`
- `/run/current-system/sw/share/applications/org.kde.ark.desktop` → `"org.kde.ark"`

Add that exact string to `appsToHide` in `home/misc/hide-desktop-entry.nix`, or to `annoyingApps` if it persists.

---

## KDE Sycoca & Dolphin Cache Invalidation

KDE applications (such as Dolphin) do not scan raw `.desktop` files on every file click. Instead, they query **KSycoca** (KDE System Configuration Cache, version 6), which maintains pre-indexed binary files under `~/.cache/ksycoca6_<locale>_<hash>=` for rapid constant-time O(1) MIME handler and service menu lookup.

### The NixOS Timestamp Invalidation Trap

Under traditional FHS Linux distributions, KSycoca detects when `.desktop` files are added or modified by checking directory modification times (`mtime`) on `/usr/share/applications/`.

On NixOS, all paths in `/nix/store` and `/etc/profiles/` have their timestamps fixed to the Unix epoch + 1s (`1970-01-01 00:00:01 UTC`) for build reproducibility. Because directory `mtime` never changes, KSycoca's automatic cache validation check (`TimestampChecker::checkDirectoriesTimestamps`) never detects changes across NixOS or Home Manager profile switches. Additionally, Dolphin's persistent background daemon (`plasma-dolphin.service` / `dolphin --daemon`) holds existing cache files memory-mapped indefinitely.

### Automated Activation Hook

`home/misc/desktop-cache.nix` registers an automated Home Manager activation hook (`home.activation.pruneKsycoca`) executed after `writeBoundary`:

1. **Purges Stale Binary Caches**: Removes all `~/.cache/ksycoca6*` cache files whenever generations switch.
2. **Reloads Dolphin Daemon**: Executes `systemctl --user try-restart plasma-dolphin.service`, ensuring running file manager daemon instances re-index available handlers immediately.
3. **In-Process Rebuild**: The next time Dolphin or any KDE application requests file handlers, KSycoca discovers the cache is missing and reconstructs a fresh database directly against the new generation's profile.

---

## Application Icons

Custom application icons are centralized under the top-level `icons/` directory:

- `icons/Line.png`: Launcher icon for the LINE Helium Browser extension app shortcut (`home/misc/add-desktop-entry.nix`).
- `icons/protontricks.svg`: Scalable SVG icon for Protontricks (`modules/gaming/steam.nix`), automatically resized into standard hicolor icon themes (16×16 to 256×256) during package build.

_Note: `icons/protontricks.svg` uses the Wine icon from the KDE Breeze Icons theme, licensed under [LGPL-3.0-or-later](https://invent.kde.org/frameworks/breeze-icons/-/blob/master/COPYING-ICONS) by the KDE Community._
