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

| Secret File             | Decrypted Path                  | Scope & Purpose                                                                          |
| :---------------------- | :------------------------------ | :--------------------------------------------------------------------------------------- |
| `smb-credentials.age`   | `/run/agenix/smb-credentials`   | Fleet-wide (`modules/secrets/default.nix`) — NAS `mount.cifs` credentials                |
| `atuin-credentials.age` | `/run/agenix/atuin-credentials` | Fleet-wide (`modules/secrets/default.nix`, `0400` user-owned) — Atuin sync & 24-word key |
| `wireguard-fw16.age`    | `/run/agenix/wireguard-fw16`    | Host-specific (`hosts/framework16/config.nix`) — WireGuard `wg-quick` INI configuration  |

---

## Key Architecture

Public keys are defined in [`keys.nix`](./keys.nix) as the single source of truth across the repository:

- **User Keys (`keys.users`)**: Individual human user keys (`~/.ssh/id_ed25519.pub`). Used to decrypt and edit secrets locally without root privileges, and imported into [`modules/core/ssh.nix`](../modules/core/ssh.nix) for fleet SSH access.
- **System Keys (`keys.systems`)**: Host machine keys (`/etc/ssh/ssh_host_ed25519_key.pub`). Used by systemd / root to autonomously decrypt system secrets at boot time, and imported into [`modules/core/ssh.nix`](../modules/core/ssh.nix) to populate `programs.ssh.knownHosts`.

Secrets in [`secrets.nix`](./secrets.nix) are encrypted to **both** user and system keys so you can edit them comfortably as an unprivileged user while NixOS decrypts them at boot.

---

## Common Workflows

### Edit an Existing Secret

```bash
cd secrets
agenix -e <secret-name>.age
```

### Create a New Secret

1. Add the secret and allowed recipient keys (both user and system keys, or `allKeys`) to [`secrets.nix`](./secrets.nix):
   ```nix
   "my-secret.age".publicKeys = [
     keys.users.framework16
     keys.systems.framework16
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

1. Run `post-install` on the new machine to generate user and host SSH keys and insert them into [`keys.nix`](./keys.nix) (or add them manually).
2. Ensure the host or user key is in the recipient list in [`secrets.nix`](./secrets.nix) (both `keys.users` and `keys.systems` are included automatically in `allKeys`).
3. Re-encrypt all secrets on an authorized machine with access to an existing private key:
   ```bash
   just rekey # equivalent to: (cd secrets && agenix --rekey)
   ```

---

## Atuin History Sync Quick Reference (`atuin-credentials.age`)

Atuin auto-authenticates on login via `atuin-auto-login.service` when `/run/agenix/atuin-credentials` is present (in an already-active session after first provisioning with `nrs`, run `atuin-auto-login` once). Expected format:

```env
ATUIN_USERNAME="<your-username>"
ATUIN_PASSWORD="<your-password>"
ATUIN_KEY="word1 word2 word3 ... word24"
```

_(Retrieve your 24-word key on an existing machine using `atuin key`, or create an account with `atuin register`)._

---

## Documentation

For full secret format details and the complete Atuin registration/activation walkthrough, refer to the online guide:

📖 **[Secret Management with Agenix Documentation](https://nix.kyle-kwong.com/nix-config/secrets/)**
