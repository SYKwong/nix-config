# Shared System Configuration Helpers (`modules/config/`)

This directory contains pure Nix helper functions shared across multiple NixOS modules and profiles. These files are **not** standalone NixOS modules — invoke them directly via Nix `import` (do not add them to `imports` or `extraModules`):

```nix
let
  networkshareConfig = import ../../config/networkshare-config.nix { inherit config username; };
in
```

---

## File Map

| File                                                   | Exports & Purpose                                                                                                                                                                                                   |
| :----------------------------------------------------- | :------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| [`networkshare-config.nix`](./networkshare-config.nix) | Returns `{ cifsShare, nfsShare, shares, mkCifsFileSystem, mkNfsFileSystem, mkFileSystems }` for CIFS (`~/data`) and NFSv4 (`/mnt/nas`) mounts consumed by `modules/profiles/desktop` and `modules/profiles/laptop`. |

---

## Documentation

For system architecture and module organization, refer to the online guide:

📖 **[NixOS System Modules Documentation](https://nix.kyle-kwong.com/nix-config/modules/)**
