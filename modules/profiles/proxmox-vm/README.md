# Proxmox VM Server Profile (`modules/profiles/proxmox-vm/`)

Shared NixOS guest profile automatically imported by `outputs.nix` for every host declared with `role = "server"`.

---

## Directory Map

| File                           | Description                                                                                                                                                                                                                                                                                                                                                                                                    |
| :----------------------------- | :------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| [`default.nix`](./default.nix) | VirtIO kernel modules, `systemd-networkd` (DHCP or static IPv4 via `custom.proxmoxVm.network`), serial console (`ttyS0`), `qemu-guest-agent`, `i6300esb` hardware watchdog (`RuntimeWatchdogSec = 30s`, `panic=10`), `fstrim`, weekly Nix GC, passwordless wheel `sudo`, `keys.ci.runnerDeployKey` SSH authorization, and nightly HA-staggered (`04:00`/`04:20`/`04:40` + `10m`) `nixos-pending-reboot.timer`. |
| [`disko.nix`](./disko.nix)     | Declarative GPT + `512M` FAT32 UEFI ESP (`/boot`) + `ext4` root (`/`) layout on `/dev/sda` (VirtIO-SCSI `scsi0`).                                                                                                                                                                                                                                                                                              |

---

## Networking Options (`custom.proxmoxVm.network`)

| Option    | Type         | Default | Description                                                                         |
| :-------- | :----------- | :------ | :---------------------------------------------------------------------------------- |
| `address` | `nullOr str` | `null`  | Static IPv4 CIDR (e.g., `"192.168.50.20/24"`); falls back to IPv4 DHCP when `null`. |
| `gateway` | `nullOr str` | `null`  | IPv4 default gateway (required when `address` is set).                              |
| `dns`     | `listOf str` | `[ ]`   | DNS server IPv4 addresses.                                                          |
| `domains` | `listOf str` | `[ ]`   | DNS search domains (e.g., `[ "home.arpa" ]`).                                       |

---

## Quick Commands

```bash
# Preview automated Proxmox VM creation + nixos-anywhere bootstrap
just provision-vm --dry-run <host>

# Provision & bootstrap a new server VM end-to-end
just provision-vm --disk 32G --memory 2048 <host>

# Day-2 deployment & parallel fleet updates
just deploy <host>
update-homelab --check
```

---

## Documentation

For the full end-to-end VM provisioning guide, VM ID/VLAN conventions, manual WebUI hardware settings, and post-bootstrap host-key pinning, refer to the online guide:

📖 **[Proxmox VM Provisioning & Deployment](https://nix.kyle-kwong.com/nix-config/proxmox-vm/)**
