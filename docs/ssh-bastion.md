---
title: SSH Bastion & Remote ProxyJump
description: Dedicated Proxmox Debian jump host, UniFi Zone-Based Firewall containment, and encrypted NixOS ProxyJump integration.
---

This guide documents the **`ssh-jump`** bastion VM setup used to reach `mini-pc-k8` remotely over WAN via SSH `ProxyJump` without exposing the `main` subnet directly to the internet or relying on manual WireGuard toggling.

---

## 1. Architecture & Threat Model

```mermaid
flowchart LR
  FW16_WAN["framework16 (WAN)"] -->|"<name>.duckdns.org:<custom-wan-port>"| UNIFI_PF["UniFi WAN Port Forward (TCP)"]
  UNIFI_PF -->|"Forward :22 (server VLAN)"| BASTION["ssh-jump (server VLAN)"]
  BASTION -->|"UniFi Allow: TCP :22 only"| K8["mini-pc-k8 (main VLAN)"]
  BASTION -.->|"UniFi Block: all other main traffic"| MAIN["main VLAN (all other hosts)"]
  LAN_CLIENTS["framework16 / mini-pc-k8 (main VLAN)"] -->|"LAN SSH (full admin shell)"| BASTION
```

### Design Rationale

- **No WAN exposure on `main`:** All WAN SSH ingress terminates on `ssh-jump` inside the `server` subnet where UniFi IPS/IDS is active.
- **Hypervisor isolation:** Running `ssh-jump` as a dedicated KVM virtual machine (rather than sharing an LXC host kernel or NAS container) provides a separate guest kernel boundary with zero NAS mounts or application credentials.
- **End-to-end SSH encryption:** `ProxyJump` opens a raw TCP forward (`direct-tcpip`) through `ssh-jump` and negotiates a separate inner SSH session directly between `framework16` and `mini-pc-k8`. Private SSH keys never leave `framework16`, and `ssh-jump` cannot inspect inner session traffic.
- **Separated agenix trust:** `ssh-jump`'s host key lives under `keys.externalHosts` in `secrets/keys.nix` (outside `keys.agenix` and `allKeys`), so agenix secrets are never encrypted to the bastion VM.

---

## 2. Proxmox VM Provisioning (`ssh-jump`)

Create a minimal **Debian** VM on Proxmox using the latest `debian-*-amd64-netinst.iso` from [Debian CD Images](https://cdimage.debian.org/debian-cd/current/amd64/iso-cd/).

### VM Hardware Settings

| Setting         | Value                                                 |
| :-------------- | :---------------------------------------------------- |
| **Name**        | `ssh-jump`                                            |
| **System**      | Machine `q35`, SCSI Controller `VirtIO SCSI single`   |
| **QEMU Agent**  | Enabled (`qemu-guest-agent` installed in guest)       |
| **Disk**        | `8 GiB` on `SCSI`, **Discard** enabled (thin storage) |
| **CPU**         | `1` core, Type `host`                                 |
| **Memory**      | `1024 MiB`, **Ballooning Device** enabled             |
| **Network**     | Bridge tagged to `server` VLAN, Model `VirtIO`        |
| **Boot Option** | **Start at boot**: `Yes`                              |

### Installer & Base Setup

1. Run the Debian non-graphical **Install**:
   - **Hostname:** `ssh-jump`
   - **Primary user:** `ssh-jump`
   - **Software selection (`tasksel`):** Uncheck desktop environments and keep **only** `SSH server` and `standard system utilities`.
2. Assign `ssh-jump` a **Fixed IP** (`<bastion-ip>`) on the `server` VLAN in UniFi and add a local DNS `Host (A)` record for `ssh-jump.home.arpa`, then reboot or renew DHCP.
3. Debian skips `sudo` when a root password is set during install. Open the Proxmox **Console**, switch to root, and install `sudo`, `qemu-guest-agent`, and automatic security updates:
   ```bash
   su -
   apt update && apt install -y sudo qemu-guest-agent unattended-upgrades
   usermod -aG sudo ssh-jump
   dpkg-reconfigure -plow unattended-upgrades
   ```
   Select **Yes** to enable unattended security upgrades, then log out and back in.
4. Once all SSH and WAN tests below pass, eject the Debian ISO (`Hardware -> CD/DVD Drive -> Do not use any media`) and take a clean Proxmox **Snapshot** (e.g., `bastion-verified`).

---

## 3. Bastion SSH Hardening (`ssh-jump`)

### Authorized Keys (`~/.ssh/authorized_keys`)

List each machine's public key from `secrets/keys.nix` **once** (avoid duplicate-key entries with differing `from=` clauses, because OpenSSH can reject authentication immediately when the first matching key's `from=` constraint fails instead of falling through). WAN forwarding restrictions are enforced by `Match Address` in `sshd_config` instead.

Push both keys from `mini-pc-k8` (Fish shell):

```fish
printf '%s\n' \
  '<framework16-pubkey> framework16' \
  'from="<main-vlan-cidr>" <mini-pc-k8-pubkey> mini-pc-k8' \
  | ssh ssh-jump@ssh-jump.home.arpa 'mkdir -p ~/.ssh && chmod 700 ~/.ssh && cat > ~/.ssh/authorized_keys && chmod 600 ~/.ssh/authorized_keys'
```

- `framework16`: Allowed from both LAN (`<main-vlan-cidr>`) and WAN; WAN sessions are locked down by `sshd_config`.
- `mini-pc-k8`: Restricted to `<main-vlan-cidr>` LAN only for bastion maintenance.

### Host Key (ECDSA P-384)

Debian generates a 256-bit ECDSA host key by default. Regenerate `/etc/ssh/ssh_host_ecdsa_key` at 384 bits before pinning `externalHosts."ssh-jump"` in `secrets/keys.nix`:

```bash
sudo rm -f /etc/ssh/ssh_host_ecdsa_key*
sudo ssh-keygen -t ecdsa -b 384 -N "" -f /etc/ssh/ssh_host_ecdsa_key
sudo systemctl reload ssh
cat /etc/ssh/ssh_host_ecdsa_key.pub
```

### Daemon Configuration (`/etc/ssh/sshd_config.d/00-bastion.conf`)

Name the drop-in `00-bastion.conf` so it takes precedence under OpenSSH's first-match-wins evaluation, and terminate the `Match Address` block with `Match All` so conditional directives do not bleed into Debian's main `/etc/ssh/sshd_config`.

> [!NOTE]
> Run `sudo -v` before piping a heredoc into `sudo tee` so `sudo` does not consume the first line of the heredoc as its password prompt.

```bash
sudo -v
sudo tee /etc/ssh/sshd_config.d/00-bastion.conf > /dev/null << 'EOF'
PasswordAuthentication no
KbdInteractiveAuthentication no
AuthenticationMethods publickey
PermitRootLogin no
AllowUsers ssh-jump
AllowTcpForwarding yes
X11Forwarding no
AllowAgentForwarding no
MaxAuthTries 3
LoginGraceTime 20
LogLevel VERBOSE

Match Address *,!<main-vlan-cidr>
    PermitTTY no
    ForceCommand /usr/sbin/nologin
    PermitOpen mini-pc-k8.home.arpa:22
Match All
EOF

sudo sshd -t && sudo systemctl reload ssh
```

Validate the compiled configuration against both simulated WAN and LAN client addresses:

```bash
# Simulated WAN IP -> expect: permittty no, forcecommand /usr/sbin/nologin, permitopen mini-pc-k8.home.arpa:22
sudo sshd -T -C user=ssh-jump,addr=203.0.113.10,host=external | grep -E '^(permittty|forcecommand|permitopen|allowtcpforwarding) '

# Simulated LAN IP -> expect: permittty yes, forcecommand none, permitopen any
sudo sshd -T -C user=ssh-jump,addr=<desktop-ip>,host=lan | grep -E '^(permittty|forcecommand|permitopen|allowtcpforwarding) '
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
| **Forward Port** | `22`                                                                                                     |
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

Fleet SSH integration lives declaratively across four files:

- **`secrets/keys.nix`**: Stores `ssh-jump`'s host key under `externalHosts."ssh-jump"` (separate from `agenix` so `secrets/secrets.nix`'s `allKeys` never encrypts secrets to the bastion).
- **`modules/core/ssh.nix`**:
  - Configures `services.openssh.hostKeys` (384-bit ECDSA and legacy Ed25519 for agenix/fallback), authorizes primary ECDSA P-384 and legacy Ed25519 user keys (`keys.users` and `keys.agenix.users`), and hardens `services.openssh.settings` across all NixOS hosts (`AuthenticationMethods = "publickey"`, `PermitRootLogin = "no"`, `AllowUsers = [ username ]`, `MaxAuthTries = 3`, `LoginGraceTime = 20`).
- **`modules/profiles/workstation/ssh.nix`**:
  - Adds `Host ssh-jump` (`ssh-jump.home.arpa`, `User ssh-jump`, `HostKeyAlias ssh-jump`) alongside the other homelab `keys.externalHosts` entries and NixOS fleet hosts (`hosts`) to workstation `programs.ssh.extraConfig` and pins their host keys in `programs.ssh.knownHosts` (guarded via `keys.externalHosts or { }` for clean `./adopt.sh` compatibility).
- **`hosts/framework16/config.nix`**: Decrypts `secrets/ssh-jump-fw16.age` to `/run/agenix/ssh-jump-fw16` (`owner = username; group = "users"; mode = "0400";`) and prepends `Include /run/agenix/ssh-jump-fw16` with `lib.mkBefore` so `jump-home` and `k8-wan` sit outside preceding `Host` blocks.
- **`secrets/ssh-jump-fw16.age`**: Stores `Host jump-home` (`<name>.duckdns.org:<custom-wan-port>`) and `Host k8-wan` (`ProxyJump jump-home`); see [Secret Management with Agenix](/nix-config/secrets/#5-wan-ssh-bastion-config-ssh-jump-fw16age) for the exact template.

### Daily Usage

```fish
# From either machine on LAN (full admin shell on the bastion)
ssh ssh-jump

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
ssh -t ssh-jump 'sudo journalctl -u ssh -n 20 --no-pager'
```
