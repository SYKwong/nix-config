---
title: Post-Installation & Onboarding
description: Onboarding steps for TPM2 hardware enrollment, SSH keys, repository remotes, and agenix secrets.
---

Following an automated installation via `install-nixos`, complete the onboarding steps to configure cryptographic hardware bindings, SSH keys, repository remotes, and agenix secrets.

---

## Initial Boot

1. If using **LUKS + Secure Boot (Lanzaboote)**:
   - On the first boot in Setup Mode, Lanzaboote automatically generates/enrolls Secure Boot keys and triggers an automatic reboot (`autoGenerateKeys` + `autoEnrollKeys.autoReboot`).
   - On that reboot, enter BIOS setup, re-enable **Secure Boot**, and save and exit.
2. At the boot prompt, unlock the system using your manual LUKS password (if prompted).
3. Log in with your user credentials.

---

## Running `post-install`

The declarative onboarding script is pre-installed globally across all fleet workstations:

```bash
post-install
```

### What `post-install` Does Automatically (Hands-off):

- **Converts Git Remote:** Converts `origin` from HTTPS to SSH (e.g. `git@gitlab.com:<your-username>/nix-config.git` or GitHub equivalent based on your clone URL).
- **Seeds Dolphin State:** Copies `config/kde/dolphin/dolphinstaterc` to `~/.local/state/dolphinstaterc` if absent (skipped under `--auth-only`).
- **Enrolls TPM2:** Automatically runs `systemd-cryptenroll` against PCR 7 (`--tpm2-device=auto --tpm2-pcrs=7`) if a LUKS container (`/dev/disk/by-partlabel/disk-main-luks`) and TPM2 device are detected — prompts for your `sudo` and LUKS passwords (automatically skipped on unencrypted storage).
- **Generates SSH Keys:** Creates ed25519 keys for both the host (`/etc/ssh/ssh_host_ed25519_key`) and the user (`~/.ssh/id_ed25519`) if they do not exist.
- **Registers Public Keys & Attempts Rekey:** Injects the newly generated public keys into `secrets/keys.nix` under the current hostname and attempts `agenix --rekey` (printing fallback rekey instructions if this host is not yet authorized).

---

## Interactive Service Authentication (`--auth`)

To authenticate command-line services and automatically register your new user SSH key with remote providers, run:

```bash
post-install --auth-only
```

_(Or run `post-install --auth` / `-a` during initial setup; `-A` is shorthand for `--auth-only`, and `NIX_CONFIG_DIR` overrides the default repository path. Uploading your SSH key via `--auth`/`--auth-only` or your forge's web UI is required before `git push` / `git lazy` will work over SSH.)_

This interactive flow handles:

1. **Atuin Shell History Sync**: Checks login status and runs `atuin-auto-login` if `/run/agenix/atuin-credentials` is present (otherwise prints a reminder to rekey secrets). See the [Atuin Secret Setup](/nix-config/secrets/#4-atuin-shell-history-sync-setup-atuin-credentialsage) guide for instructions on registering or obtaining your 24-word encryption key.
2. **GitHub CLI (`gh`)**: Authenticates via web session and uploads your public SSH key to your GitHub account.
3. **GitLab CLI (`glab`)**: Authenticates via web session and uploads your public SSH key to your GitLab account (enabling git SSH push/pull access immediately).
4. **NordVPN**: Triggers interactive login and configures `lan-discovery on` and `tray off`.

### Additional Manual Post-Onboarding Steps

- **Wallpapers**: Bootstrapped with an in-tree bundled wallpaper (`wallpaper/Exodus-by-dpcdpc11.png`) on initial installation, and managed declaratively as a flake input (`inputs.wallpapers`). When using a private SSH wallpaper repository, running `nrs` after GitLab SSH authentication automatically populates the full wallpaper repository into `/nix/store`. Once cloned locally at `~/Projects/private-wallpaper`, `git-auto-sync` automatically pulls, commits, and pushes repository changes daily (`update-wallpaper` / `nwall` updates `flake.lock` and rebuilds).
- **Antigravity Cross-Machine Memory (`dev-notes`)**: Clone your private notes repository to enable cross-machine agent learning:
  ```bash
  git clone git@gitlab.com:<your-username>/dev-notes.git ~/Projects/dev-notes
  ```
  Antigravity CLI automatically pulls updates at session start and pushes learned notes on session completion, backed by a daily `git-auto-sync` fallback timer. See the [Antigravity Agent Memory Guide](/nix-config/home-manager/#9-antigravity-agent-memory--just-in-time-sync-homeaiantigravitynix) for details.
- **Optional `git-auto-sync` Repositories**: All default `git-auto-sync` repositories (`private-wallpaper`, `dev-notes`, `flake-templates`, `homelab-docs`, `nix-docs`) skip gracefully with exit `0` until cloned locally, so newly onboarded hosts stay clean with zero failed systemd units.

---

## Fleet Rekeying & Secret Propagation

Because secrets are encrypted with public keys in `secrets/keys.nix`, the new machine's keys must be pushed to git, rekeyed from an existing authorized machine, and pulled back down:

### 1. On the New Machine:

Commit and push the generated `hardware-configuration.nix` and updated `secrets/keys.nix`:

```bash
git lazy "feat(<host_name>): add host keys and hardware configuration"
```

### 2. On an Authorized Machine (e.g. `framework16`):

Pull the changes, re-encrypt the agenix secrets with the new host's public key, and push:

```bash
git pull
just rekey # equivalent to: cd secrets && agenix --rekey
git lazy "chore(secrets): rekey secrets for <host_name>"
```

### 3. Back on the New Machine:

Pull the re-encrypted secret files and trigger a system rebuild:

```bash
git pull
nrs
```

Your new machine is now fully provisioned and synchronized with the fleet.
