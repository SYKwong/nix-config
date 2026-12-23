# Desktop Entries & User Glue (`home/misc/`)

Quick reference for declaring custom `.desktop` launchers, hiding unwanted application shortcuts from Noctalia, invalidating KDE Sycoca caches, and symlinking out-of-store dotfiles.

---

## Directory Taxonomy

| File                                                 | Description                                                                                                                       |
| :--------------------------------------------------- | :-------------------------------------------------------------------------------------------------------------------------------- |
| [`default.nix`](./default.nix)                       | Imports all `home/misc/` submodules.                                                                                              |
| [`add-desktop-entry.nix`](./add-desktop-entry.nix)   | Declares custom `.desktop` entries (LINE Helium web app shortcut, NordVPN XWayland override, OrcaSlicer `%F` file-path override). |
| [`hide-desktop-entry.nix`](./hide-desktop-entry.nix) | Hides unwanted desktop entries via standard shadowing (`appsToHide`) or forced local overrides (`annoyingApps`).                  |
| [`desktop-cache.nix`](./desktop-cache.nix)           | Activation hook (`pruneKsycoca`) that purges `~/.cache/ksycoca6*` and runs `try-restart` on `plasma-dolphin.service`.             |
| [`dotfile.nix`](./dotfile.nix)                       | Out-of-store `~/.config/` symlink declarations (`mkOutOfStoreSymlink`; see [`config/README.md`](../../config/README.md)).         |

---

## Hiding Entries (`hide-desktop-entry.nix`)

1. **`appsToHide` (Standard NixOS / Home Manager packages)**:
   Generates a shadow entry in `/etc/profiles/per-user/$USER/share/applications/` with `OnlyShowIn = "X-None;"` via `xdg.desktopEntries`:
   ```nix
   appsToHide = [ "btop" "mpv" "qimgv" "foot" ];
   ```
   > [!IMPORTANT]
   > Shadow entries replace the upstream `.desktop` file with a minimal stub (`exec = name;`, no `MimeType=`). When hiding default file handlers (such as `nvim`, `qimgv`, `mpv`, or `org.kde.ark`), preserve their `exec`, `terminal`, and `mimeType` via `lib.optionalAttrs` so file managers (Luciole/Dolphin) and `xdg-open` keep working.
2. **`annoyingApps` (Stubborn user-level entries in `~/.local/share/applications/`)**:
   Overwrites `~/.local/share/applications/<name>.desktop` with `NoDisplay=true` and `Hidden=true` via `home.file` (`force = true`) (currently empty by default):
   ```nix
   annoyingApps = [
     # e.g. "steam-game-shortcut"
   ];
   ```

---

## Quick Lookup Commands

```bash
# Find .desktop files by filename across system, user profile, and local paths:
find /run/current-system/sw/share/applications \
     /etc/profiles/per-user/$USER/share/applications \
     ~/.local/share/applications \
     -name "*<app-name>*.desktop" 2>/dev/null

# Find .desktop files by launcher display title (Name=):
grep -rn -i "^Name=<Display Name>" \
  /run/current-system/sw/share/applications \
  /etc/profiles/per-user/$USER/share/applications \
  ~/.local/share/applications 2>/dev/null
```

Use the matched filename **without `.desktop`** (e.g. `org.kde.ark.desktop` → `"org.kde.ark"`).

---

## Documentation

For architectural details on the two-tier XDG shadowing priority, KSycoca `1970-01-01` timestamp invalidation, and custom icon theming, refer to the online guide:

📖 **[Managing Desktop Entries Documentation](https://nix.kyle-kwong.com/nix-config/desktop-entries/)**
