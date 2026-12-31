---
title: Host Configurations
description: Machine specifications, partitioning schemes, hardware profiles, and fleet directory structure.
---

This section documents host-specific machine configurations within the fleet. Physical hosts under `hosts/` are declared in the `hosts` attribute set in `outputs.nix`, while the custom live installer ISO (`hosts/installer/`) is wired separately under `nixosConfigurations.installer`.

> [!NOTE]
> Workstation hosts (`role = "workstation"`, the default) automatically receive shared desktop modules—including Sunshine streaming with zero-touch tablet display, Hyprland, gaming, Home Manager, Stylix, and shell scripts—via `outputs.nix`. Headless Proxmox VMs (`role = "server"`) receive only `modules/core/`, overlays, and `modules/profiles/proxmox-vm/` (see [Proxmox VM Provisioning & Deployment](/nix-config/proxmox-vm/) for automated VM creation and bootstrap). The table below highlights host-specific roles, hardware specifications, and quirks.

> [!TIP]
> **Adopting This Configuration**: External users should consult the [Adoption & Forking Guide](/nix-config/adoption/) and run `./adopt.sh <hostname> <username>` to purge personal configurations and automatically scaffold a new host directory tailored to their hardware. There is no reason to keep the author's `framework16` or `mini-pc-k8` directories unless using them as a reference template.

---

## Active Fleet Inventory

| Host              | Role                           | Hardware Specs                                                                   | Boot & Storage                                                                                   | Key Modules & Hardware Quirks                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  |
| :---------------- | :----------------------------- | :------------------------------------------------------------------------------- | :----------------------------------------------------------------------------------------------- | :--------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **`framework16`** | Primary Workstation Laptop     | Framework Laptop 16 (AMD Ryzen 7840HS, 96GB RAM)                                 | LUKS (TPM2 auto-unlock), Lanzaboote Secure Boot, Btrfs with 100GB hibernation swap (`/.swapvol`) | Framework hardware module (`modules/hardware/framework.nix`: `fw-fanctrl`, `framework-tool-tui`), WireGuard VPN (`custom.vpn.wireguard`), WAN SSH ProxyJump (`ssh-jump-fw16`), laptop form-factor profile (`modules/profiles/workstation/laptop`), `nixos-hardware` (`framework-16-7040-amd`), `amdgpu.dcdebugmask=0x610` (PSR/PSR-SU/Panel Replay resume lag workaround)                                                                                                                                                                                                                                                                                                                                                                                                                                                                      |
| **`mini-pc-k8`**  | HTPC / Living Room Workstation | GMKtec NucBox K8 Plus (AMD Ryzen 8845HS, 64GB RAM)                               | Unencrypted Btrfs, 8GB swap (`/.swap`)                                                           | Desktop form-factor profile (`modules/profiles/workstation/desktop`), `power-profiles-daemon` (`modules/power-management/ppd.nix`), generic AMD `nixos-hardware` modules, custom ALSA card profile (`k8-plus-analog.conf`), HDMI audio cutout mitigations (headroom, idle suspend disable, `power_save=0`)                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                     |
| **`ai`**          | Local AI Inference LXC         | Proxmox LXC guest (CT ID `50040`, `role = "server"`, `proxmox-lxc`, `home.arpa`) | Shared Proxmox LXC rootfs (`proxmox-lxc`, no Disko/bootloader)                                   | Static IPv4 `192.168.50.40/24` (`custom.proxmoxLxc.network`), unprivileged ROCm GPU/NPU passthrough on `pve-aix1pro` (`/dev/kfd`, `/dev/dri/renderD128`, `/dev/accel/accel0`), `gufo` `v0.45.0` (`gfx1150`) + `services.gufo-model-sync` (`qwen4-35b-a3b-q4`) behind `services.llama-swap` (`:8080`, `5m` idle unload, auto-frees idle ComfyUI VRAM before loading `gufo`, `OOMScoreAdjust=600`, disk KV continuation cache, LAN-only `ai.kyle-kwong.com`), native ROCm `services.comfyui` (`:8188`, LAN-only `comfyui.kyle-kwong.com`, `comfyui-manager`, `OOMScoreAdjust=500`, with `ROCPROFILER_REGISTER_ENABLED=0` and `HSA_TOOLS_DISABLE_REGISTER=1` to work around ROCm 7.x + PyTorch 100% idle CPU spin), LAN-only SMB3 `services.samba` (`comfyui-models`, `comfyui-output` mounted at `/mnt/comfyui/{models,output}` on workstations) |
| **`ha-apps-1`**   | Primary HA Apps VM             | Proxmox KVM guest (VM ID `50021`, `role = "server"`, `home.arpa`)                | Shared UEFI `ext4` Disko layout (`/dev/sda`, `proxmox-vm`)                                       | Static IPv4 `192.168.50.21/24` on `pve-n150` (`hosts/server/ha-apps/common.nix`), native systemd Glance (`:8088`) + loopback `glance-helper` (`127.0.0.1:5002`) with `/run/agenix/apps-glance`, native `services.gatus` (`:8080`, SQLite history, endpoints auto-generated from `hosts/server/proxy/routes.nix`), native `services.beszel.hub` (`:8090`, PocketBase/SQLite telemetry hub), `qemu-guest-agent` — primary upstream for `home.kyle-kwong.com`, `status.kyle-kwong.com`, & `monitor.kyle-kwong.com`                                                                                                                                                                                                                                                                                                                                |
| **`ha-apps-2`**   | Secondary HA Apps VM           | Proxmox KVM guest (VM ID `50022`, `role = "server"`, `home.arpa`)                | Shared UEFI `ext4` Disko layout (`/dev/sda`, `proxmox-vm`)                                       | Static IPv4 `192.168.50.22/24` on `pve-aix1pro` (`hosts/server/ha-apps/common.nix`), HA backup peer of `ha-apps-1` behind `proxy` Nginx upstreams (`ha_apps_glance`, `ha_apps_gatus`, & `ha_apps_beszel`), `qemu-guest-agent`                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  |
| **`dns-1`**       | Primary Recursive DNS LXC      | Proxmox LXC guest (CT ID `1010`, `role = "server"`, `proxmox-lxc`, `home.arpa`)  | Shared Proxmox LXC rootfs (`proxmox-lxc`, no Disko/bootloader)                                   | Static IPv4 `192.168.1.10/24` (`Main` VLAN on `pve-n150`, `hosts/server/dns/common.nix`), `services.blocky` (`:53`, HaGeZi Multi Pro denylist, auto-derived `*.home.arpa` + `routes.nix` split-horizon DNS, conditional `home.arpa` fallback to `192.168.1.1`) → local `services.unbound` (`127.0.0.1:5335`, DNSSEC + QNAME minimization recursive resolver)                                                                                                                                                                                                                                                                                                                                                                                                                                                                                   |
| **`dns-2`**       | Secondary Recursive DNS LXC    | Proxmox LXC guest (CT ID `1011`, `role = "server"`, `proxmox-lxc`, `home.arpa`)  | Shared Proxmox LXC rootfs (`proxmox-lxc`, no Disko/bootloader)                                   | Static IPv4 `192.168.1.11/24` (`Main` VLAN on `pve-aix1pro`, `hosts/server/dns/common.nix`), HA peer of `dns-1` running identical `services.blocky` → `services.unbound` recursive DNS stack                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                   |
| **`proxy-1`**     | Primary HA Reverse Proxy VM    | Proxmox KVM guest (VM ID `50003`, `role = "server"`, `home.arpa`)                | Shared UEFI `ext4` Disko layout (`/dev/sda`, `proxmox-vm`)                                       | Static IPv4 `192.168.50.3/24` on `pve-n150` (`hosts/server/proxy/common.nix`), `services.keepalived` unicast VRRP (`virtualRouterId = 51`, priority `150`, `chk_nginx`) floating VIP `192.168.50.2/24`, native `services.nginx`, Cloudflare DNS-01 ACME + DDNS, `qemu-guest-agent`                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                             |
| **`proxy-2`**     | Secondary HA Reverse Proxy VM  | Proxmox KVM guest (VM ID `50004`, `role = "server"`, `home.arpa`)                | Shared UEFI `ext4` Disko layout (`/dev/sda`, `proxmox-vm`)                                       | Static IPv4 `192.168.50.4/24` on `pve-aix1pro` (`hosts/server/proxy/common.nix`), HA peer of `proxy-1` (`services.keepalived` unicast VRRP priority `100`, floating VIP `192.168.50.2/24`), `qemu-guest-agent`                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                 |
| **`runner`**      | GitLab Runner Build VM         | Proxmox KVM guest (VM ID `50030`, `role = "server"`, `home.arpa`)                | Shared UEFI `ext4` Disko layout (`/dev/sda`, `proxmox-vm`)                                       | Static IPv4 `192.168.50.30/24` (`custom.proxmoxVm.network`), rootful Podman 6 + `docker.io` search registry + Docker-compat socket (`hosts/server/runner/default.nix`), native systemd `services.gitlab-runner` (`home-runner` Docker executor via `/run/agenix/runner-gitlab` + `nix-runner` `shell` executor sharing host `/nix/store` via `/run/agenix/runner-gitlab-nix`), `cd-deploy-servers.nix` push CD (`deploy-servers` via `/run/agenix/runner-deploy-key`, pinning per-host GC roots under `/var/lib/gitlab-runner/gc-roots/`), threshold-based `nix.settings.{min-free,max-free}` (`20G`/`45G`), `qemu-guest-agent`, default LTS kernel                                                                                                                                                                                            |
| **`ssh-jump-1`**  | Primary HA SSH Bastion VM      | Proxmox KVM guest (VM ID `50051`, `role = "server"`, `home.arpa`)                | Shared UEFI `ext4` Disko layout (`/dev/sda`, `proxmox-vm`)                                       | Static IPv4 `192.168.50.51/24` on `pve-n150` (`hosts/server/ssh-jump/common.nix`), two-port (`22`/`2222`) locked WAN bastion, `services.keepalived` unicast VRRP (`virtualRouterId = 52`, priority `150`, `chk_sshd`) floating VIP `192.168.50.50/24`, shared ECDSA P-384 host key (`/run/agenix/ssh-jump-host-key`), `qemu-guest-agent`                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                       |
| **`ssh-jump-2`**  | Secondary HA SSH Bastion VM    | Proxmox KVM guest (VM ID `50052`, `role = "server"`, `home.arpa`)                | Shared UEFI `ext4` Disko layout (`/dev/sda`, `proxmox-vm`)                                       | Static IPv4 `192.168.50.52/24` on `pve-aix1pro` (`hosts/server/ssh-jump/common.nix`), HA peer of `ssh-jump-1` (`services.keepalived` unicast VRRP priority `100`, floating VIP `192.168.50.50/24`, shared ECDSA P-384 host key), `qemu-guest-agent`                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                            |
| **`unifi`**       | UniFi OS Controller VM         | Proxmox KVM guest (VM ID `1002`, `role = "server"`, `home.arpa`)                 | Shared UEFI `ext4` Disko layout (`/dev/sda`, `proxmox-vm`)                                       | Static IPv4 `192.168.1.2/24` (`custom.proxmoxVm.network`), rootful Podman + `inputs.unifi-os-server` `services.unifi-os-server` (`:11443` UI + adoption/inform ports), `qemu-guest-agent`, default LTS kernel                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  |
| **`installer`**   | Custom Live Installer ISO      | Generic `x86_64-linux` live media                                                | Ephemeral live ISO (`nixosConfigurations.installer`)                                             | Avahi mDNS (`installer.local`), pre-baked workstation SSH keys (`secrets/keys.nix`), pre-embedded `nix-config` snapshot, pre-installed `install-nixos` CLI                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                     |

---

## Host Directory Structure

Every host directory follows a standardized, modular layout:

```text
hosts/<hostname>/
├── default.nix                 # Primary entrypoint imported by outputs.nix
├── hardware-configuration.nix  # Kernel modules and drivers (auto-generated)
├── disko.nix                   # Partition scheme, filesystems, and encryption
├── config.nix                  # (Optional) Host-specific toggles, quirks, and secrets
└── home/                       # (Optional) Per-host Home Manager overrides
    └── default.nix
```

### File Responsibilities

1. **`default.nix`**:
   The primary NixOS configuration entrypoint for the host. Imports `disko.nix`, `hardware-configuration.nix`, and optionally `config.nix`.

2. **`hardware-configuration.nix`**:
   Auto-generated by `nixos-generate-config` or during `install-nixos`.

   > [!WARNING]
   > Never edit this file manually. Linter warnings inside auto-generated hardware configuration files are ignored by convention.

3. **`disko.nix`**:
   Defines the complete disk lifecycle:
   - Partition tables (GPT, ESP `/boot`).
   - Disk encryption (LUKS containers and TPM2 auto-unlock via `crypttabExtraOpts`).
   - Filesystem formatting and subvolumes (Btrfs root, home, nix, swap).
   - Storage maintenance timers (`services.btrfs.autoScrub`).

4. **`config.nix` (Optional)**:
   A consolidated module for machine-specific option toggles, hardware workarounds, and host-specific secrets (`age.secrets`). For example, in `mini-pc-k8`, this file configures the Realtek chassis profile and mitigates HDMI audio cutouts via PipeWire/WirePlumber headroom and kernel power management.

5. **`home/` (Optional)**:
   Host-specific user packages or environment settings. Automatically imported into the user's Home Manager environment by `modules/home-manager/`.

---

## Declaring Hosts in `outputs.nix`

Every host is wired into the system build via the `hosts` attribute set in `outputs.nix`:

```nix
<hostname> = {
  role = "workstation"; # "workstation" (default) or "server" (Proxmox VM base)
  username = "<user_name>";
  # domain = "home.arpa"; # Optional DNS domain (defaults to "local" mDNS)

  extraModules = [
    # Form-factor system profile (e.g. laptop or desktop; server hosts receive modules/profiles/proxmox-vm automatically)
    ./modules/profiles/workstation/laptop

    # Hardware tuning via nixos-hardware:
    # 1. Exact OEM device profile:
    inputs.nixos-hardware.nixosModules.framework-16-7040-amd

    # 2. Or generic component profiles (if no exact device profile exists):
    # inputs.nixos-hardware.nixosModules.common-cpu-amd
    # inputs.nixos-hardware.nixosModules.common-cpu-amd-pstate
    # inputs.nixos-hardware.nixosModules.common-gpu-amd
    # inputs.nixos-hardware.nixosModules.common-pc-ssd
  ];
};
```

### Hardware Profiles (`nixos-hardware`)

When declaring a host:

- **OEM Device Profiles**: Check [NixOS/nixos-hardware](https://github.com/NixOS/nixos-hardware). Directory paths convert to module attributes by replacing slashes with hyphens (e.g., `lenovo/thinkpad/x1/6th-gen` becomes `inputs.nixos-hardware.nixosModules.lenovo-thinkpad-x1-6th-gen`).
- **Generic Architecture Modules**: For custom PCs, mini PCs (like `mini-pc-k8`), or unlisted laptops, compose common component profiles:
  - CPU: `common-cpu-amd`, `common-cpu-amd-pstate`, `common-cpu-intel`, `common-cpu-intel-pstate`
  - GPU: `common-gpu-amd`, `common-gpu-intel`, `common-gpu-nvidia`
  - Storage: `common-pc-ssd`, `common-pc-laptop-ssd`
- **Baseline Fallback**: `nixos-hardware` is optional. The kernel modules and drivers generated into `hosts/<hostname>/hardware-configuration.nix` by `install-nixos` provide a fully bootable baseline without external hardware modules.

---

## Conventions & Best Practices

- **No Hardcoded UIDs/Paths:** Always use the dynamic `username` variable and the `users` group. Never hardcode `/home/username` or numerical UIDs.
- **Strict Separation of Concerns:** Generic or reusable capabilities belong in `modules/` or `home/`. Only true hardware-specific quirks or host-unique settings belong in `hosts/<hostname>/`.
- **Minimal Diff Churn:** Keep host configuration focused and avoid moving or refactoring unrelated blocks during host maintenance.
