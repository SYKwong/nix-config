# Gaming & Gamescope (`modules/gaming/`)

This directory provisions system-level gaming infrastructure across the fleet, including Valve's Steam client, Gamescope micro-compositor, GameMode daemon, Proton compatibility tools, and controller udev rules.

---

## Directory Taxonomy

```text
modules/gaming/
├── default.nix                 # Shared gaming stack & submodule entry point
├── nadare.nix                  # Nadare launcher submodule (source build & runtime tools)
├── steam.nix                   # Steam, Protontricks, and Proton-GE submodule
└── README.md                   # Gaming stack overview and reference
```

---

## Architecture & Components

Configuration is split into a shared gaming base in [`default.nix`](./default.nix) and feature submodules (imported across all hosts via [`outputs.nix`](../../outputs.nix)). The entire gaming stack is controlled by a single toggle, `custom.gaming.enable = true` by default (set `custom.gaming.enable = false;` in a host's `config.nix` to opt out):

### Shared Gaming Stack (`default.nix`)

1. **32-bit Graphics (`hardware.graphics.enable32Bit`)**: Explicitly defaults to enabled (`lib.mkDefault true`) so 32-bit Vulkan/graphics libraries remain available for Wine and Proton runtimes.
2. **Kernel `ntsync` (`boot.kernelModules`)**: Loads `/dev/ntsync` on Linux 6.14+ (`linuxPackages_latest`) for native kernel-space Windows NT synchronization primitives in Wine and Proton.
3. **Gamescope**: System-wide micro-compositor enabled with the Vulkan WSI layer (`programs.gamescope.enableWsi = true`).
4. **GameMode**: Feral Interactive GameMode daemon for automatic CPU governor, GPU clock, and process priority optimization (activate per game via `gamemoderun %command%`).
5. **Management GUI**: Bundles `protonup-qt` for installing and managing custom Proton and Wine versions.
6. **Controller Udev Rules**: Provisions `game-devices-udev-rules` for non-root access to DualSense, Xbox, Switch, and handheld controllers.

### Steam Submodule (`steam.nix`)

Gated on `custom.gaming.enable`:

1. **Steam**: Installed via `programs.steam.enable = true` with local network game transfer firewall ports opened and Protontricks enabled (patched with `icons/protontricks.svg` and `StartupWMClass=yad`).
2. **Proton-GE (`extraCompatPackages`)**: Pre-bundles `proton-ge-bin` directly into Steam's compatibility dropdown without requiring manual GUI downloads.

### Nadare Submodule (`nadare.nix`)

Gated on `custom.gaming.enable`:

- [`nadare.nix`](./nadare.nix) builds Nadare natively from `inputs.nadare` (`flake = false`) with automatic `pyproject.toml` dependency resolution (including `PyQt6-WebEngine` sign-in support) and wraps it with `umu-launcher`, `bubblewrap`, `_7zz`, `xdelta`, and `vulkan-tools`.

---

## Why Gamescope Is Opted-In Per Game

Games run directly under Hyprland by default to leverage direct scanout for lowest possible latency. Gamescope is not set as the default desktop launcher because:

- **Display Geometry Mismatches**: Desktops and laptops run varied aspect ratios (16:10 2560x1600 on Framework 16 vs 16:9 external displays) that break with hardcoded resolutions.
- **Third-Party Launchers**: Multi-window pre-launchers (EA App, Ubisoft Connect, Paradox) often fail to render or gain focus inside nested Gamescope containers.
- **Cursor Trapping**: Gamescope confines cursor navigation, complicating multi-monitor workflows.

---

## Steam Launch Options Cheat Sheet

To run a game inside Gamescope, open the game's **Properties → General → Launch Options** in Steam:

| Use Case                    | Launch Option Command                                                                         |
| :-------------------------- | :-------------------------------------------------------------------------------------------- |
| **Standard Fullscreen**     | `gamescope -W 1920 -H 1080 -f -r 144 -- %command%`                                            |
| **AMD FSR Upscaling**       | `gamescope -w 1280 -h 720 -W 1920 -H 1080 -F fsr -f -- %command%`                             |
| **Integer Scaling (Retro)** | `gamescope -w 640 -h 480 -W 1920 -H 1080 -S integer -f -- %command%`                          |
| **60 FPS Frame Limiting**   | `gamescope -W 1920 -H 1080 -r 60 -o 30 -f -- %command%`                                       |
| **HDR Output**              | `DXVK_HDR=1 gamescope --hdr-enabled --hdr-debug-force-output -W 2560 -H 1440 -f -- %command%` |

### Key CLI Flags Reference:

- `-w`, `-h`: Internal render resolution (what the game sees).
- `-W`, `-H`: Output display resolution (target window/monitor size).
- `-r` / `-o`: Active / unfocused refresh rate & FPS cap in Hz (e.g. `60`, `120`, `144`).
- `-F`: Upscaling filter (`fsr`, `nis`, `linear`, `nearest`, `pixel`).
- `-S`: Scaling mode (`auto`, `integer`, `fit`, `fill`, `stretch`).
- `-f` / `-b`: Fullscreen / Borderless windowed.

---

## Documentation

For the full Gamescope CLI reference and Native Wayland vs. Gamescope comparison matrix, refer to the online guide:

📖 **[Gaming & Gamescope Documentation](https://nix.kyle-kwong.com/nix-config/gaming/)**
