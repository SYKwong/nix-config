# Proxmox LXC Server Profile (`modules/profiles/proxmox-lxc/`)

Shared NixOS container profile automatically imported by `outputs.nix` for every host declared with `role = "server"` and `profile = "proxmox-lxc"`.

---

## Directory Map

| File                           | Description                                                                                                                                                                                                                   |
| :----------------------------- | :---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| [`default.nix`](./default.nix) | Upstream `proxmox-lxc.nix` container base (`config.system.build.tarball`), optional static IPv4 via `custom.proxmoxLxc.network`, `systemd-resolved`, weekly Nix GC, passwordless wheel `sudo`, and `keys.ci.runnerDeployKey`. |

---

## Networking Options (`custom.proxmoxLxc.network`)

| Option    | Type         | Default | Description                                                                             |
| :-------- | :----------- | :------ | :-------------------------------------------------------------------------------------- |
| `address` | `nullOr str` | `null`  | Static IPv4 CIDR (e.g., `"192.168.50.40/24"`); delegates to Proxmox `net0` when `null`. |
| `gateway` | `nullOr str` | `null`  | IPv4 default gateway (required when `address` is set).                                  |
| `dns`     | `listOf str` | `[ ]`   | DNS server IPv4 addresses.                                                              |
| `domains` | `listOf str` | `[ ]`   | DNS search domains (e.g., `[ "home.arpa" ]`).                                           |

---

## Quick Commands

```bash
# Preview automated Proxmox LXC tarball upload + pct create
just provision-lxc --dry-run ai

# Provision & start an unprivileged GPU/ROCm LXC on pve-aix1pro
just provision-lxc --proxmox-host pve-aix1pro --cores 12 --memory 45056 --disk 120G --gpu-rocm ai

# Day-2 deployment (identical to Proxmox VMs; also deployed by CI deploy-servers)
just deploy ai
```

---

## Documentation

For Proxmox VM and LXC provisioning conventions, IP/CTID encoding, and post-bootstrap host-key pinning, refer to the online guide:

📖 **[Proxmox VM & LXC Provisioning & Deployment](https://nix.kyle-kwong.com/nix-config/proxmox-vm/)**
