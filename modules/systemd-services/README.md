# Systemd Services & Timers (`modules/systemd-services/`)

This directory contains standalone NixOS systemd background services and scheduled timer units that do not belong to domain-specific modules (such as `sunshine/`, `vpn/`, or `wireless/`).

---

## Directory Taxonomy

```text
modules/systemd-services/
├── default.nix                 # Imports active systemd service modules
├── flake-update-verifier.nix   # Overnight flake update MR build verification and auto-merge service
├── git-auto-sync.nix           # Scheduled Git auto-commit and sync service for asset/notes repositories
└── README.md                   # Directory overview and unit index
```

---

## Units

| Unit                        | Scope                 | Type                    | Description                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                           |
| :-------------------------- | :-------------------- | :---------------------- | :------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| **`flake-update-verifier`** | User (`systemd.user`) | Timer + Oneshot Service | Runs hourly overnight (`03:00–07:00`, `RandomizedDelaySec = 15m`, `Persistent = false`, idle CPU/IO `Nice = 19`) on workstations (`mini-pc-k8`) via `custom.systemd-services.flake-update-verifier.enable`. Rebases open dependency MRs onto `main`, build-tests all physical host closures (excluding `installer`), caches failed SHAs (`~/.cache/flake-update-verifier/last_failed_sha`) to avoid repeat failures, labels failed MRs with `build-error` + error excerpts, appends deduplicated `dix` diffs, and squash-merges via `glab`. Requires `glab` auth, `~/nix-config`, and `SSH_AUTH_SOCK=%t/gcr/ssh`.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                     |
| **`git-auto-sync-<name>`**  | User (`systemd.user`) | Timer + Oneshot Service | Enabled fleet-wide by default via `custom.systemd-services.git-auto-sync`. Runs daily (`Persistent = true`, `RandomizedDelaySec = 15m`, idle CPU/IO `Nice = 19`) for each enabled entry in `custom.systemd-services.git-auto-sync.repositories` (defaults: `private-wallpaper` → `~/Projects/private-wallpaper`, `dev-notes` → `~/Projects/dev-notes`, `flake-templates` → `~/Projects/flake-templates` (`pullOnly`), `nix-docs` → `~/Projects/nix-docs` (`pullOnly`)). Skips missing repos, detached HEADs, active rebase/merge/cherry-pick/revert/bisect states, lock contention, and unreachable remotes gracefully with exit `0` (keeping systemd units healthy); runs `git pull --rebase --autostash`, commits dirty changes (`sync(<scope>): <commitMessage> <timestamp>`, default `automated sync`), and pushes unpushed commits using `SSH_AUTH_SOCK=%t/gcr/ssh`. Setting `pullOnly = true` (or passing `-p` / `--pull-only` to `git-auto-sync`) restricts syncing to `git pull --no-rebase --ff-only --no-autostash` without staging, committing, or pushing. Rebase conflicts (`git rebase --abort`) and non-fast-forward `pullOnly` divergences exit `1` without altering working state. Host/user configs can add, override, or disable repositories (`.enable = false`). |

## Quick Commands

```bash
# Run git-auto-sync manually or list enabled repositories
git-auto-sync --list
git-auto-sync                         # Sync all enabled repositories
git-auto-sync dev-notes               # Sync a single repository
git-auto-sync -p dev-notes            # Fast-forward pull only (-p / --pull-only)

# Inspect git-auto-sync timer/service status and logs
systemctl --user list-timers 'git-auto-sync-*'
journalctl --user -u 'git-auto-sync-*' -n 50 --no-pager

# Force-run flake-update-verifier interactively (bypasses failed-SHA cache)
nverify     # or: just verify

# Inspect flake-update-verifier timer/service status and logs
systemctl --user status flake-update-verifier.timer flake-update-verifier.service
journalctl --user -u flake-update-verifier.service -n 50 --no-pager
```

---

## Documentation

For the full overnight verification architecture and modular NixOS conventions, refer to the online guides:

📖 **[Split CI Architecture](https://nix.kyle-kwong.com/nix-config/split-ci/)**  
📖 **[NixOS System Modules Documentation](https://nix.kyle-kwong.com/nix-config/modules/)**
