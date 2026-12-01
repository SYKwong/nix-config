---
title: Sunshine Streaming & Tablet Display
description: Low-latency Sunshine streaming server, zero-touch tablet virtual display, and on-demand idle watchdog.
---

Provides a self-hosted [Sunshine](https://github.com/LizardByte/Sunshine) game and desktop streaming server for use with [Moonlight](https://moonlight-stream.org/) clients (such as Android tablets, phones, handheld consoles, or secondary PCs).

---

## Capabilities & Architecture

- **Hardware-Accelerated Encoding**: Automatically leverages GPU hardware encoding (VA-API on AMD Radeon GPUs) for ultra-low latency, high-framerate streaming (up to 120 FPS / 4K / HDR).
- **Direct Wayland Capture (`capture = wlr`)**: Configured to use `wlr-screencopy-unstable-v1` DMA-BUF capture directly with Hyprland. Bypasses XDG Desktop Portal screencast prompts, preventing interactive `hyprland-share-picker` dialogs from appearing upon systemd user service startup.
- **Default-Enabled Across Fleet**: Registered in common system modules (`outputs.nix`) and enabled by default (`custom.sunshine.enable = true`).
- **Autostart Control**: Runs automatically upon graphical login (`custom.sunshine.autoStart = true`). Can be toggled to `false` per-host if on-demand startup is preferred.
- **Firewall Integration**: Automatically provisions open TCP (`47984, 47989, 47990, 48010`) and UDP (`47998-48000, 48002, 48010`) ports (`custom.sunshine.openFirewall = true`).
- **Input Emulation & Permissions**: Configures `uinput` rules, grants `video` and `input` permissions, and assigns `cap_sys_admin+p` capabilities to the Sunshine binary (`custom.sunshine.capSysAdmin = true`).
- **Opt-Out & Options**: Configured via `custom.sunshine.*` in `hosts/<hostname>/config.nix`:
  ```nix
  custom.sunshine = {
    enable = true;
    autoStart = true;
    openFirewall = true;
    capSysAdmin = true;
    tabletDisplay = {
      enable = true;       # Pins services.sunshine.settings.output_name = "HEADLESS-1"
      scale = "1.6";
      idleTimeout = 900;   # Seconds before auto-teardown (0 disables watchdog)
    };
  };
  ```

---

## Zero-Touch Tablet Extended Display

When `custom.sunshine.tabletDisplay.enable = true` (default), the module sets `services.sunshine.settings.output_name = "HEADLESS-1"` globally so all streams capture the automated virtual second display. _(To stream your physical monitor instead, set `custom.sunshine.tabletDisplay.enable = false;` in your host's `config.nix`.)_

```mermaid
flowchart TD
    subgraph StreamStart["1. Connect & Initialize"]
        A["Tablet opens Moonlight"] --> B["Sunshine triggers hypr-virtual-monitor"]
        B --> C["Hyprland creates HEADLESS-1 at tablet resolution"]
        C --> D["Desktop streams to tablet at 120Hz"]
    end

    subgraph StreamEnd["2. Teardown Paths"]
        D -->|"User Quits Stream"| E["Immediate cleanup: HEADLESS-1 removed"]
        D -->|"Tablet Sleep / Connection Drop"| F["Watchdog detects idle stream"]
        F --> G["15-minute timeout expires"]
        G --> H["Auto-cleanup: HEADLESS-1 removed & session reset"]
    end
```

### 1. Connection Lifecycle

1. **Initiate Stream from Tablet**:
   - Open Moonlight on the tablet and tap **Tablet Display** (or **Desktop**, which shares the same virtual display hooks).
   - Sunshine executes the `prep-cmd` hook: `/run/current-system/sw/bin/hypr-virtual-monitor start HEADLESS-1 <scale>` (using `custom.sunshine.tabletDisplay.scale`, default `"1.6"`).
   - The script dynamically reads Moonlight's negotiated resolution and refresh rate (`SUNSHINE_CLIENT_WIDTH`, `SUNSHINE_CLIENT_HEIGHT`, `SUNSHINE_CLIENT_FPS`, defaulting to `120` Hz) and creates a virtual headless monitor (`HEADLESS-1`) in Hyprland with the configured scale factor.
   - Windows and workspaces placed on `HEADLESS-1` stream directly to the tablet screen.

2. **Graceful Teardown**:
   - Exiting the stream or tapping **Quit Session** in Moonlight triggers the `prep-cmd` `undo` action: `hypr-virtual-monitor stop HEADLESS-1`.
   - Windows on `HEADLESS-1` are automatically evacuated to workspace 1, and the primary monitor's active workspace is preserved while `HEADLESS-1` and its workspace are removed.

3. **On-Demand Idle Watchdog (15-Minute Timeout)**:
   - Sunshine treats client disconnects (or tablet screen locks) as "paused" sessions to allow game reconnection, leaving `HEADLESS-1` open in Hyprland.
   - An on-demand `systemd.user` service (`sunshine-watchdog.service`, inspectable via `systemctl --user status sunshine-watchdog`) is launched by `hypr-virtual-monitor start` and stopped on explicit quit.
   - The watchdog polls active Sunshine streaming sockets (`:47989`, `:48010`) every `15s` using `ss`.
   - If the stream remains paused or disconnected continuously for **15 minutes** (`custom.sunshine.tabletDisplay.idleTimeout = 900`; set `0` to disable the watchdog), the watchdog automatically evacuates windows to workspace 1, destroys `HEADLESS-1`, and restarts Sunshine to drop stale sessions. Zero background polling occurs when not streaming.

### 2. Manual Virtual Monitor CLI (`hypr-virtual-monitor`)

While Moonlight connections automatically provision and tear down `HEADLESS-1` via hooks, you can also control virtual displays manually (defaults to `2960x1848@120Hz`, scale `1.6` overridable via a 3rd argument or `TABLET_SCALE`, positioned `auto-right` with `reserved_area.top = 20`):

```bash
# Toggle headless monitor on/off
hypr-virtual-monitor toggle

# Explicitly create (optional custom scale) or remove a virtual monitor
hypr-virtual-monitor start HEADLESS-1 [scale]
hypr-virtual-monitor stop HEADLESS-1
```

---

## USB Tethering (Zero-Latency / Offline Mode)

To stream with sub-millisecond latency (<0.5ms) and eliminate Wi-Fi jitter completely:

1. Connect the tablet to the PC via a USB-C cable.
2. Enable **USB Tethering** in Android settings.
3. NetworkManager automatically assigns an IP address on the tethered interface (`usb*` or `en*u*`).
4. In Moonlight, connect to the PC's USB IP (or mDNS hostname `<hostname>.local`, e.g. `mini-pc-k8.local` or `framework16.local`).
5. **Gateway Protection**: The module configures NetworkManager with `ipv4.never-default = true` and `ipv4.route-metric = 1000` for all USB tethering interfaces, guaranteeing that the tablet never overrides the PC's primary internet routing.

---

## Initial Setup & Pairing

1. **Access Web Configuration**: Open `https://localhost:47990` in your browser (accept the self-signed TLS certificate warning).
2. **Set Credentials**: On first launch, create an administrative username and password.
3. **Pair Client**:
   - Open Moonlight on your client device.
   - Tap your host machine to display a 4-digit PIN.
   - Enter the PIN in the Sunshine Web UI under the **PIN** tab.
