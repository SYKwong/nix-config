---
title: Gaming & Gamescope
description: Fleet gaming stack, Proton-GE packaging, Nadare launcher, and Gamescope micro-compositor usage across form factors.
---

This guide covers the fleet-wide gaming architecture, Proton compatibility tool integration, the Nadare launcher build, and the usage of Valve's **Gamescope** micro-compositor across desktop and laptop form factors.

---

## Gaming Stack Architecture

NixOS gaming configurations are organized under `modules/gaming/` and imported across all hosts under a single `custom.gaming.enable` toggle (`true` by default). The shared foundation lives in [`modules/gaming/default.nix`](https://gitlab.com/kylekwong/nix-config/-/blob/main/modules/gaming/default.nix), with Steam isolated into [`modules/gaming/steam.nix`](https://gitlab.com/kylekwong/nix-config/-/blob/main/modules/gaming/steam.nix) and Nadare into [`modules/gaming/nadare.nix`](https://gitlab.com/kylekwong/nix-config/-/blob/main/modules/gaming/nadare.nix). To opt a host out of the gaming stack, add `custom.gaming.enable = false;` to its `config.nix`:

### Shared Foundation (`modules/gaming/default.nix`)

1. **32-bit Graphics (`hardware.graphics.enable32Bit`)**: Enabled by default via `lib.mkDefault true` so 32-bit Vulkan/graphics libraries remain available for Wine and Proton runtimes.
2. **Kernel `ntsync` (`boot.kernelModules`)**: Loads `/dev/ntsync` via `boot.kernelModules = [ "ntsync" ]` on Linux 6.14+ (`linuxPackages_latest`) for native kernel-space Windows NT synchronization primitives in Wine and Proton.
3. **Gamescope**: System-wide micro-compositor enabled with the Vulkan WSI layer (`programs.gamescope.enableWsi = true`).
4. **GameMode**: Feral Interactive GameMode daemon configured to optimize system performance on demand (invoke per game via `gamemoderun %command%` in Steam launch options).
5. **Management GUI (`protonup-qt`)**: Bundled in `environment.systemPackages` for installing and managing custom Proton and Wine compatibility tools.
6. **Game Devices Udev Rules**: Controller and joystick udev rules (`game-devices-udev-rules`) providing non-root access to DualSense, Xbox, Switch, and handheld controllers.

### Steam Submodule (`modules/gaming/steam.nix`)

Gated on `custom.gaming.enable`:

1. **Steam**: Installed via `programs.steam.enable = true` with local network game transfer firewall ports opened and Protontricks enabled (patched to bundle `icons/protontricks.svg` with `StartupWMClass=yad`).
2. **Proton-GE (`extraCompatPackages`)**: Pre-bundles `proton-ge-bin` directly into Steam's compatibility dropdown without requiring manual GUI downloads.

### Nadare Submodule (`modules/gaming/nadare.nix`)

Gated on `custom.gaming.enable`:

- [`modules/gaming/nadare.nix`](https://gitlab.com/kylekwong/nix-config/-/blob/main/modules/gaming/nadare.nix) builds and installs Nadare into `environment.systemPackages`.

---

## Nadare Launcher

[Nadare](https://github.com/frostlinuxdev/nadare) is built natively from source as a Python/Qt6 application in [`modules/gaming/nadare.nix`](https://gitlab.com/kylekwong/nix-config/-/blob/main/modules/gaming/nadare.nix), tracking `inputs.nadare` (`flake = false`).

- **Automatic Dependency Resolution**: Parses PEP 508 entries from upstream `pyproject.toml` (base dependencies plus the `signin` `PyQt6-WebEngine` extra) directly into `nixpkgs` `python3Packages`, avoiding manual dependency lists while wrapping Qt6 via `qt6.wrapQtAppsHook` (defaulting to `QT_QPA_PLATFORM=xcb` for smoother `QtWidgets` scrolling, overridable via `QT_QPA_PLATFORM=wayland`).
- **Wrapped Runtime Tools**: Exposes `umu-launcher`, `bubblewrap`, `_7zz`, `xdelta`, and `vulkan-tools` (with `util-linux` and `xdg-utils` appended as fallbacks) on the wrapper `PATH`.
- **NixOS Compatibility Patches**: Patches `graphics.py` (`vulkaninfo` `PATH` lookup and `/run/opengl-driver/share/vulkan/icd.d`), exposes `vulkan-loader` on `LD_LIBRARY_PATH` for `vkprobe.py`, replaces `/bin/true` with `${pkgs.coreutils}/bin/true` in `gamesandbox.py` / `userns.py` so Bubblewrap sandbox checks succeed on NixOS, and patches `__main__.py` so invoking `nadare` with no arguments launches the GUI (`nadare --cli` runs the bare CLI).
- **Verification**: After rebuilding (`nrs`), run `nadare doctor` to verify 32-bit Vulkan, `umu-run`, and Bubblewrap sandbox readiness on the host.

---

## Gamescope: Micro-Compositor (`framework16`, `mini-pc-k8`)

[Gamescope](https://github.com/ValveSoftware/gamescope) is Valve's Wayland micro-compositor. It isolates games inside their own virtual display server, intercepting their input and rendering before outputting a composited Wayland surface to Hyprland.

- **Role**: On-demand, nested client window inside Hyprland.
- **Mechanism**: Invoked per-game through Steam launch options.
- **Behavior**: Games run directly under Hyprland by default (leveraging Hyprland's direct scanout for zero latency). Gamescope is opted into only when a game requires resolution sandboxing, upscaling, or display virtualization.

---

## Why Gamescope Is Not Default on Desktops

Gamescope is intentionally **not** enabled as the default launcher for desktop/laptop sessions:

1. **Display & Geometry Mismatches**: Desktops and laptops run varied displays (e.g. 16:10 2560x1600 on Framework 16 vs 16:9 4K or 1440p on external monitors). Hardcoding a global resolution breaks multi-monitor and docking workflows.
2. **Third-Party Launchers**: Games with multi-window pre-launchers (EA App, Ubisoft Connect, Paradox, Larian Launcher) often hang, render blank windows, or fail to gain focus in a nested Gamescope container.
3. **Hyprland Direct Scanout**: Hyprland already performs direct scanout for fullscreen windows (Wayland and XWayland), sending frames directly to the display controller without compositor composition latency.
4. **Cursor Trapping**: Gamescope confines the cursor to its virtual boundary, complicating multi-monitor navigation and desktop workspace switching.

---

## Steam Launch Options Cheat Sheet

To run a specific game inside Gamescope on a desktop or laptop, right-click the game in Steam, open **Properties → General → Launch Options**, and use one of the recipes below:

### 1. Standard Windowed Fullscreen

Renders the game at 1080p and displays it borderless fullscreen at your monitor's refresh rate:

```bash
gamescope -W 1920 -H 1080 -f -r 144 -- %command%
```

### 2. AMD FSR Upscaling (Performance Boost)

Renders the game internally at 720p and upscales to 1080p using AMD FidelityFX Super Resolution (FSR):

```bash
gamescope -w 1280 -h 720 -W 1920 -H 1080 -F fsr -f -- %command%
```

_(Adjust sharpness via `--fsr-sharpness <0-20>`, where `0` is sharpest and `20` is softest; default is `2`)._

### 3. Pixel-Perfect Integer Scaling (Retro & Pixel Art)

Forces integer scaling without blur or bilinear filtering for low-resolution or retro titles:

```bash
gamescope -w 640 -h 480 -W 1920 -H 1080 -S integer -f -- %command%
```

### 4. Frame Rate Limiting

Caps active rendering at 60 FPS (and optionally throttles to 30 FPS when unfocused via `-o`):

```bash
gamescope -W 1920 -H 1080 -r 60 -o 30 -f -- %command%
```

### 5. High Dynamic Range (HDR)

Enables HDR mastering and wide color gamut output on supported OLED/HDR monitors (`DXVK_HDR=1` enables HDR in Proton/DXVK titles):

```bash
DXVK_HDR=1 gamescope --hdr-enabled --hdr-debug-force-output -W 2560 -H 1440 -f -- %command%
```

---

## Gamescope Command-Line Reference

| Flag                      | Argument                                    | Description                                                |
| :------------------------ | :------------------------------------------ | :--------------------------------------------------------- |
| **`-w`, `-h`**            | `<width>`, `<height>`                       | Internal game render resolution (what the game sees).      |
| **`-W`, `-H`**            | `<width>`, `<height>`                       | Output window/display resolution (target display size).    |
| **`-r`**                  | `<hz>`                                      | Target display refresh rate / FPS cap (`60`, `120`, etc.). |
| **`-o`**                  | `<hz>`                                      | Unfocused refresh rate / FPS cap.                          |
| **`-f`**                  | _None_                                      | Fullscreen mode.                                           |
| **`-b`**                  | _None_                                      | Borderless windowed mode.                                  |
| **`-F`**                  | `fsr`, `nis`, `linear`, `nearest`, `pixel`  | Upscaling filter algorithm.                                |
| **`-S`**                  | `auto`, `integer`, `fit`, `fill`, `stretch` | Scaling mode for aspect ratio handling.                    |
| **`--force-grab-cursor`** | _None_                                      | Confine cursor to Gamescope window.                        |
| **`--cursor <path>`**     | `<file>`                                    | Custom cursor path.                                        |
| **`--hdr-enabled`**       | _None_                                      | Enable HDR metadata and compositing.                       |

---

## Native Wayland vs. Gamescope Comparison

| Feature                     | Direct Hyprland (Default) | Native Wayland (`PROTON_ENABLE_WAYLAND=1`) | Gamescope (`gamescope --`)                  |
| :-------------------------- | :------------------------ | :----------------------------------------- | :------------------------------------------ |
| **Driver**                  | XWayland / Native Wayland | Wine `winewayland.drv`                     | Gamescope internal Xwayland / Wayland       |
| **Steam Overlay**           | Functional                | Broken                                     | Functional                                  |
| **Steam Input / Menus**     | Functional                | Inconsistent                               | Functional                                  |
| **FSR / Integer Upscaling** | Game-dependent            | Game-dependent                             | Built-in hardware scaling                   |
| **Latency**                 | Direct Scanout (Lowest)   | Native (Lowest)                            | Minimal (~1 frame overhead)                 |
| **Multi-window Launchers**  | Functional                | Functional                                 | Prone to focus/rendering bugs               |
| **Best For**                | Modern Steam titles       | Benchmark latency / testing                | Retro games, broken resolution pickers, FSR |
