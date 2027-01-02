# Host Configurations (`hosts/`)

This directory contains host-specific configurations for individual machines. Physical hosts are declared in the `hosts` attribute set in [`outputs.nix`](../outputs.nix), while [`installer`](./installer/) is defined separately under `nixosConfigurations.installer`.

> [!NOTE]
> **Adopting This Configuration**: External users should consult the [Adoption & Forking Guide](https://nix.kyle-kwong.com/nix-config/adoption/) and use [`adopt.sh`](../adopt.sh) (`./adopt.sh <hostname> <username>`) to automatically purge personal configurations and scaffold a new host profile in this directory. There is no reason to keep `framework16` or `mini-pc-k8` unless using them as reference templates.

---

## Active Hosts

| Host              | Description                 | Architecture / Hardware                                                                                                                                                           | Files                                                                                                                                                                                                                               |
| :---------------- | :-------------------------- | :-------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | :---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **`framework16`** | Primary workstation laptop  | Framework Laptop 16 (AMD Ryzen 7840HS, 96GB RAM), LUKS TPM2 encryption, Lanzaboote Secure Boot, 100GB hibernation swap                                                            | [`default.nix`](./framework16/default.nix), [`disko.nix`](./framework16/disko.nix), [`hardware-configuration.nix`](./framework16/hardware-configuration.nix), [`config.nix`](./framework16/config.nix)                              |
| **`mini-pc-k8`**  | HTPC / Living room desktop  | GMKtec NucBox K8 Plus (AMD Ryzen 8845HS, 64GB RAM), unencrypted Btrfs, custom ALSA profile                                                                                        | [`default.nix`](./mini-pc-k8/default.nix), [`disko.nix`](./mini-pc-k8/disko.nix), [`hardware-configuration.nix`](./mini-pc-k8/hardware-configuration.nix), [`config.nix`](./mini-pc-k8/config.nix)                                  |
| **`ai`**          | Local AI inference LXC      | Proxmox LXC guest (CT ID `50040`, `role = "server"`, `proxmox-lxc`, `192.168.50.40/24`), Gufo (`gfx1150` ROCm) + `llama-swap` (`:8080`, `qwen4-35b-a3b-q4`, `5m` idle unload)     | [`default.nix`](./server/ai/default.nix)                                                                                                                                                                                            |
| **`hermes`**      | Personal AI agent VM        | Proxmox KVM guest (VM ID `50041`, `role = "server"`, `192.168.50.41/24`), isolated `hermes-agent` Discord bot (`hermes-svc`, `agenix`) → local `qwen4` (`ai.home.arpa:8080`)      | [`default.nix`](./server/hermes/default.nix), [`SOUL.md`](./server/hermes/SOUL.md), [`README.md`](./server/hermes/README.md)                                                                                                        |
| **`ha-apps-1`**   | Primary HA apps VM          | Proxmox KVM guest (VM ID `50021`, `role = "server"`, `192.168.50.21/24`, `pve-n150`), native Glance (`:8088`), `glance-helper` (`:5002`), Gatus (`:8080`), & Beszel Hub (`:8090`) | [`ha-apps-1.nix`](./server/ha-apps/ha-apps-1.nix), [`common.nix`](./server/ha-apps/common.nix), [`beszel.nix`](./server/ha-apps/beszel.nix), [`gatus.nix`](./server/ha-apps/gatus.nix), [`glance.nix`](./server/ha-apps/glance.nix) |
| **`ha-apps-2`**   | Secondary HA apps VM        | Proxmox KVM guest (VM ID `50022`, `role = "server"`, `192.168.50.22/24`, `pve-aix1pro`), HA backup peer of `ha-apps-1` behind `proxy` Nginx upstreams                             | [`ha-apps-2.nix`](./server/ha-apps/ha-apps-2.nix), [`common.nix`](./server/ha-apps/common.nix)                                                                                                                                      |
| **`dns-1`**       | Primary recursive DNS LXC   | Proxmox LXC guest (CT ID `1010`, `role = "server"`, `proxmox-lxc`, `192.168.1.10/24`), Blocky (`:53`, HaGeZi Pro) → local Unbound (`:5335`)                                       | [`dns-1.nix`](./server/dns/dns-1.nix), [`common.nix`](./server/dns/common.nix)                                                                                                                                                      |
| **`dns-2`**       | Secondary recursive DNS LXC | Proxmox LXC guest (CT ID `1011`, `role = "server"`, `proxmox-lxc`, `192.168.1.11/24`), HA peer of `dns-1` (Blocky → Unbound)                                                      | [`dns-2.nix`](./server/dns/dns-2.nix), [`common.nix`](./server/dns/common.nix)                                                                                                                                                      |
| **`proxy-1`**     | Primary HA reverse proxy    | Proxmox KVM guest (VM ID `50003`, `role = "server"`, `192.168.50.3/24`, `pve-n150`), Nginx + `keepalived` VRRP VIP (`192.168.50.2`, priority `150`) + ACME DNS-01 + DDNS          | [`proxy-1.nix`](./server/proxy/proxy-1.nix), [`common.nix`](./server/proxy/common.nix), [`nginx.nix`](./server/proxy/nginx.nix), [`routes.nix`](./server/proxy/routes.nix), [`ddns.nix`](./server/proxy/ddns.nix)                   |
| **`proxy-2`**     | Secondary HA reverse proxy  | Proxmox KVM guest (VM ID `50004`, `role = "server"`, `192.168.50.4/24`, `pve-aix1pro`), HA peer of `proxy-1` (`keepalived` VRRP VIP `192.168.50.2`, priority `100`)               | [`proxy-2.nix`](./server/proxy/proxy-2.nix), [`common.nix`](./server/proxy/common.nix)                                                                                                                                              |
| **`runner`**      | GitLab Runner build VM      | Proxmox KVM guest (VM ID `50030`, `role = "server"`, `192.168.50.30/24`), Podman + Docker socket, native `gitlab-runner`, `deploy-servers` push CD                                | [`default.nix`](./server/runner/default.nix), [`gitlab-runner.nix`](./server/runner/gitlab-runner.nix), [`cd-deploy-servers.nix`](./server/runner/cd-deploy-servers.nix)                                                            |
| **`ssh-jump-1`**  | Primary HA SSH bastion VM   | Proxmox KVM guest (VM ID `50051`, `role = "server"`, `192.168.50.51/24`, `pve-n150`), two-port (`22`/`2222`) locked bastion + `keepalived` VRRP VIP (`192.168.50.50`, prio `150`) | [`ssh-jump-1.nix`](./server/ssh-jump/ssh-jump-1.nix), [`common.nix`](./server/ssh-jump/common.nix)                                                                                                                                  |
| **`ssh-jump-2`**  | Secondary HA SSH bastion VM | Proxmox KVM guest (VM ID `50052`, `role = "server"`, `192.168.50.52/24`, `pve-aix1pro`), HA peer of `ssh-jump-1` (`keepalived` VRRP VIP `192.168.50.50`, prio `100`)              | [`ssh-jump-2.nix`](./server/ssh-jump/ssh-jump-2.nix), [`common.nix`](./server/ssh-jump/common.nix)                                                                                                                                  |
| **`unifi`**       | UniFi OS Controller VM      | Proxmox KVM guest (VM ID `1002`, `role = "server"`, `192.168.1.2/24`), Podman + `rcambrj/unifi-os-server` UniFi OS controller (`:11443`)                                          | [`default.nix`](./unifi/default.nix)                                                                                                                                                                                                |
| **`installer`**   | Custom Live ISO             | Generic x86_64 installer (`installer.local`), mDNS, pre-baked SSH keys, `install-nixos`                                                                                           | [`default.nix`](./installer/default.nix), [`install-nixos.nix`](./installer/install-nixos.nix), [`outputs.nix`](./installer/outputs.nix), [`README.md`](./installer/README.md)                                                      |

---

## Host Directory Structure

Each host directory (`hosts/<hostname>/`) adheres to a standard layout:

```text
hosts/<hostname>/
├── default.nix                 # Main host entry point
├── hardware-configuration.nix  # Auto-generated hardware configuration (do NOT edit manually)
├── disko.nix                   # Partitioning, filesystems (Btrfs), and boot decryption (TPM2/LUKS)
├── config.nix                  # (Optional) Host-specific module options and agenix secrets
└── home/                       # (Optional) Per-host Home Manager overrides
    └── default.nix
```

### File Responsibilities

1. **`default.nix`** ([framework16](./framework16/default.nix), [mini-pc-k8](./mini-pc-k8/default.nix)):
   The primary entry point imported by `outputs.nix`. Imports `disko.nix`, `hardware-configuration.nix`, and optionally `config.nix`.

2. **`hardware-configuration.nix`** ([framework16](./framework16/hardware-configuration.nix), [mini-pc-k8](./mini-pc-k8/hardware-configuration.nix)):
   Auto-generated by `nixos-generate-config` or during `install-nixos`. Ignore any linter warnings inside this file and never manually modify it.

3. **`disko.nix`** ([framework16](./framework16/disko.nix), [mini-pc-k8](./mini-pc-k8/disko.nix)):
   Defines the complete block storage lifecycle:
   - Partition tables (GPT, ESP `/boot`).
   - Disk encryption (LUKS containers and optional TPM2 auto-unlock via `crypttabExtraOpts`).
   - Filesystem formatting and subvolumes (Btrfs root, home, nix, swap).
   - Storage maintenance timers (`services.btrfs.autoScrub`).

4. **`config.nix` (Optional)** ([framework16](./framework16/config.nix), [mini-pc-k8](./mini-pc-k8/config.nix)):
   A consolidated module for any machine-specific option toggles (e.g. `custom.vpn.wireguard`, `custom.systemd-services`) and host-specific secrets (`age.secrets`). Avoid creating micro-files for individual feature toggles.

5. **`home/` (Optional)**:
   Host-specific user packages or environment settings. Automatically imported into the user's Home Manager environment by `modules/home-manager/` if a `hosts/<hostname>/home/` directory exists.

---

## Connection to `outputs.nix`

Every physical or virtual host is declared in the `hosts` set in [`outputs.nix`](../outputs.nix) (while `installer` is declared separately under `nixosConfigurations.installer`):

```nix
<hostname> = {
  role = "workstation"; # "workstation" (default) or "server" (Proxmox VM base)
  username = "<user_name>";
  # domain = "home.arpa"; # Optional DNS domain (defaults to "local" mDNS)

  extraModules = [
    # Form-factor system profile (e.g. laptop or desktop; server hosts receive modules/profiles/proxmox-vm automatically)
    ./modules/profiles/workstation/laptop

    # Hardware tuning via nixos-hardware:
    # 1. Exact OEM device profile (e.g. inputs.nixos-hardware.nixosModules.framework-16-7040-amd)
    # 2. Or generic component profiles (e.g. common-cpu-amd, common-gpu-amd, common-pc-ssd)
  ];
};
```

> [!NOTE]
> Headless Proxmox VM hosts (`role = "server"`) automatically inherit [`modules/profiles/proxmox-vm/`](../modules/profiles/proxmox-vm/) (shared `nixpkgs.hostPlatform`, VirtIO initrd modules, `systemd-networkd` DHCP / optional static IPv4 via `custom.proxmoxVm.network`, `qemu-guest-agent`, and `ext4` Disko layout), so `hosts/<vm>/` only needs its unique service and static network configuration without per-VM `hardware-configuration.nix` or `disko.nix` boilerplate.

---

## Conventions & Rules

- **No hardcoded paths or IDs**: Use dynamic `username` and the standard `users` group. Avoid hardcoded `/home/<username>` paths; destructure `{ username, ... }:` from `specialArgs` or reference config variables.
- **Keep it host-specific**: Generic or reusable capabilities belong in [`modules/`](../modules) or [`home/`](../home).
- **Per-host user configuration**: All baseline user configurations are imported directly from [`home/`](../home); host-specific user additions belong in `hosts/<hostname>/home/` (automatically imported if present).

---

## Documentation

For hardware specifications, `outputs.nix` wiring, Disko partition layouts, and host adoption instructions, refer to the online guides:

📖 **[Host Configurations Documentation](https://nix.kyle-kwong.com/nix-config/hosts/)**  
📖 **[Adding a New Machine Guide](https://nix.kyle-kwong.com/nix-config/installation/#adding-a-new-machine)**
