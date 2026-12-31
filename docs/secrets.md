---
title: Secret Management with Agenix
description: Managing encrypted system credentials, tokens, and cryptographic keys using agenix.
---

The `secrets/` directory manages encrypted system credentials, tokens, and cryptographic keys using [agenix](https://github.com/ryantm/agenix).

> [!IMPORTANT]
> **Adopting This Repository**: All `.age` files in `secrets/` are encrypted with the author's private keys and are inaccessible to external users. Running `./adopt.sh <hostname> <username>` automatically purges these secrets, empties `modules/secrets/default.nix`, and resets `secrets/keys.nix` and `secrets/secrets.nix`.
>
> Note that `home/cli/atuin.nix` expects `/run/agenix/atuin-credentials` for auto-login (which skips cleanly if absent; authenticate manually with `atuin login`).

---

## 1. Key Architecture & Single Source of Truth

Public keys are defined in `secrets/keys.nix` as the single source of truth across the repository:

- **Primary SSH User Keys (`keys.users`)**:
  - **Identity:** Represents individual human users' ECDSA P-384 keys (`~/.ssh/id_ecdsa.pub`).
  - **Role:** Automatically imported into `modules/core/ssh.nix` and `hosts/installer/default.nix` for authorized SSH fleet access.
- **Primary SSH System Keys (`keys.systems`)**:
  - **Identity:** Represents machine host ECDSA P-384 keys (`/etc/ssh/ssh_host_ecdsa_key.pub`) for both workstations and NixOS server hosts (`apps`, `proxy`, `runner`, `ssh-jump`, `unifi`).
  - **Role:** Imported into `modules/profiles/workstation/ssh.nix` to populate `programs.ssh.knownHosts` across workstations (taking precedence over `keys.agenix.systems` when present), and excluded from `secrets/secrets.nix` (`allKeys`) so secrets are never encrypted to bastion or server hosts unless explicitly added under `keys.agenix`.
- **Agenix & Legacy SSH Fallback Keys (`keys.agenix.users` / `keys.agenix.systems`)**:
  - **Identity:** Ed25519 user (`~/.ssh/id_ed25519.pub`) and workstation host (`/etc/ssh/ssh_host_ed25519_key.pub`) keys.
  - **Role:** Consumed by `secrets/secrets.nix` (`allKeys`) for interactive editing and autonomous boot-time workstation secret decryption (since `age` cannot encrypt to ECDSA keys), and temporarily retained as an SSH fallback in `modules/core/ssh.nix` (authorized user keys), `modules/profiles/workstation/ssh.nix` (workstation `knownHosts`), and `hosts/installer/default.nix` until migrated to native post-quantum `age` keys.
- **Agenix Server Host Keys (`keys.agenix.servers`)**:
  - **Identity:** Ed25519 host keys (`/etc/ssh/ssh_host_ed25519_key.pub`) for NixOS server VMs that decrypt server-scoped secrets (`apps`, `proxy`, `runner`).
  - **Role:** Explicitly paired with `keys.agenix.users` for individual server secrets in `secrets/secrets.nix` while staying excluded from `allKeys`, so server VMs never gain decryption access to workstation secrets (`atuin-credentials.age`, `wireguard-fw16.age`, `ssh-jump-fw16.age`).
- **External Host Keys (`keys.externalHosts`)**:
  - **Identity:** Represents non-NixOS homelab infrastructure hosts (`pve-n150`, `truenas`).
  - **Role:** Imported into `modules/profiles/workstation/ssh.nix` to populate workstation `programs.ssh.knownHosts` and SSH aliases only, and intentionally excluded from `secrets/secrets.nix` (`allKeys`) so agenix secrets are never encrypted to external hosts.
- **CI Deploy Key (`keys.ci.runnerDeployKey`)**:
  - **Identity:** ECDSA P-384 SSH public key matching `secrets/runner-deploy-key.age` (`nix-runner@server-cd`).
  - **Role:** Authorized strictly on `role = "server"` NixOS VMs via `modules/profiles/proxmox-vm/default.nix` for push CD (`deploy-servers`); never authorized on workstations or external hosts.

Secrets in `secrets/secrets.nix` are encrypted to **both** `keys.agenix.users` and `keys.agenix.systems` so that you can edit them comfortably as an unprivileged user, while NixOS can decrypt them automatically during boot.

---

## 2. Common Workflows

### Edit an Existing Secret

Run `agenix` from within the `secrets/` directory (it will use your `~/.ssh/id_ed25519` key to open your `$EDITOR`):

```bash
cd secrets
agenix -e <secret-name>.age
```

### Create a New Secret

1. Declare the secret and its allowed recipient keys (both `keys.agenix.users` and `keys.agenix.systems`, or `allKeys`) in `secrets/secrets.nix`:
   ```nix
   "my-secret.age".publicKeys = [
     keys.agenix.users.framework16
     keys.agenix.systems.framework16
   ];
   ```
2. Create and edit the encrypted secret file, then stage it so Nix flakes can evaluate it:
   ```bash
   cd secrets
   agenix -e my-secret.age
   git add my-secret.age
   ```
3. Reference the secret in `modules/secrets/default.nix` (for fleet-wide secrets) or `hosts/<hostname>/config.nix` (for host-specific secrets):
   ```nix
   age.secrets.my-secret = {
     file = ../../secrets/my-secret.age;
     # Optional: set owner/group/mode when the secret must be readable by your user:
     # owner = username;
     # group = "users";
     # mode = "0400";
   };
   ```
   At runtime, NixOS decrypts the secret to `/run/agenix/my-secret` (accessible via `config.age.secrets.my-secret.path`).

### Rekey Secrets (Adding a New Host or Rotating Keys)

When adding a new machine, changing user keys, or rotating credentials:

1. Run [`post-install`](/nix-config/post-installation/) on the new machine to automatically generate ECDSA P-384 and legacy Ed25519 user/host SSH keys and insert them into `secrets/keys.nix` (or add them manually).
2. Ensure the host or user key is included in the recipient list in `secrets/secrets.nix` (both `keys.agenix.users` and `keys.agenix.systems` are included automatically in `allKeys`).
3. Re-encrypt all existing secrets on an authorized machine with access to an existing private key:
   ```bash
   just rekey # equivalent to: (cd secrets && agenix --rekey)
   ```
4. Commit and push the re-encrypted `.age` files.

---

## 3. Managed Fleet Secrets

| Secret File                | Decrypted Path                         | Scope & Permissions                                                       | Format & Consumer                                                                                                                                                                                                                                                                     |
| :------------------------- | :------------------------------------- | :------------------------------------------------------------------------ | :------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `atuin-credentials.age`    | `/run/agenix/atuin-credentials`        | Fleet-wide (`modules/secrets/default.nix`), `user:users 0400`             | Shell env file (`ATUIN_USERNAME`, `ATUIN_PASSWORD`, `ATUIN_KEY`), consumed by `atuin-auto-login` (`home/cli/atuin.nix`).                                                                                                                                                              |
| `attic-netrc.age`          | `/run/agenix/attic-netrc`              | Workstations (`modules/secrets/default.nix`), `root:users 0440`           | Read-only Attic pull JWT (`netrc-file` for `https://cache.kyle-kwong.com/homelab`, consumed by `modules/profiles/workstation/system.nix`).                                                                                                                                            |
| `attic-push-token.age`     | `/run/agenix/attic-push-token`         | Workstations (`modules/secrets/default.nix`), `root:root 0400`            | Scoped Attic push+pull JWT for `homelab` cache (separate from `runner-attic-token.age`), consumed by `attic-push` (`rebuild`, `deploy-nixos-hosts`, `update-homelab`) to push built closures asynchronously via `systemd-run`.                                                        |
| `wireguard-fw16.age`       | `/run/agenix/wireguard-fw16`           | Host-specific (`hosts/framework16/config.nix`), root-only                 | Full `wg-quick` INI config (`[Interface]`/`[Peer]`), wired via `custom.vpn.wireguard.configFile` (`modules/vpn/wireguard.nix`).                                                                                                                                                       |
| `ssh-jump-fw16.age`        | `/run/agenix/ssh-jump-fw16`            | Host-specific (`hosts/framework16/config.nix`), `user:users 0400`         | OpenSSH client config defining `jump-home` and `k8-wan` (`ProxyJump`), loaded via `Include` in `hosts/framework16/config.nix`.                                                                                                                                                        |
| `apps-glance.age`          | `/run/agenix/apps-glance`              | Host-specific (`hosts/server/ha-apps/glance.nix`), `root:root 0400`       | Glance + `glance-helper` systemd `EnvironmentFile` (`GLANCE_SECRET_KEY`, `GLANCE_ADMIN_PASSWORD`, `GITHUB_TOKEN`, `WAQI_TOKEN`, `QBIT_*`).                                                                                                                                            |
| `apps-glance-services.age` | `/run/agenix/apps-glance-services.yml` | Host-specific (`hosts/server/ha-apps/glance.nix`), `glance:glance 0400`   | Encrypted private Glance RSS widget snippet included by `hosts/server/ha-apps/glance/pages.yml`.                                                                                                                                                                                      |
| `proxy-cloudflare.age`     | `/run/agenix/proxy-cloudflare`         | Host-specific (`hosts/server/proxy/common.nix`), `root:root 0400`         | Cloudflare API token env file (`CLOUDFLARE_API_TOKEN`, `CF_DNS_API_TOKEN`) for `security.acme` DNS-01, explicit WAN `services.cloudflare-ddns` (`kyle-kwong.com`, `home.kyle-kwong.com`, `cache.kyle-kwong.com`), and `proxy-lan-wildcard-dns` (`*.kyle-kwong.com` → `192.168.50.2`). |
| `runner-gitlab.age`        | `/run/agenix/runner-gitlab`            | Host-specific (`hosts/runner/gitlab-runner.nix`), `root:root 0400`        | GitLab Runner authentication token env file (`CI_SERVER_URL`, `CI_SERVER_TOKEN`) for `services.gitlab-runner` (`home-runner`, Docker executor).                                                                                                                                       |
| `runner-gitlab-nix.age`    | `/run/agenix/runner-gitlab-nix`        | Host-specific (`hosts/runner/gitlab-runner.nix`), `root:root 0400`        | Project-locked GitLab Runner authentication token env file (`nix` tag) for `services.gitlab-runner.services.nix-runner` (`shell` executor sharing host `/nix/store`).                                                                                                                 |
| `runner-wallpaper-key.age` | `/run/agenix/runner-wallpaper-key`     | Host-specific (`hosts/runner/gitlab-runner.nix`), `root:root 0400`        | Read-only ECDSA P-384 SSH deploy key for `kylekwong/private-wallpaper` loaded via systemd `LoadCredential` into `/run/gitlab-runner/wallpaper-key` (`0400`) so `nix-runner` builds and updates the real `wallpapers` flake input natively.                                            |
| `runner-attic-token.age`   | `/run/agenix/runner-attic-token`       | Host-specific (`hosts/runner/gitlab-runner.nix`), `root:root 0400`        | Scoped Attic push+pull JWT for `homelab` cache loaded via systemd `LoadCredential` into `/run/gitlab-runner/attic-token` (`0400`) so `verify-flake` pushes built closures to `https://cache.kyle-kwong.com/homelab`.                                                                  |
| `runner-deploy-key.age`    | `/run/agenix/runner-deploy-key`        | Host-specific (`hosts/server/runner/gitlab-runner.nix`), `root:root 0400` | ECDSA P-384 SSH deploy key for push CD loaded via systemd `LoadCredential` into `/run/gitlab-runner/deploy-key` (`0400`) so `cd-deploy-servers` deploys `role = "server"` VMs on `main` pushes.                                                                                       |
| `ssh-jump-host-key.age`    | `/run/agenix/ssh-jump-host-key`        | Host-specific (`hosts/server/ssh-jump/common.nix`), `root:root 0600`      | Shared ECDSA P-384 SSH host private key mounted on `ssh-jump-1` and `ssh-jump-2` so clients connecting to VIP `192.168.50.50` (`HostKeyAlias ssh-jump`) never hit `known_hosts` mismatches on VRRP failover.                                                                          |

---

## 4. Atuin Shell History Sync Setup (`atuin-credentials.age`)

Atuin uses client-side End-to-End Encryption (E2EE) with PASETO v4 (`XChaCha20-Poly1305`). The server (`api.atuin.sh`) never sees plaintext commands. Authenticating any device requires your account credentials and a **24-word client encryption key**.

### Step 1: Register or Retrieve Your Key

- **If you need a new account**:
  Register an account via `atuin register`:
  ```bash
  atuin register -u <username> -e <email> -p <password>
  ```
  Atuin creates your account on `api.atuin.sh` and prints your **24-word encryption key**. Save this key securely.
- **If you already have an account on another machine**:
  Retrieve your existing encryption key on an already authenticated machine by running:
  ```bash
  atuin key
  ```

### Step 2: Store Credentials in Agenix

Open `secrets/atuin-credentials.age` in your editor:

```bash
cd secrets
agenix -e atuin-credentials.age
```

Fill in your account username, password, and the 24-word encryption key:

```dotenv
ATUIN_USERNAME="<your-username>"
ATUIN_PASSWORD="<your-password>"
ATUIN_KEY="word1 word2 word3 ... word24"
```

Save and exit (`:wq`). Agenix encrypts the secret to all fleet keys defined in `secrets.nix`.

### Step 3: Activate Across the Fleet

Trigger a rebuild and authenticate the current session:

```bash
nrs
atuin-auto-login # or re-login; needed once in an active session after first provisioning
```

NixOS decrypts the file to `/run/agenix/atuin-credentials`. On future logins `atuin-auto-login.service` authenticates automatically; in an already-running session where that `oneshot` service previously exited cleanly before the secret existed, run `atuin-auto-login` (or `systemctl --user restart atuin-auto-login`) once after `nrs`.

---

## 5. WAN SSH Bastion Config (`ssh-jump-fw16.age`)

To keep your DDNS hostname, custom WAN port, and target LAN IP out of Git, `framework16` loads its WAN `ProxyJump` configuration from `/run/agenix/ssh-jump-fw16` via `Include` in `hosts/framework16/config.nix`. For the Proxmox VM, `sshd`, and UniFi setup walkthrough, see [SSH Bastion & Remote ProxyJump](/nix-config/ssh-bastion/).

1. Open `secrets/ssh-jump-fw16.age` in your editor:
   ```bash
   cd secrets
   agenix -e ssh-jump-fw16.age
   ```
2. Populate the SSH config template:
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
3. Stage the encrypted file (`git add secrets/ssh-jump-fw16.age`) and rebuild (`nrs`). Both `HostKeyAlias` values reuse the pinned host keys from `secrets/keys.nix` (`keys.systems."ssh-jump"` and the active host key for `mini-pc-k8` from `keys.systems` / `keys.agenix.systems`).
