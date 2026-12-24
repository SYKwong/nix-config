---
title: SSH Bastion & Remote ProxyJump
description: Declarative NixOS KVM jump host on Proxmox, UniFi Zone-Based Firewall containment, and encrypted NixOS ProxyJump integration.
---

This guide documents the **`ssh-jump`** bastion VM setup used to reach `mini-pc-k8` remotely over WAN via SSH `ProxyJump` without exposing the `main` subnet directly to the internet or relying on manual WireGuard toggling.

---

## 1. Architecture & Threat Model

```mermaid
flowchart LR
  FW16_WAN["framework16 (WAN)"] -->|"<name>.duckdns.org:<custom-wan-port>"| UNIFI_PF["UniFi WAN Port Forward (TCP)"]
  UNIFI_PF -->|"Forward :2222 (server VLAN)"| BASTION["ssh-jump (server VLAN)"]
  BASTION -->|"UniFi Allow: TCP :22 only"| K8["mini-pc-k8 (main VLAN)"]
  BASTION -.->|"UniFi Block: all other main traffic"| MAIN["main VLAN (all other hosts)"]
  LAN_CLIENTS["framework16 / mini-pc-k8 (main VLAN)"] -->|"LAN SSH :22 (admin + deploy)"| BASTION
```

### Design Rationale

- **No WAN exposure on `main`:** All WAN SSH ingress terminates on `ssh-jump` inside the `server` subnet where UniFi IPS/IDS is active.
- **Two-port separation (`22` LAN / `2222` WAN):** Port `22` is reachable only on LAN (used for `ssh ssh-jump`, `just deploy ssh-jump`, and `update-homelab`) and is never forwarded from WAN. UniFi forwards WAN ingress strictly to port `2222`, which is unconditionally locked down by `Match LocalPort 2222` in `hosts/ssh-jump/default.nix` — keeping LAN CIDR rules completely out of this public repository.
- **Hypervisor isolation:** Running `ssh-jump` as a dedicated KVM virtual machine (rather than sharing an LXC host kernel or NAS container) provides a separate guest kernel boundary with zero NAS mounts or application credentials.
- **End-to-end SSH encryption:** `ProxyJump` opens a raw TCP forward (`direct-tcpip`) through `ssh-jump` and negotiates a separate inner SSH session directly between `framework16` and `mini-pc-k8`. Private SSH keys never leave `framework16`, and `ssh-jump` cannot inspect inner session traffic.
- **Separated agenix trust:** `ssh-jump`'s host key lives under `keys.systems."ssh-jump"` (outside `keys.agenix.systems`), so `secrets/secrets.nix`'s `allKeys` never encrypts agenix secrets to the bastion VM.

---

## 2. Proxmox VM Provisioning & `nixos-anywhere` Bootstrap

> [!TIP]
> For the general automated workflow across all `role = "server"` VMs, see [Proxmox VM Provisioning & Deployment](/nix-config/proxmox-vm/) — you can provision `ssh-jump` end-to-end with:
>
> ```bash
> just provision-vm --cores 1 --memory 1024 --disk 16G --snapshot bastion-verified ssh-jump
> ```

Provision the VM with **UEFI (OVMF)** and Disko-compatible VirtIO-SCSI storage so `modules/profiles/proxmox-vm/` can boot and partition `/dev/sda` declaratively.

### VM Hardware Settings

| Setting          | Value                                                                     |
| :--------------- | :------------------------------------------------------------------------ |
| **VM ID / Name** | `50217` / `ssh-jump` (VM ID encodes VLAN `50` + host octet `.217`)        |
| **BIOS / EFI**   | `OVMF (UEFI)`, EFI Disk added with **Pre-Enroll Keys** disabled           |
| **System**       | Machine `q35`, SCSI Controller `VirtIO SCSI single`                       |
| **Serial Port**  | `serial0: socket` (matches `console=ttyS0,115200n8`)                      |
| **QEMU Agent**   | Enabled (`qemu-guest-agent` enabled via `proxmox-vm`)                     |
| **Disk**         | `16 GiB` on `scsi0`, **Discard** and **SSD emulation** enabled            |
| **CPU**          | `1` core, Type `host`                                                     |
| **Memory**       | `1024 MiB` runtime (`2048 MiB` temporarily during install), Ballooning on |
| **Network**      | Bridge tagged to `server` VLAN, Model `VirtIO`                            |
| **Boot Option**  | **Start at boot**: `Yes`                                                  |

### Provisioning Steps

1. Reserve a temporary DHCP scratch range on the `server` VLAN (e.g. `.240–.253`) so the installer ISO receives an IPv4 address without conflicting with static server IPs; `hosts/ssh-jump/default.nix` declaratively sets static `192.168.50.217/24` (`custom.proxmoxVm.network`) on the installed system. Point UniFi Local DNS `ssh-jump.home.arpa` at `192.168.50.217`.
2. Boot the VM from your custom NixOS `installer` ISO (`just build-iso`), which already pre-authorizes your fleet SSH keys for `root`.
3. From `mini-pc-k8` (inside `~/nix-config`), run `nixos-anywhere` to partition `/dev/sda` via Disko and install `nixosConfigurations.ssh-jump`:
   ```fish
   nix run github:nix-community/nixos-anywhere -- --flake .#ssh-jump --target-host root@<bastion-ip>
   ```
4. Once `ssh-jump` reboots onto `/dev/sda`:
   - Inspect its newly generated ECDSA P-384 host key (`ssh-keyscan -t ecdsa ssh-jump.home.arpa`), add it to `keys.systems."ssh-jump"` in `secrets/keys.nix`, and remove `externalHosts."ssh-jump"`.
   - Rebuild your workstations (`nrs`) so `knownHosts` pins the new host key.
5. Eject the installer ISO (`Hardware -> CD/DVD Drive -> Do not use any media`) and take a clean Proxmox **Snapshot** (e.g., `bastion-verified`).

---

## 3. Declarative Bastion SSH Hardening (`hosts/ssh-jump/default.nix`)

Base SSH server hardening (`PasswordAuthentication = false`, `PermitRootLogin = "no"`, `AllowUsers = [ username ]`, ECDSA P-384 + Ed25519 host keys, and authorized user keys from `secrets/keys.nix`) comes from `modules/core/ssh.nix`. Host-specific bastion rules live in `hosts/ssh-jump/default.nix`:

```nix
{
  custom.proxmoxVm.network = {
    address = "192.168.50.217/24";
    gateway = "192.168.50.1";
    dns = [ "192.168.50.1" ];
    domains = [ "home.arpa" ];
  };

  services.openssh = {
    openFirewall = true;
    ports = [
      22
      2222
    ];
    settings = {
      AllowTcpForwarding = "local";
      X11Forwarding = false;
      AllowAgentForwarding = false;
      GatewayPorts = "no";
      PermitTunnel = "no";
      LogLevel = "VERBOSE";
    };
    extraConfig = ''
      Match LocalPort 2222
        PermitTTY no
        ForceCommand /run/current-system/sw/bin/nologin
        PermitOpen mini-pc-k8.home.arpa:22
      Match All
    '';
  };
}
```

Validate the compiled SSH daemon configuration against both listener ports directly on `ssh-jump`:

```fish
# Locked WAN port 2222 -> expect: permittty no, forcecommand /run/current-system/sw/bin/nologin, permitopen mini-pc-k8.home.arpa:22
ssh ssh-jump 'sudo sshd -T -C user=ssh-jump,lport=2222 | grep -E "^(permittty|forcecommand|permitopen|allowtcpforwarding) "'

# LAN admin port 22 -> expect: permittty yes, forcecommand none, permitopen any
ssh ssh-jump 'sudo sshd -T -C user=ssh-jump,lport=22 | grep -E "^(permittty|forcecommand|permitopen|allowtcpforwarding) "'
```

---

## 4. UniFi Network Configuration (Network 10.x)

### WAN Port Forward

Under **Settings -> Policy Engine / Routing -> Port Forwarding**:

| Field            | Value                                                                                                    |
| :--------------- | :------------------------------------------------------------------------------------------------------- |
| **Interface**    | `WAN`                                                                                                    |
| **From**         | `Any`                                                                                                    |
| **Port**         | `<custom-wan-port>` (random 5-digit port in `20000-60000`, not `22` or common alt-SSH ports like `2222`) |
| **Forward IP**   | `<bastion-ip>`                                                                                           |
| **Forward Port** | `2222`                                                                                                   |
| **Protocol**     | `TCP`                                                                                                    |

### Inter-VLAN Containment (`Settings -> Policy Table -> Create New Policy -> Firewall`)

Isolate `ssh-jump` so even a worst-case bastion compromise can only initiate TCP connections to `mini-pc-k8:22`:

1. **Policy 1 (Allow target SSH — ordered above Policy 2):**
   - **Action:** `Allow` (check **Auto Allow Return Traffic**)
   - **Source:** `server` zone -> **IP** `<bastion-ip>`, Port `Any`
   - **Destination:** `main` zone -> **IP** `<desktop-ip>`, Port **Specific -> `22`**
   - **Protocol:** `TCP`
2. **Policy 2 (Block rest of `main` — ordered below Policy 1):**
   - **Action:** `Block`
   - **Source:** `server` zone -> **IP** `<bastion-ip>`, Port `Any`
   - **Destination:** `main` zone -> **Network** `main` (`<main-vlan-cidr>`), Port `Any`
   - **Protocol:** `All`
   - **Connection State:** Set to Manual and check **`New`** only (leave **`Established`** and **`Related`** unchecked so LAN SSH sessions initiated from `main` still receive replies)
3. **Policy 3 (Optional Gateway hardening):**
   - **Action:** `Block` from **IP** `<bastion-ip>` -> `Gateway` zone ports `22, 80, 443` (`TCP`), leaving DNS (`53`) and DHCP (`67`) allowed.

> [!TIP]
> If you expose public web services globally behind **Cloudflare orange-cloud proxy**, avoid global US-only **Region Blocking** in UniFi (which can drop international visitors or non-US Cloudflare PoPs). Instead, restrict your WAN `443` port forward's **From** field to [Cloudflare's IPv4 ranges](https://www.cloudflare.com/ips-v4) so direct-to-IP internet scanners are dropped at the gateway.

---

## 5. NixOS & Agenix Fleet Wiring

Fleet SSH integration lives declaratively across five files:

- **`secrets/keys.nix`**: Stores `ssh-jump`'s host key under `systems."ssh-jump"` (separate from `keys.agenix.systems` so `secrets/secrets.nix`'s `allKeys` never encrypts agenix secrets to the bastion).
- **`modules/core/ssh.nix`**: Configures `services.openssh.hostKeys` (384-bit ECDSA and legacy Ed25519), authorizes primary ECDSA P-384 and legacy Ed25519 user keys (`keys.users` and `keys.agenix.users`), and hardens `services.openssh.settings` across all NixOS hosts (`AuthenticationMethods = "publickey"`, `PermitRootLogin = "no"`, `AllowUsers = [ username ]`, `MaxAuthTries = 3`, `LoginGraceTime = 20`).
- **`modules/profiles/workstation/ssh.nix`**: Adds `Host ssh-jump` (`HostName ssh-jump.home.arpa`, `User ssh-jump`, `HostKeyAlias ssh-jump`) alongside the other homelab `hosts` / `keys.externalHosts` entries to workstation `programs.ssh.extraConfig` and pins their host keys in `programs.ssh.knownHosts`.
- **`hosts/ssh-jump/default.nix`**: Sets static IPv4 `192.168.50.217/24` via `custom.proxmoxVm.network`, opens ports `22` and `2222`, and applies the `Match LocalPort 2222` bastion lockdown (`modules/profiles/proxmox-vm/` provides passwordless wheel `sudo`, VirtIO support, `systemd-networkd` DHCP/static IPv4 networking, `qemu-guest-agent`, and Disko).
- **`hosts/framework16/config.nix` & `secrets/ssh-jump-fw16.age`**: Decrypts `/run/agenix/ssh-jump-fw16` (`0400` user-owned), prepends `Include /run/agenix/ssh-jump-fw16`, and defines `Host jump-home` (`<name>.duckdns.org:<custom-wan-port>`) + `Host k8-wan` (`ProxyJump jump-home`); see [Secret Management with Agenix](/nix-config/secrets/#5-wan-ssh-bastion-config-ssh-jump-fw16age) for the exact template.

### Daily Usage & Remote Deployments

```fish
# From either workstation on LAN (admin shell on port 22)
ssh ssh-jump

# Deploy NixOS changes to ssh-jump from mini-pc-k8
just deploy ssh-jump     # or via fleet updater: update-homelab ssh-jump

# From framework16 anywhere on WAN (ProxyJump straight into mini-pc-k8)
ssh k8-wan
```

---

## 6. End-to-End Verification Checklist

### 1. UniFi Inter-VLAN Containment (from `mini-pc-k8`)

Test against `mini-pc-k8.home.arpa` (an endpoint inside `main`, since `<gateway-ip>` evaluates against UniFi's `Gateway` zone):

```fish
# 1. Return traffic works (expect: ssh-jump)
ssh ssh-jump 'hostname'

# 2. Bastion -> mini-pc-k8:22 is permitted (expect: ALLOWED)
ssh ssh-jump 'timeout 2 bash -c "</dev/tcp/mini-pc-k8.home.arpa/22" && echo ALLOWED || echo "BLOCKED/FAIL ($?)"'

# 3. Bastion -> other ports on main is silently dropped (expect: DROPPED (exit=124))
ssh ssh-jump 'timeout 2 bash -c "</dev/tcp/mini-pc-k8.home.arpa/80" 2>/dev/null; rc=$?; [ $rc -eq 124 ] && echo "DROPPED (exit=124)" || echo "NOT BLOCKED (exit=$rc)"'
```

### 2. External WAN & ProxyJump Test (from `framework16` via NordVPN)

Connect `framework16` to NordVPN (LAN discovery can stay enabled because DuckDNS resolves to your public WAN IP, so traffic traverses the WAN port forward):

```fish
# 1. Direct WAN shell/PTY must be denied (expect: PTY allocation request failed on channel 0.)
ssh jump-home

# 2. WAN ProxyJump must succeed (expect: mini-pc-k8)
ssh k8-wan hostname
```

### 3. Audit Bastion SSH Logs

```fish
ssh ssh-jump 'sudo journalctl -u sshd -n 20 --no-pager'
```
