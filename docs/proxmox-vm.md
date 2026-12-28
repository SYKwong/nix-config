---
title: Proxmox VM Provisioning & Deployment
description: End-to-end guide for declaring, provisioning, bootstrapping, and updating headless NixOS server VMs on Proxmox VE.
---

Headless homelab servers (`apps`, `proxy`, `runner`, `ssh-jump`, `unifi`) run as UEFI Proxmox KVM guests backed by the shared `modules/profiles/proxmox-vm/` profile and declarative Disko partitioning.

---

## 1. Naming, VM ID & VLAN Conventions

| Convention         | Rule                                                     | Examples                                                            |
| :----------------- | :------------------------------------------------------- | :------------------------------------------------------------------ |
| **Role & Path**    | `role = "server"` → `hosts/server/<name>/` (or `module`) | `hosts/server/runner/default.nix`, `hosts/server/proxy/proxy-1.nix` |
| **DNS Domain**     | `domain = "home.arpa"`                                   | `apps.home.arpa`, `proxy.home.arpa`, `ssh-jump.home.arpa`           |
| **VM ID Encoding** | `vlan * 1000 + last_octet`                               | `192.168.50.20` → `50020`, `192.168.1.2` → `1002`                   |
| **Bridge & VLAN**  | `vmbr0` untagged for VLAN `1`; `tag=<id>`                | `unifi` (`1002`, untagged), `ssh-jump-1` (`50051`, `tag=50`)        |
| **Storage Pools**  | `local-lvm` (VM/EFI disks), `local` (ISOs)               | `local-lvm` VirtIO-SCSI `discard=on,iothread=1,ssd=1`               |

---

## 2. Declaring a New Server VM

1. **Register the host in `outputs.nix`:**

   ```nix
   my-service = {
     role = "server";
     username = "my-service";
     domain = "home.arpa";
     extraModules = [ ];
   };
   ```

   Setting `role = "server"` automatically imports `modules/core/`, overlays, and `modules/profiles/proxmox-vm/` (VirtIO kernel modules, `systemd-networkd`, `qemu-guest-agent`, `i6300esb` hardware watchdog with `RuntimeWatchdogSec = 30s` + `panic=10`, serial console, `fstrim`, weekly GC, passwordless wheel `sudo`, `keys.ci.runnerDeployKey` SSH authorization for push CD, nightly HA-staggered (`04:00`/`04:20`/`04:40` + `10m`) `nixos-pending-reboot.timer`, and UEFI `ext4` Disko on `/dev/sda`).

2. **Create `hosts/server/<name>/default.nix`:**

   ```nix
   {
     custom.proxmoxVm.network = {
       address = "192.168.50.40/24";
       gateway = "192.168.50.1";
       dns = [ "192.168.50.1" ];
       domains = [ "home.arpa" ];
     };

     # Add host-specific services, firewall rules, or age.secrets here.
     system.stateVersion = "25.11";
   }
   ```

   Omit `custom.proxmoxVm.network.address` to fall back to IPv4 DHCP.

3. **Verify evaluation locally:**
   ```bash
   just eval my-service
   ```

---

## 3. Automated Provisioning (`provision-proxmox-vm` / `just provision-vm`)

The packaged `provision-proxmox-vm` script (`modules/shell-scripts/provision-proxmox-vm.nix`) automates the entire zero-to-NixOS Proxmox workflow over SSH:

1. **Auto-derives VM ID & VLAN** from `custom.proxmoxVm.network.address` (`192.168.<vlan>.<octet>` → `vmid = vlan * 1000 + octet`, untagged when VLAN is `1`).
2. **Ensures the custom installer ISO is on Proxmox** (`/var/lib/vz/template/iso/nixos-installer.iso`) — builds `.#nixosConfigurations.installer.config.system.build.isoImage` and uploads it via `scp` if missing (or when `--upload-iso` is passed).
3. **Creates & boots the VM via `qm create`** (`q35`, `ovmf` with `pre-enrolled-keys=0`, `virtio-scsi-single`, `discard=on,iothread=1,ssd=1`, `serial0: socket`, `agent enabled=1`, `onboot 1`, and at least `2048 MiB` RAM during install).
4. **Discovers the installer IPv4 automatically** via `qm guest cmd <vmid> network-get-interfaces` (powered by `services.qemuGuest.enable = true` on `hosts/installer/default.nix`) — or accepts an explicit `--target-ip <ip>`.
5. **Bootstraps NixOS declaratively** using pinned `nixos-anywhere --flake "$REPO#<host>" --target-host "root@<installer-ip>"` (partitions `/dev/sda` via Disko and installs the flake closure).
6. **Performs post-install cleanup:** ejects the installer ISO (`--ide2 none,media=cdrom --boot order=scsi0`), restores runtime RAM if `--memory < 2048`, scans and prints the new ECDSA P-384 host key for `secrets/keys.nix`, and optionally creates a Proxmox snapshot (`--snapshot <name>`).

### Prerequisites

- On a brand-new bare-metal Proxmox VE host, run `just setup-pve-node --name <node> [--ceph] <ip>` first to authorize workstation SSH keys, switch to no-subscription APT repos, enable VLAN-aware `vmbr0`, rotate to an ECDSA P-384 host key, and harden `sshd`.
- A temporary DHCP scratch range on the target VLAN (e.g., `.240–.253` on VLAN `50`) so the installer ISO obtains a lease before `nixos-anywhere` writes the static IPv4 config.
- Passwordless SSH access to `pve-n150` (configured via `modules/profiles/workstation/ssh.nix`; override with `--proxmox-host <node>` for future cluster nodes).

### Common Commands

```bash
# Preview resolved VM ID, VLAN, storage, and exact qm/nixos-anywhere commands (no changes)
just provision-vm --dry-run ssh-jump

# Provision a lightweight VM (temporarily uses 2048 MiB during install, restores 1024 MiB after)
just provision-vm --cores 1 --memory 1024 --disk 16G --snapshot initial-install ssh-jump

# Provision a standard service VM (defaults: 2 cores, 2048 MiB RAM, 32G disk, local-lvm)
just provision-vm --disk 40G --memory 4096 apps

# Force-rebuild & re-upload the installer ISO before creating the VM
just provision-vm --upload-iso my-service

# Bootstrap an already-created VM (skip qm create) with a known installer IP
just provision-vm --skip-create --target-ip 192.168.50.241 my-service
```

### Post-Bootstrap Finalization

1. Copy the printed ECDSA P-384 public key into `keys.systems."<host>"` in `secrets/keys.nix` (and remove any temporary `externalHosts` entry if migrating from Debian/Ubuntu).
2. Add a UniFi Local DNS A record pointing `<host>.home.arpa` to the VM's static IPv4.
3. Run `nrs` on your workstations to pin the new host key in `knownHosts` and generate the `ssh <host>` alias.
4. If the host uses agenix secrets, run `just rekey` and deploy once (`just deploy <host>`).

---

## 4. Manual Proxmox WebUI Hardware Reference

If provisioning manually in the Proxmox WebUI (then running `just provision-vm --skip-create --target-ip <ip> <host>` or raw `nixos-anywhere`), use these settings:

| Setting          | Value                                                                      |
| :--------------- | :------------------------------------------------------------------------- |
| **BIOS / EFI**   | `OVMF (UEFI)`, EFI Disk on `local-lvm` with **Pre-Enroll Keys** disabled   |
| **System**       | Machine `q35`, SCSI Controller `VirtIO SCSI single`                        |
| **Serial Port**  | `serial0: socket` (matches `console=ttyS0,115200n8`)                       |
| **QEMU Agent**   | Enabled (`qemu-guest-agent` active in both installer ISO and `proxmox-vm`) |
| **Disk**         | VirtIO-SCSI on `scsi0`, **Discard**, **IO thread**, and **SSD emulation**  |
| **CPU / Memory** | `x86-64-v2-AES` (or `host`), `≥ 2048 MiB` during install                   |
| **Network**      | `vmbr0`, Model `VirtIO`, Firewall enabled, VLAN tag if VLAN `> 1`          |
| **Boot Option**  | **Start at boot**: `Yes`; eject ISO and set `order=scsi0` after install    |

---

## 5. Proxmox LXC Containers (`modules/profiles/proxmox-lxc/`, `just provision-lxc`)

For workloads that share the Proxmox host kernel — such as AMD ROCm GPU/NPU passthrough (`pve-aix1pro` Radeon 890M `gfx1150` + Strix XDNA2 NPU) where KVM VFIO passthrough is fragile — declare a `role = "server"` host with `profile = "proxmox-lxc"` in `outputs.nix`:

```nix
ai = {
  role = "server";
  profile = "proxmox-lxc";
  username = "ai";
  domain = "home.arpa";
  extraModules = [ ];
};
```

- **Shared profile (`modules/profiles/proxmox-lxc/default.nix`):** Imports upstream `virtualisation/proxmox-lxc.nix` (exporting `config.system.build.tarball`), disables bootloader/zram/oomd, configures optional static IPv4 via `custom.proxmoxLxc.network`, authorizes `keys.ci.runnerDeployKey`, and inherits `deploy-servers` Push CD and `just deploy` automatically.
- **Automated provisioning (`just provision-lxc`):** Builds the NixOS tarball, uploads it to Proxmox (`/var/lib/vz/template/cache/`), creates an unprivileged container (`--unprivileged 1 --ostype unmanaged --features nesting=1 --tags no-migrate`), optionally passes through `/dev/kfd`, `/dev/dri/renderD128`, and `/dev/accel/accel0` with NixOS's `render` GID plus `lxc.prlimit.memlock: unlimited` (`--gpu-rocm`), starts the container, and prints its ECDSA P-384 host key:

  ```bash
  # Preview resolved CT ID (50040), VLAN (50), and pct create command
  just provision-lxc --dry-run ai

  # Provision the Gufo AI inference LXC on pve-aix1pro (192.168.50.40)
  just provision-lxc --proxmox-host pve-aix1pro --cores 12 --memory 45056 --disk 120G --gpu-rocm ai
  ```

- **Host GTT ceiling for large unified-memory models (`pve-aix1pro`):** Linux defaults AMDGPU GTT to 50% of RAM (`~31 GiB` on `pve-aix1pro`). To load `qwen4-35b-a3b-q4` (`36–40 GiB` peak), raise the dynamic GTT ceiling idempotently via `setup-proxmox-node` (handles both GRUB and `systemd-boot`) and rolling-reboot:

  ```bash
  just setup-pve-node --name pve-aix1pro --no-upgrade --no-register --amdgpu-gtt 49152 pve-aix1pro
  update-homelab -r pve-aix1pro
  ```

---

## 6. Day-2 Deployments & Fleet Maintenance

- **Automated Push CD on `main` (`deploy-servers`):**
  Pushes to `main` touching `**/*.nix`, `flake.lock`, `secrets/*.age`, or `hosts/**` trigger `deploy-servers` on `nix-runner`, which runs `cd-deploy-servers` to deploy outdated remote server VMs in parallel over SSH (and schedules detached self-activation for `runner` via `runner-self-switch` after 15s). Pending kernel/initrd/modules/firmware/params reboots are applied automatically by each VM's `nixos-pending-reboot.timer` (staggered by HA wave suffix: `*-1`/standalone at `04:00`, `*-2` at `04:20`, `*-3` at `04:40` daily with up to `10m` randomized delay).
- **Deploy a single VM (or all server VMs):**
  ```bash
  just deploy apps        # Build locally & switch a single VM
  just deploy             # Deploy all role = "server" VMs
  ```
- **Parallel fleet checks, updates & reboots:**
  ```bash
  update-homelab --check  # Parallel SSH + flake eval drift table (~5s across all hosts)
  update-homelab          # Batched NixOS builds + parallel deploys + apt upgrades
  update-homelab -ra      # Reboot all pending guest VMs in parallel (skips hypervisors)
  update-homelab -r pve-n150
  ```
  See [Custom Shell Scripts](/nix-config/shell-scripts/#homelab-update-workflow-update-homelab) for full `update-homelab` details.
