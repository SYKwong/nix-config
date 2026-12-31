# Secret Management with Agenix (`secrets/`)

This directory manages encrypted system credentials, API tokens, and cryptographic keys using [agenix](https://github.com/ryantm/agenix).

> [!IMPORTANT]
> **Adopting This Repository**: All `.age` files in this directory are encrypted with the author's private keys. Running `./adopt.sh <hostname> <username>` automatically purges these secrets, empties `modules/secrets/default.nix`, and resets `keys.nix` and `secrets.nix`.

---

## Directory Taxonomy

```text
secrets/
├── keys.nix                    # Public keys single source of truth (users and systems)
├── secrets.nix                 # Secret definitions and recipient key access rules
├── *.age                       # Encrypted secret vaults
└── README.md                   # Architecture, active secrets, and workflows
```

---

## Active Fleet Secrets

| Secret File                | Decrypted Path                         | Scope & Purpose                                                                                                                                 |
| :------------------------- | :------------------------------------- | :---------------------------------------------------------------------------------------------------------------------------------------------- |
| `atuin-credentials.age`    | `/run/agenix/atuin-credentials`        | Fleet-wide (`modules/secrets/default.nix`, `0400` user-owned) — Atuin sync & 24-word key                                                        |
| `attic-netrc.age`          | `/run/agenix/attic-netrc`              | Workstations (`modules/secrets/default.nix`, `0440` `root:users`) — Read-only Attic pull JWT (`cache.kyle-kwong.com/homelab`)                   |
| `attic-push-token.age`     | `/run/agenix/attic-push-token`         | Workstations (`modules/secrets/default.nix`, `0400` root-only) — Scoped Attic push+pull JWT for `attic-push` (`homelab` cache)                  |
| `wireguard-fw16.age`       | `/run/agenix/wireguard-fw16`           | Host-specific (`hosts/framework16/config.nix`) — WireGuard `wg-quick` INI configuration                                                         |
| `ssh-jump-fw16.age`        | `/run/agenix/ssh-jump-fw16`            | Host-specific (`hosts/framework16/config.nix`, `0400` user-owned) — WAN `ProxyJump` SSH config (`jump-home` / `k8-wan`)                         |
| `apps-glance.age`          | `/run/agenix/apps-glance`              | Host-specific (`hosts/server/ha-apps/glance.nix`, `0400` root-only) — Glance + `glance-helper` credentials and API tokens                       |
| `apps-glance-services.age` | `/run/agenix/apps-glance-services.yml` | Host-specific (`hosts/server/ha-apps/glance.nix`, `0400` `glance:glance`) — Encrypted private Glance RSS widget snippet included by `pages.yml` |
| `proxy-cloudflare.age`     | `/run/agenix/proxy-cloudflare`         | Host-specific (`hosts/server/proxy/common.nix`, `0400` root-only) — Cloudflare API token env file for ACME, DDNS & LAN DNS                      |
| `runner-gitlab.age`        | `/run/agenix/runner-gitlab`            | Host-specific (`hosts/runner/gitlab-runner.nix`, `0400` root-only) — GitLab Runner token (`home-runner`, Docker executor)                       |
| `runner-gitlab-nix.age`    | `/run/agenix/runner-gitlab-nix`        | Host-specific (`hosts/runner/gitlab-runner.nix`, `0400` root-only) — Project-locked GitLab Runner token (`nix-runner`, `shell`)                 |
| `runner-wallpaper-key.age` | `/run/agenix/runner-wallpaper-key`     | Host-specific (`hosts/runner/gitlab-runner.nix`, `0400` root-only) — Read-only SSH deploy key for `private-wallpaper`                           |
| `runner-attic-token.age`   | `/run/agenix/runner-attic-token`       | Host-specific (`hosts/runner/gitlab-runner.nix`, `0400` root-only) — Scoped Attic push+pull JWT for CI (`homelab` cache)                        |
| `runner-deploy-key.age`    | `/run/agenix/runner-deploy-key`        | Host-specific (`hosts/server/runner/gitlab-runner.nix`, `0400` root-only) — ECDSA P-384 SSH deploy key for `deploy-servers` push CD             |
| `ssh-jump-host-key.age`    | `/run/agenix/ssh-jump-host-key`        | Host-specific (`hosts/server/ssh-jump/common.nix`, `0600` root-only) — Shared ECDSA P-384 SSH host key for `ssh-jump-1`/`ssh-jump-2`            |

---

## Key Architecture

Public keys are defined in [`keys.nix`](./keys.nix) as the single source of truth across the repository:

- **Primary SSH User Keys (`keys.users`)**: Individual human user ECDSA P-384 keys (`~/.ssh/id_ecdsa.pub`), imported into [`modules/core/ssh.nix`](../modules/core/ssh.nix) and [`hosts/installer/default.nix`](../hosts/installer/default.nix) for fleet SSH access.
- **Primary SSH System Keys (`keys.systems`)**: Host machine ECDSA P-384 keys (`/etc/ssh/ssh_host_ecdsa_key.pub`) for both workstations and NixOS server hosts (`apps`, `proxy`, `runner`, `ssh-jump`, `unifi`), imported into [`modules/profiles/workstation/ssh.nix`](../modules/profiles/workstation/ssh.nix) to populate workstation `programs.ssh.knownHosts` (excluded from [`secrets.nix`](./secrets.nix) so secrets are never encrypted to bastion or server hosts unless explicitly added under `keys.agenix`).
- **Agenix & Legacy SSH Fallback Keys (`keys.agenix.users` / `keys.agenix.systems`)**: Ed25519 user (`~/.ssh/id_ed25519.pub`) and workstation host (`/etc/ssh/ssh_host_ed25519_key.pub`) keys consumed by [`secrets.nix`](./secrets.nix) (`allKeys`) for interactive editing and boot-time workstation secret decryption (since `age` cannot encrypt to ECDSA keys), and temporarily retained as an SSH fallback in [`modules/core/ssh.nix`](../modules/core/ssh.nix) (authorized keys), [`modules/profiles/workstation/ssh.nix`](../modules/profiles/workstation/ssh.nix) (`knownHosts`), and [`hosts/installer/default.nix`](../hosts/installer/default.nix) until migrated to `age1pq`.
- **Agenix Server Host Keys (`keys.agenix.servers`)**: Ed25519 host keys (`/etc/ssh/ssh_host_ed25519_key.pub`) for NixOS server VMs that decrypt server-scoped secrets (`apps`, `proxy`, `runner`). Intentionally separated from `keys.agenix.systems` so `allKeys` never encrypts workstation secrets (`atuin-credentials.age`, `wireguard-fw16.age`, `ssh-jump-fw16.age`) to server VMs.
- **External Host Keys (`keys.externalHosts`)**: Non-NixOS homelab infrastructure host keys (`proxmox`, `truenas`) imported into [`modules/profiles/workstation/ssh.nix`](../modules/profiles/workstation/ssh.nix) for workstation `programs.ssh.knownHosts` and SSH aliases only — intentionally excluded from [`secrets.nix`](./secrets.nix) (`allKeys`) so agenix secrets are never encrypted to external hosts.
- **CI Deploy Key (`keys.ci.runnerDeployKey`)**: ECDSA P-384 SSH public key matching `secrets/runner-deploy-key.age`, authorized strictly on `role = "server"` NixOS VMs via [`modules/profiles/proxmox-vm/default.nix`](../modules/profiles/proxmox-vm/default.nix) for `deploy-servers` push CD (never on workstations or external hosts).

Secrets in [`secrets.nix`](./secrets.nix) are encrypted to **both** `keys.agenix.users` and `keys.agenix.systems` so you can edit them comfortably as an unprivileged user while NixOS decrypts them at boot.

---

## Common Workflows

### Edit an Existing Secret

```bash
cd secrets
agenix -e <secret-name>.age
```

### Create a New Secret

1. Add the secret and allowed recipient keys (both `keys.agenix.users` and `keys.agenix.systems`, or `allKeys`) to [`secrets.nix`](./secrets.nix):
   ```nix
   "my-secret.age".publicKeys = [
     keys.agenix.users.framework16
     keys.agenix.systems.framework16
   ];
   ```
2. Create and edit the encrypted secret, then stage it for Nix flake evaluation:
   ```bash
   cd secrets
   agenix -e my-secret.age
   git add my-secret.age
   ```
3. Reference the secret in `modules/secrets/default.nix` (fleet-wide) or `hosts/<hostname>/config.nix` (host-specific; set `owner = username; group = "users"; mode = "0400";` if readable by your user):
   ```nix
   age.secrets.my-secret.file = ../../secrets/my-secret.age;
   ```
   At runtime, NixOS decrypts the secret to `/run/agenix/my-secret` (accessible via `config.age.secrets.my-secret.path`).

### Rekey Secrets (Adding or Rotating Keys)

1. Run `post-install` on the new machine to generate ECDSA P-384 and legacy Ed25519 user/host SSH keys and insert them into [`keys.nix`](./keys.nix) (or add them manually).
2. Ensure the host or user key is in the recipient list in [`secrets.nix`](./secrets.nix) (both `keys.agenix.users` and `keys.agenix.systems` are included automatically in `allKeys`).
3. Re-encrypt all secrets on an authorized machine with access to an existing private key:
   ```bash
   just rekey # equivalent to: (cd secrets && agenix --rekey)
   ```

---

## Atuin History Sync Quick Reference (`atuin-credentials.age`)

Atuin auto-authenticates on login via `atuin-auto-login.service` when `/run/agenix/atuin-credentials` is present (in an already-active session after first provisioning with `nrs`, run `atuin-auto-login` once). Expected format:

```dotenv
ATUIN_USERNAME="<your-username>"
ATUIN_PASSWORD="<your-password>"
ATUIN_KEY="word1 word2 word3 ... word24"
```

_(Retrieve your 24-word key on an existing machine using `atuin key`, or create an account with `atuin register`)._

---

## WAN SSH Bastion Quick Reference (`ssh-jump-fw16.age`)

Loaded on `framework16` via `Include /run/agenix/ssh-jump-fw16` (`hosts/framework16/config.nix`) so you can reach `mini-pc-k8` over WAN with `ssh k8-wan` without exposing DDNS hostnames or WAN ports in Git (see [SSH Bastion & Remote ProxyJump](https://nix.kyle-kwong.com/nix-config/ssh-bastion/) for the VM, `sshd`, and UniFi setup). Expected format:

```ssh-config
Host jump-home
  HostName <your-ddns-host>
  Port <custom-wan-port>
  User ssh-jump
  HostKeyAlias ssh-jump
  ServerAliveInterval 30
  ServerAliveCountMax 3

Host k8-wan
  HostName mini-pc-k8.home.arpa
  User k8-kyle
  HostKeyAlias mini-pc-k8
  ProxyJump jump-home
  ServerAliveInterval 30
  ServerAliveCountMax 3
```

---

## Documentation

For full secret format details and the complete Atuin registration/activation walkthrough, refer to the online guide:

📖 **[Secret Management with Agenix Documentation](https://nix.kyle-kwong.com/nix-config/secrets/)**
