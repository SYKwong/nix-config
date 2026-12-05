# Custom Cursor Themes (`cursors/`)

This directory stores custom X11 (XCursor) theme assets packaged declaratively into the system closure via Stylix in [`modules/core/stylix.nix`](../modules/core/stylix.nix).

---

## Bundled Themes

| Directory                          | Theme Name     | Source                                  | Author                                                                                                                        | Size (Stylix)                              |
| :--------------------------------- | :------------- | :-------------------------------------- | :---------------------------------------------------------------------------------------------------------------------------- | :----------------------------------------- |
| [`isekaijoucho/`](./isekaijoucho/) | `Isekaijoucho` | [Ko-fi](https://ko-fi.com/s/46c5a34fd5) | 乱涂乱画ben ([Bilibili](https://space.bilibili.com/4341403) • [X](https://x.com/ben404yg) • [VGen](https://vgen.co/ben404yg)) | `48` (native 24/32/48/64/96/128 px frames) |

### `isekaijoucho/` Notes

- **Origin & Terms:** Downloaded from [Ko-fi](https://ko-fi.com/s/46c5a34fd5) (Simple Cursor Maker Linux export). Free from the creator; reselling or re-sharing under a different name is prohibited.
- **Deduplication:** The original archive duplicated 15 unique 8-frame animated XCursor binaries across 43 files (~45 MB). In this repository, byte-identical duplicates are stored as 28 relative symlinks pointing to the 15 canonical files (~16 MB), and `index.theme` is normalized to Unix LF line endings (`Inherits=Adwaita`).
- **Build-Time Aliases:** [`modules/core/stylix.nix`](../modules/core/stylix.nix) adds compatibility symlinks inside the Nix derivation for Hyprland window edges/corners, Qt/KDE, GTK, and legacy XCursor MD5 names so applications resolve native theme cursors instead of falling back to `Adwaita`.

---

## Documentation

For system-level theming and module organization, refer to the online guide:

📖 **[NixOS System Modules Documentation](https://nix.kyle-kwong.com/nix-config/modules/)**
