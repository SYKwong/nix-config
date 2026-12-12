# System Profiles (`modules/profiles/`)

This directory contains form-factor system profiles (`desktop`, `laptop`). Profiles compose reusable NixOS system modules to define the high-level operating persona and hardware behavior of a machine.

---

## Profile Taxonomy

| Profile                     | Target Form Factor                           | Characteristics & Included Modules                                                                                                                                              |
| :-------------------------- | :------------------------------------------- | :------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| **[`desktop/`](./desktop)** | Fixed workstations & HTPCs (`mini-pc-k8`)    | Defaults Wi-Fi off and Bluetooth power-on-boot on (`lib.mkDefault`, overridable per host), static CIFS & NFSv4 NAS automounts (`~/data`, `/mnt/nas`).                           |
| **[`laptop/`](./laptop)**   | Portable clamshell notebooks (`framework16`) | Lid/power-key `suspend-then-hibernate` (`30min` delay, docked lid ignored), on-demand CIFS & NFSv4 reachability oneshot/timer + NetworkManager dispatcher (`check-nas-shares`). |

_(Note: [`adopt.sh`](../../adopt.sh) automatically removes `networkshare.nix` from both profiles when adopting this repository.)_

---

## Directory Taxonomy

```text
modules/profiles/
├── desktop/
│   ├── default.nix             # Desktop profile entrypoint
│   ├── networkshare.nix        # Static CIFS & NFSv4 NAS automounts (~/data, /mnt/nas)
│   └── wireless-config.nix     # Defaults Wi-Fi off and Bluetooth power-on-boot on (lib.mkDefault)
├── laptop/
│   ├── default.nix             # Laptop profile entrypoint
│   ├── networkshare.nix        # On-demand CIFS & NFSv4 mounts (noauto) via check-nas-shares oneshot/30s timer + NM dispatcher
│   └── sleep.nix               # Logind lid/power-key suspend-then-hibernate (HoldoffTimeoutSec=5, HibernateDelaySec=30min, docked lid ignored)
└── README.md                   # Architecture taxonomy and guidelines
```

---

## Documentation

For fleet host composition and modular NixOS conventions, refer to the online guides:

📖 **[Host Configurations Documentation](https://nix.kyle-kwong.com/nix-config/hosts/)**  
📖 **[NixOS System Modules Documentation](https://nix.kyle-kwong.com/nix-config/modules/)**
