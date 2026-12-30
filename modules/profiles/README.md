# System Profiles (`modules/profiles/`)

This directory contains role and form-factor system profiles (`workstation` with nested `desktop`/`laptop`, and `proxmox-vm`). Profiles compose reusable NixOS system modules to define the high-level operating persona and hardware behavior of a machine.

---

## Profile Taxonomy

| Profile                                             | Target Form Factor / Platform                | Characteristics & Included Modules                                                                                                                                                                                                                                                                                                                                          |
| :-------------------------------------------------- | :------------------------------------------- | :-------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **[`workstation/`](./workstation)**                 | All desktop & laptop workstations            | Shared workstation baseline (`linuxPackages_latest`, Stylix, NetworkManager/Avahi, SSH client config & `knownHosts`, polkit/rtkit, keyring, Plymouth, udisks2, GVfs/XDG portals, Fish, fonts, `nh`/Git, workstation packages).                                                                                                                                              |
| **[`workstation/desktop/`](./workstation/desktop)** | Fixed workstations & HTPCs (`mini-pc-k8`)    | Defaults Wi-Fi off and Bluetooth power-on-boot on (`lib.mkDefault`, overridable per host), static NFSv4 NAS automounts (`/mnt/nas`, `/mnt/media`, `/mnt/images`).                                                                                                                                                                                                           |
| **[`workstation/laptop/`](./workstation/laptop)**   | Portable clamshell notebooks (`framework16`) | Lid/power-key `suspend-then-hibernate` (`30min` delay, docked lid ignored), on-demand NFSv4 mounts (`/mnt/nas`, `/mnt/media`, `/mnt/images`) via reachability oneshot/timer + non-blocking NetworkManager dispatcher (`check-nas-shares`), pre-sleep unmount / post-resume recheck (`nas-shares-sleep`), force+lazy unreachable unmount, and `wg-home` VPN lifecycle hooks. |
| **[`proxmox-vm/`](./proxmox-vm)**                   | Proxmox VE headless server VMs               | `qemu-guest-agent`, `systemd-networkd` (IPv4 DHCP by default, optional static IPv4 via `custom.proxmoxVm.network`), `ttyS0` serial console, VirtIO initrd drivers, `fstrim`, weekly Nix GC, passwordless wheel `sudo`, and shared UEFI `ext4` Disko layout (`/dev/sda`).                                                                                                    |

_(Note: [`adopt.sh`](../../adopt.sh) automatically removes `networkshare.nix` from `workstation/desktop` and `workstation/laptop` when adopting this repository.)_

---

## Directory Taxonomy

```text
modules/profiles/
├── workstation/
│   ├── default.nix             # Shared workstation baseline entrypoint
│   ├── ...                     # Stylix, NetworkManager/Avahi, SSH client, XDG, Fish, packages, etc.
│   ├── desktop/
│   │   ├── default.nix         # Desktop profile entrypoint
│   │   ├── networkshare.nix    # Static NFSv4 NAS automounts (/mnt/nas, /mnt/media, /mnt/images)
│   │   └── wireless-config.nix # Defaults Wi-Fi off and Bluetooth power-on-boot on (lib.mkDefault)
│   └── laptop/
│       ├── default.nix         # Laptop profile entrypoint
│       ├── networkshare.nix    # On-demand NFSv4 mounts (/mnt/nas, /mnt/media, /mnt/images; noauto) via check-nas-shares oneshot/30s timer, non-blocking NM dispatcher, nas-shares-sleep hook, force+lazy unmount, and wg-home VPN hooks
│       └── sleep.nix           # Logind lid/power-key suspend-then-hibernate (HoldoffTimeoutSec=5, HibernateDelaySec=30min, docked lid ignored)
├── proxmox-vm/
│   ├── default.nix             # Headless Proxmox VM baseline (VirtIO, qemu-guest-agent, systemd-networkd DHCP/static IPv4, fstrim, GC)
│   └── disko.nix               # Shared VirtIO-SCSI UEFI ESP + ext4 Disko partition layout (/dev/sda)
└── README.md                   # Architecture taxonomy and guidelines
```

---

## Documentation

For fleet host composition and modular NixOS conventions, refer to the online guides:

📖 **[Host Configurations Documentation](https://nix.kyle-kwong.com/nix-config/hosts/)**  
📖 **[NixOS System Modules Documentation](https://nix.kyle-kwong.com/nix-config/modules/)**
