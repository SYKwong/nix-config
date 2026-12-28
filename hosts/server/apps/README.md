# Non-HA Stateful Apps VM (`apps` — Dormant Template)

`hosts/server/apps/default.nix` is kept as a dormant template reserving **`192.168.50.20/24`** (VM ID `50020`) for future **non-HA stateful apps** (such as Vaultwarden or other local-DB Podman workloads that cannot safely run active/backup across independent nodes).

Stateless / HA-capable dashboards (Glance, Gatus) live on the **`ha-apps-1` / `ha-apps-2`** VM pair under [`../ha-apps/`](../ha-apps/).

## Re-enabling `apps`

1. Re-add `apps` (`role = "server"`, `username = "apps"`, `domain = "home.arpa"`) to `outputs.nix` and `"apps.home.arpa" = "192.168.50.20";` to `hosts/server/dns/common.nix`.
2. Provision with `just provision-vm --cores 2 --memory 2048 --disk 32G apps`, tag it `no-migrate` in Proxmox, and register its host keys in `secrets/keys.nix`.
