---
title: Adoption & Forking Guide
description: Automated repository sanitization, host bootstrapping, hardware selection, and forking workflow for new users.
---

If you are browsing this repository and want to adopt or fork this configuration for your own machines, **do not run `install-nixos` against the existing host profiles directly**.

The existing host profiles (`framework16`, `mini-pc-k8`) reference persistent hardware drive IDs (`/dev/disk/by-id/...`), custom NAS network mounts, and private cryptographic keys to decrypt `secrets/*.age`. Attempting to build or install them on other machines will fail with decryption or missing drive errors.

---

## 1. Why Fork First?

Before cloning or bootstrapping, **fork this repository to your own GitLab or GitHub account**.

Forking first ensures that [`post-install`](/nix-config/post-installation/) can seamlessly complete post-installation onboarding:

1. **Dynamic SSH Remote:** Automatically rebinds your git remote origin from HTTPS to SSH (`git@<forge>:<your-username>/nix-config.git`).
2. **Key Enrollment (`--auth` / `--auth-only`):** Optionally authenticates with your personal GitHub or GitLab account (`gh` / `glab`) and uploads your new machine's user SSH public key.
3. **Clean Push Workflow:** Lets you commit and push your machine's probed hardware configuration (`hosts/<hostname>/hardware-configuration.nix`) and updated `secrets/keys.nix` (`git lazy "..."`) directly back to your own repository without permission errors.

---

## 2. GitHub Fork Configuration (Actions & Permissions)

If your fork or mirror is hosted on GitHub, GitHub enforces strict security restrictions on newly created repositories and forks. To ensure that the automated ISO builder ([`.github/workflows/build-iso.yml`](https://gitlab.com/kylekwong/nix-config/-/blob/main/.github/workflows/build-iso.yml)) executes successfully, configure these settings in your GitHub repository (documentation deployment is handled separately by `SYKwong/nix-docs`):

### A. Enable Workflows on your Fork

By default, GitHub disables Actions on forked repositories to prevent unintended runner usage:

1. Navigate to the **Actions** tab in your fork (`https://github.com/<your-username>/nix-config/actions`).
2. Click the green button: **"I understand my workflows, go ahead and enable them"**.

### B. Action Execution Policy (Allowed Actions)

The repository adheres to the principle of least privilege, restricting execution to official GitHub actions and an explicit third-party vendor allowlist:

1. Navigate to **Settings** → **Actions** → **General**.
2. Under **Actions permissions**, select **"Allow select actions and reusable workflows"**.
3. Check **"Allow actions created by GitHub"** (permits official actions like `actions/checkout` and `actions/upload-artifact`).
4. In the **"Allow specified actions and reusable workflows"** text box, enter the repository's exact pattern allowlist:
   ```text
   cachix/*,
   softprops/*,
   ```
5. Click **Save**.

### C. Grant Workflow Write Permissions

The installer ISO workflow compiles the ISO and publishes it to your fork's GitHub Releases, which requires write access to repository contents:

1. In **Settings** → **Actions** → **General**, scroll down to **Workflow permissions**.
2. Select **Read and write permissions**.
3. Click **Save**.

> [!WARNING]
> If repository workflow permissions remain set to the default _Read repository contents permission_, `build-iso.yml` will compile the ISO but fail at the release upload step with `Resource not accessible by integration (HTTP 403)`.

### Workflow Capabilities & Required Permissions Matrix

| Workflow                | File                                                                                                                     | Key Actions                                                                           | Required Permissions | Function                                                                                                                                                               |
| :---------------------- | :----------------------------------------------------------------------------------------------------------------------- | :------------------------------------------------------------------------------------ | :------------------- | :--------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **Build Installer ISO** | [`.github/workflows/build-iso.yml`](https://gitlab.com/kylekwong/nix-config/-/blob/main/.github/workflows/build-iso.yml) | `cachix/install-nix-action`, `actions/upload-artifact`, `softprops/action-gh-release` | `contents: write`    | Builds live installer ISO on monthly cron, installer pushes to `main`, or manual dispatch; uploads a 30-day artifact and publishes dated+SHA `.iso`/`.sha256` releases |

---

## 3. Automated Adoption (`adopt.sh`)

An automated adoption script ([`adopt.sh`](https://gitlab.com/kylekwong/nix-config/-/blob/main/adopt.sh)) is provided at the repository root to sanitize the codebase and bootstrap your machine profile in a single command.

```bash
# 1. Clone YOUR fork of the repository (GitHub or GitLab):
git clone https://github.com/<your-username>/nix-config.git  # or https://gitlab.com/<your-username>/nix-config.git
cd nix-config

# 2. Run adopt.sh to sanitize the repository and scaffold your machine:
./adopt.sh <your-hostname> <your-username> [--laptop | --desktop] [--luks]

# 3. Verify or edit your drive ID in hosts/<your-hostname>/disko.nix:
#    device = "/dev/disk/by-id/..." (discover via: ls -l /dev/disk/by-id/)

# 4. Commit and push your adopted setup back to your fork:
git add .
git commit -m "feat: adopt configuration for <your-hostname>"
git push origin main
```

### Script CLI Options

| Flag               | Description                                                                                                                                                                                      |
| :----------------- | :----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `<hostname>`       | **Required**. Target machine hostname (e.g. `workstation`, `thinkpad`).                                                                                                                          |
| `<username>`       | **Required**. Primary user account name (e.g. `alice`).                                                                                                                                          |
| `--laptop`         | Enables laptop profile sleep/hibernation hooks (`modules/profiles/workstation/laptop/sleep.nix`; does not add `ppd.nix`).                                                                        |
| `--desktop`        | Enables desktop workstation profile (_default_; note: defaults Wi-Fi off via `modules/profiles/workstation/desktop/wireless-config.nix`, overridable with `custom.wireless.wifi.enable = true`). |
| `--luks`           | Configures LUKS disk encryption with TPM2 auto-unlock and a `16G` swapfile in `disko.nix` (does not auto-add Lanzaboote; resize swap for >16GB RAM hibernation).                                 |
| `--disk <path>`    | Pre-configures persistent drive device path in `disko.nix`.                                                                                                                                      |
| `--remote <url>`   | Sets the git remote `origin` to your fork repository URL.                                                                                                                                        |
| `--keep-reference` | Preserves the author's host configs under `hosts/_reference/` for reference.                                                                                                                     |
| `-h`, `--help`     | Displays CLI usage and exits.                                                                                                                                                                    |

### What `adopt.sh` Automates

1. **Purges Inaccessible Secrets**: Removes all `secrets/*.age`, empties `modules/secrets/default.nix` (`age.secrets = { };`), and resets `secrets/keys.nix` and `secrets/secrets.nix`, preventing Agenix evaluation errors.
2. **Removes Private Network Shares**: Deletes personal NFSv4 NAS modules (`networkshare.nix`) and unlinks them from `modules/profiles/workstation/desktop` and `modules/profiles/workstation/laptop`.
3. **Sanitizes Git Config**: Strips the author's forge-specific Git email includes from `home/cli/git.nix`.
4. **Substitutes Private Wallpapers**: Replaces the private wallpaper repository input in `flake.nix` with the public repository (`Wallpaper.git`) and runs `nix flake lock --update-input wallpapers` if `nix` is installed locally (otherwise run it once Nix is available).
5. **Scaffolds Target Host**: Removes (or archives under `hosts/_reference/` with `--keep-reference`) existing host directories (`framework16`, `mini-pc-k8`, `apps`, `proxy`, `runner`, `ssh-jump`, `unifi`) and generates `hosts/<your-hostname>/` containing `default.nix`, `disko.nix` (encrypted LUKS or unencrypted Btrfs), and a valid `{ }` stub `hardware-configuration.nix`.
6. **Registers Host in `outputs.nix`**: Updates the `hosts` set with `<your-hostname>` and `<your-username>` importing the chosen form factor module and commented hardware tuning templates.

> [!NOTE]
> `adopt.sh` uses portable POSIX/Bash tools and does not require Nix (though `flake.lock` is only refreshed automatically when `nix` is present). It can be run on Linux, macOS, or WSL prior to flashing installation media, and all generated Nix files are pre-formatted to repository standards.

> [!IMPORTANT]
> **Manual review after `adopt.sh`**: A few personal preferences are not rewritten automatically and should be adjusted for your environment before building: `modules/core/nix.nix` (`time.timeZone`), `hosts/installer/default.nix` (embedded ISO `origin` URL if building your own custom ISO), `modules/systemd-services/git-auto-sync.nix` (`repositories` paths — note that uncloned default paths skip gracefully with exit `0` and will not fail systemd timers until customized or disabled), `home/desktop/noctalia.nix` (per-host display scaling, default wallpaper, and `git_sync` repo paths), and `home/ai/antigravity.nix` (trusted `projectRepos`).

---

## 4. Hardware Tuning with `nixos-hardware`

Hardware configurations benefit from vendor-tested kernel parameters, microcode updates, and power profiles provided by [NixOS/nixos-hardware](https://github.com/NixOS/nixos-hardware).

### Finding an OEM Device Profile

Browse the `nixos-hardware` repository. Directory paths map directly to flake module attributes by replacing slashes `/` with hyphens `-`:

- Directory `framework/16-7040-amd/` → `inputs.nixos-hardware.nixosModules.framework-16-7040-amd`
- Directory `lenovo/thinkpad/t14/amd/gen3/` → `inputs.nixos-hardware.nixosModules.lenovo-thinkpad-t14-amd-gen3`
- Directory `dell/xps/15-9500/` → `inputs.nixos-hardware.nixosModules.dell-xps-15-9500`

Add the module attribute directly to `extraModules` in [`outputs.nix`](/nix-config/architecture/#centralized-outputsnix).

### What to Include If There Is No Device Profile

If your machine is a custom desktop, a mini PC (such as the GMKtec NucBox K8 Plus in this fleet), or an unlisted laptop, compose the appropriate generic component modules under `extraModules` in [`outputs.nix`](/nix-config/architecture/#centralized-outputsnix):

- **Processor (CPU)**:
  - AMD:
    ```nix
    inputs.nixos-hardware.nixosModules.common-cpu-amd
    inputs.nixos-hardware.nixosModules.common-cpu-amd-pstate # Recommended for Ryzen Zen 2+
    ```
  - Intel:
    ```nix
    inputs.nixos-hardware.nixosModules.common-cpu-intel
    inputs.nixos-hardware.nixosModules.common-cpu-intel-pstate
    ```
- **Graphics (GPU)**:
  - AMD: `inputs.nixos-hardware.nixosModules.common-gpu-amd`
  - Intel: `inputs.nixos-hardware.nixosModules.common-gpu-intel`
  - Nvidia: `inputs.nixos-hardware.nixosModules.common-gpu-nvidia`
- **Storage & Form Factor**:
  - Desktop with NVMe / SATA SSD: `inputs.nixos-hardware.nixosModules.common-pc-ssd`
  - Laptop with NVMe / SATA SSD: `inputs.nixos-hardware.nixosModules.common-pc-laptop-ssd`

### Operating Without `nixos-hardware`

Configuring `nixos-hardware` modules is optional. Even if omitted, `install-nixos` automatically probes your system hardware and generates a fully bootable kernel and driver configuration in `hosts/<your-hostname>/hardware-configuration.nix`.

---

## 5. Modules with Secret References

Even after `adopt.sh` clears system-level secrets, one user-space module references a runtime secret file:

| Module                                                                                                    | Runtime Secret Path             | Impact & Recommended Action                                                                                                                      |
| :-------------------------------------------------------------------------------------------------------- | :------------------------------ | :----------------------------------------------------------------------------------------------------------------------------------------------- |
| [`home/cli/atuin.nix`](/nix-config/home-manager/#7-shell-history--smart-suggestions-atuin--atuin-to-fish) | `/run/agenix/atuin-credentials` | `atuin-auto-login` is skipped cleanly. Authenticate manually via `atuin login` or create your own secret with `agenix -e atuin-credentials.age`. |

---

## 6. Continuous Integration & The Split CI Architecture

This repository uses a **split CI architecture** by design:

- **GitLab CI ([`.gitlab-ci.yml`](https://gitlab.com/kylekwong/nix-config/-/blob/main/.gitlab-ci.yml))**: Serves as the primary, authoritative CI engine for the fleet. It runs system-level flake validations (`nix flake check`), tree formatting enforcement (`nix fmt`), automated `flake.lock` update bots with merge request creation, weekly rollback tagging (`create-weekly-stable`), and docs dispatch (`notify-docs`).
- **External Docs Deployment (`SYKwong/nix-docs`)**: Documentation is built and deployed to Cloudflare (Workers / Pages) by the unified `SYKwong/nix-docs` repository (triggered via `notify-docs` in `.gitlab-ci.yml`).

> [!NOTE]
> The primary motivation for this dual-forge design is **uninterrupted merge availability**: GitHub Actions frequently experiences outages and degraded runner queues that block PR merges when branch protections require CI checks to pass. Running core evaluations on GitLab CI ensures fleet merges are never blocked by GitHub downtime, while GitHub Actions is used strictly for non-critical installer ISO builds and wiki deployment. See [Split CI Architecture](/nix-config/split-ci/) for the detailed breakdown.

```mermaid
flowchart LR
    dev["Local Development<br/>(git push)"] --> gitlab["GitLab Repository<br/>(Primary Source of Truth)"]
    subgraph gitlab_ci ["GitLab CI Pipeline"]
        gitlab --> test["verify-flake<br/>(nix fmt & flake check)"]
        gitlab --> lock_bot["update-flake-mr<br/>(daily automated lock updates)"]
        gitlab --> stable["create-weekly-stable<br/>(weekly rollback tags)"]
        gitlab -- "docs/** on main" --> dispatch["notify-docs<br/>(dispatch to SYKwong/nix-docs)"]
    end
    dispatch -. "docs-updated" .-> nix_docs["SYKwong/nix-docs<br/>(Deploy to Cloudflare)"]
```

### Reproducing the Split CI Setup (GitLab Primary + GitHub Read-Only Mirror)

If you want to maintain this setup—keeping the reliability of GitLab CI for system checks while leveraging Cloudflare + `nix-docs` for static wiki hosting—follow these steps:

#### Step 1: Create Repositories on Both Forges

1. Create your main private or public repository on **GitLab** (e.g. `gitlab.com/<your-username>/nix-config`).
2. Create an empty repository with the same name on **GitHub** (e.g. `github.com/<your-username>/nix-config`). Do not initialize it with a README or license.

#### Step 2: Generate a GitHub Fine-Grained Personal Access Token (PAT)

GitLab needs write permissions to push branches and tags to your GitHub repository. Using a **fine-grained personal access token** is recommended for long-lived credentials because it follows the principle of least privilege, restricting access solely to the mirror repository:

1. On GitHub, navigate to **Settings** → **Developer Settings** → **Personal Access Tokens** → **Fine-grained tokens**.
2. Click **Generate new token**.
3. **Token name**: `GitLab Mirror Push`.
4. **Expiration**: Select your preferred duration (e.g. 1 year or custom date).
5. **Repository access**: Select **Only select repositories**, then choose your `nix-config` repository.
6. **Permissions**: Expand **Repository permissions** and set:
   - **Contents**: Select **Read and write** (permits GitLab to push commits, branches, and tags).
   - _(Note: **Metadata** (read-only) is automatically selected by GitHub)._
7. Click **Generate token** and copy the resulting `github_pat_...` string.

> [!TIP]
> Fine-grained tokens are significantly safer than classic tokens because they cannot access any of your other GitHub repositories or account settings if ever compromised.

#### Step 3: Configure Push Mirroring on GitLab

1. On GitLab, open your repository and go to **Settings** → **Repository**.
2. Expand the **Mirroring repositories** section.
3. Configure the mirror:
   - **Git repository URL**: `https://<your-github-username>@github.com/<your-github-username>/nix-config.git`
   - **Mirror direction**: Select **Push**.
   - **Authentication method**: Select **Password**.
   - **Password / Personal Access Token**: Paste the GitHub PAT from Step 2.
   - **Keep divergent refs**: Leave unchecked.
4. Click **Mirror repository**.
5. Click the refresh / sync icon under **Mirrored repositories** to trigger the initial push mirror to GitHub.

#### Step 4: Configure Documentation Dispatch & Sync (`nix-docs`)

1. Host your Astro Starlight site in a dedicated docs repository (like `SYKwong/nix-docs`) connected to Cloudflare (`CLOUDFLARE_API_TOKEN` and `CLOUDFLARE_ACCOUNT_ID` secrets for `cloudflare/wrangler-action`, or native Cloudflare Pages Git integration).
2. Create a fine-grained GitHub PAT with **Contents: Read and write** on that docs repository and save it in GitLab **Settings → CI/CD → Variables** as `GITHUB_DOCS_TOKEN` (masked and protected).
3. Update the `notify-docs` URL in `.gitlab-ci.yml` to your docs repository's `/dispatches` endpoint. Whenever changes to `docs/**` land on `main` (or on `nix-docs`'s scheduled fallback cron), `nix-docs` pulls the latest `docs/` from `nix-config`, commits any synced changes into its own tree, and deploys to Cloudflare.

#### Step 5: Enforce Read-Only Hygiene on GitHub

To prevent split-brain states and merge conflicts:

- Add a short note to your GitHub repository description: `[Read-Only Mirror] Primary development on GitLab: https://gitlab.com/<your-username>/nix-config`.
- Only push locally to your GitLab remote (`git remote set-url origin git@gitlab.com:<your-username>/nix-config.git`). GitLab will automatically mirror all commits and tags to GitHub.

#### Step 6: Optional Local AI MR Review Comments (`GITLAB_AI_TOKEN`)

To allow the non-blocking `ai-review`, `ai-triage-*`, and `monthly-audit` jobs (`.gitlab/ai-review.py`, `.gitlab/monthly-audit.py`) to post and update MR comments and audit issues (instead of logging output only to the job trace):

1. In GitLab (**Settings** → **Access Tokens**), create a **Project Access Token** (or a Personal Access Token if on a plan without project tokens) with role **Developer** and scope **`api`**.
2. In **Settings** → **CI/CD** → **Variables**, add:
   - **Key**: `GITLAB_AI_TOKEN`
   - **Value**: `<token>`
   - **Flags**: Check **Masked**; leave **Protected** unchecked so the variable is available on merge request branches.

---

### Alternatives: Edge Hosting & Single-Forge Workflows

If you prefer not to rely on GitHub Actions or maintain accounts across two git forges, consider these alternatives:

#### 1. Cloudflare Pages (Recommended Edge Alternative)

Rather than using GitHub Actions for your dedicated `nix-docs` Starlight repository, you can connect `nix-docs` directly to **Cloudflare Pages**:

- **Benefits**: Unlimited edge bandwidth (Cloudflare), automated preview deployments, zero GitHub Actions dependencies, and complete immunity to GitHub Actions outages.
- **Build Configuration** (in `nix-docs`):
  - **Build command**: `npm run build`
  - **Output directory**: `dist`
  - **Environment variables**: `NODE_VERSION=22`

#### 2. GitLab Only (GitLab CI + GitLab Pages)

If you prefer to host docs directly from GitLab without an external Starlight repo, add an Astro Starlight setup for `docs/` and deploy via native **GitLab Pages** with a `pages` job in `.gitlab-ci.yml`.

#### 3. GitHub Only (GitHub Actions for Checks & Pages)

- Delete `.gitlab-ci.yml`.
- Add a GitHub Actions workflow (e.g. `.github/workflows/check.yml`) utilizing `determinate-nix-action` to run `nix flake check` and `nix fmt -- --fail-on-change` on pull requests.
- Add a docs deployment workflow if hosting docs in-tree instead of `SYKwong/nix-docs`.
- _(Warning: PR merges may be blocked whenever GitHub Actions experiences platform downtime)._

---

## 7. Next Steps: Installing the System

Once your adopted configuration is committed and pushed to your fork:

1. Boot into the NixOS Live USB.
2. Proceed to the [System Installation Guide](/nix-config/installation/) to prepare disk partitions and run `install-nixos`.
