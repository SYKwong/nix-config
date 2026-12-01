# Systemd Services & Timers (`modules/systemd-services/`)

This directory contains standalone NixOS systemd background services and scheduled timer units that do not belong to domain-specific modules (such as `sunshine/`, `vpn/`, or `wireless/`).

---

## Directory Taxonomy

```text
modules/systemd-services/
├── default.nix                 # Imports active systemd service modules
├── flake-update-verifier.nix   # Overnight flake update MR build verification and auto-merge service
└── README.md                   # Directory overview and unit index
```

---

## Units

| Unit                        | Scope                 | Type                    | Description                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                       |
| :-------------------------- | :-------------------- | :---------------------- | :---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **`flake-update-verifier`** | User (`systemd.user`) | Timer + Oneshot Service | Runs hourly overnight (`03:00–07:00`, `RandomizedDelaySec = 15m`, `Persistent = false`, idle CPU/IO `Nice = 19`) on workstations (`mini-pc-k8`) via `custom.systemd-services.flake-update-verifier.enable`. Rebases open dependency MRs onto `main`, build-tests all physical host closures (excluding `installer`), caches failed SHAs (`~/.cache/flake-update-verifier/last_failed_sha`) to avoid repeat failures, labels failed MRs with `build-error` + error excerpts, appends deduplicated `dix` diffs, and squash-merges via `glab`. Requires `glab` auth, `~/nix-config`, and `SSH_AUTH_SOCK=%t/gcr/ssh`. |

## Quick Commands

```bash
# Force-run interactively (bypasses failed-SHA cache)
nverify     # or: just verify

# Inspect timer/service status and logs
systemctl --user status flake-update-verifier.timer flake-update-verifier.service
journalctl --user -u flake-update-verifier.service -n 50 --no-pager
```

---

## Documentation

For the full overnight verification architecture and modular NixOS conventions, refer to the online guides:

📖 **[Split CI Architecture](https://nix.kyle-kwong.com/nix-config/split-ci/)**  
📖 **[NixOS System Modules Documentation](https://nix.kyle-kwong.com/nix-config/modules/)**
