# Shared System Configuration Helpers (`modules/config/`)

This directory contains pure Nix helper functions shared across multiple NixOS modules and profiles. These files are **not** standalone NixOS modules — invoke them directly via Nix `import` (do not add them to `imports` or `extraModules`):

```nix
let
  networkshareConfig = import ../../config/networkshare-config.nix { inherit lib username; };
in
```

---

## File Map

| File                                                   | Exports & Purpose                                                                                                                                                                                                                                                                                                |
| :----------------------------------------------------- | :--------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| [`networkshare-config.nix`](./networkshare-config.nix) | Returns `{ shares, mkFileSystems, tmpfilesRules }` for TrueNAS NFSv4.2 (`nconnect=4`) mounts (`/mnt/nas`, `/mnt/media`, `/mnt/images`) and `ai` SMB3 ComfyUI mounts (`/mnt/comfyui/models`, `/mnt/comfyui/output`) consumed by `modules/profiles/workstation/desktop` and `modules/profiles/workstation/laptop`. |

> [!NOTE]
> `nconnect=4` is a client-side Linux NFS option that opens 4 parallel TCP sessions shared across mounts to the same server; it improves concurrent throughput and prevents head-of-line blocking only when the NFS server handles concurrent connections efficiently (such as TrueNAS's multi-threaded `knfsd`).

---

## Documentation

For system architecture and module organization, refer to the online guide:

📖 **[NixOS System Modules Documentation](https://nix.kyle-kwong.com/nix-config/modules/)**
