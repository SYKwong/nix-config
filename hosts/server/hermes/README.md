# Hermes Agent VM (`hosts/server/hermes/`)

Dedicated, isolated Proxmox KVM guest (`VM 50041`, `192.168.50.41/24`) running Nous Research's **Hermes Agent** Discord personal assistant backed by local `qwen4` on [`ai.home.arpa:8080`](../ai/default.nix).

## Isolation & Security Model

- Runs in its own KVM VM with zero cluster SSH keys (`runner`, Proxmox, TrueNAS, or workstations).
- The gateway service runs as unprivileged system user `hermes-svc` (not in `wheel`, no `sudo`) with systemd `ProtectSystem=strict`, `NoNewPrivileges=true`, `PrivateTmp=true`, and write access restricted strictly to `/var/lib/hermes` and `/var/lib/hermes/workspace`.
- Discord access is **fail-closed** via `DISCORD_ALLOWED_USERS` inside `/run/agenix/hermes-discord`.
- Persona, Discord formatting, memory discipline, and prompt-injection boundaries are declared in [`SOUL.md`](./SOUL.md) (deployed to `/var/lib/hermes/.hermes/SOUL.md` via `hermesHomeFiles`).

## Secret Format (`secrets/hermes-discord.age`)

Create and edit via `cd secrets && agenix -e hermes-discord.age`:

```dotenv
DISCORD_BOT_TOKEN=<bot-token-from-discord-developer-portal>
DISCORD_ALLOWED_USERS=<your-numeric-discord-user-id>
# Optional default channel ID for cron delivery (or run /set-home in Discord):
# DISCORD_HOME_CHANNEL=<channel-id>
```

## Provisioning & First-Time Bring-Up

1. Create `secrets/hermes-discord.age` locally (initially encrypted to workstation keys).
2. Provision the VM on Proxmox (e.g. `pve-n150` or `pve-aix1pro`):
   ```bash
   just provision-vm --proxmox-host pve-n150 --cores 2 --memory 4096 --disk 32G hermes
   ```
3. Register `hermes`'s ECDSA P-384 (`systems.hermes`) and Ed25519 (`agenix.servers.hermes`) host keys in `secrets/keys.nix`, rekey secrets, and deploy:
   ```bash
   just rekey
   just deploy hermes
   ```
4. Verify gateway startup and Discord connection:
   ```bash
   ssh hermes 'systemctl status hermes-agent.service --no-pager'
   ssh hermes 'journalctl -u hermes-agent.service -n 50 --no-pager'
   ```

- **See also:** [Fleet Hosts & Hardware Inventory](https://nix.kyle-kwong.com/nix-config/hosts/)
