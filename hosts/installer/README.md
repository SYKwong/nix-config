# Custom Installer ISO (`hosts/installer/`)

This directory defines a lightweight, reproducible NixOS installer ISO image pre-configured for automated fleet provisioning and headless remote installation over your local network.

---

## Highlights

- **mDNS & QEMU Guest Agent**: Advertises itself as `installer.local` via Avahi and runs `qemu-guest-agent` so Proxmox (`provision-proxmox-vm`) can query the live ISO's DHCP IPv4 automatically via `qm guest cmd`.
- **Pre-baked SSH Keys**: Workstation public keys from [`secrets/keys.nix`](../../secrets/keys.nix) are embedded directly into `root` and `nixos` user accounts, enabling instant passwordless SSH.
- **Pre-embedded Repository & Installer**: The full `nix-config` repository snapshot is pre-provisioned at `~/nix-config` as an initialized, writable Git repository, and `install-nixos` is pre-baked into `$PATH`. _(Active internet access is required for `install-nixos`'s `git pull`; fork adopters should update `origin` in `default.nix` or `~/nix-config`.)_
- **Embedded Tooling**: Pre-bundles `install-nixos`, Git, Neovim, Tmux, 7-Zip, Parted, cURL, and disk rescue utilities (`smartmontools`, `nvme-cli`, `lvm2`, `e2fsprogs`; Disko is fetched on demand via `nix run`).
- **GRUB Loopback Multiboot (`findiso=` + exFAT)**: Stage-1 initrd (`boot.initrd`) bundles `exfat`, `nls_utf8`, `usb_storage`, and a `nixos-findiso` unit so the ISO can boot directly from Ventoy or custom exFAT/FAT32 GRUB multiboot USB sticks as well as `dd`-flashed drives.
- **Generic & Hardware-Agnostic**: Minimal CLI environment without desktop overhead or hardware-specific display quirks.

---

## Quick Reference

### 1. Obtain the ISO Image

- **Download Pre-built (GitHub Release)**: Download the latest generated ISO directly from the latest **[GitHub Release](https://github.com/SYKwong/nix-config/releases/latest)**.
- **Or Build Locally**:
  ```bash
  just build-iso # or: nix build .#nixosConfigurations.installer.config.system.build.isoImage
  ```
  The generated hybrid UEFI/BIOS ISO will be located at `result/iso/nixos-minimal-*.iso`.

### 2. Flash to USB Drive

```bash
# Identify target USB block device (e.g. /dev/sdX)
lsblk

# Flash ISO directly (or copy to a Ventoy drive)
sudo dd if=result/iso/*.iso of=/dev/sdX bs=4M status=progress conv=fsync
```

### 3. Connect & Install Remotely

Boot the target machine from the USB drive. Once booted, SSH into it from your workstation and run `install-nixos` headlessly:

```bash
# Connect passwordless over LAN
ssh -o StrictHostKeyChecking=accept-new root@installer.local

# Run the installer directly from anywhere in the shell (use sudo if logged in as nixos)
install-nixos "<host_name>" "<user_password>" ["<luks_password>"]
```

---

## Directory Map & Execution Models

- [`default.nix`](./default.nix): NixOS system module for the installer ISO image (`nixosConfigurations.installer`). Injects `install-nixos` into `environment.systemPackages` so it is pre-installed in `$PATH` on boot.
- [`install-nixos.nix`](./install-nixos.nix): Core `pkgs.writeShellApplication` derivation encapsulating partitioning, hardware probing, and system bootstrapping.
- [`outputs.nix`](./outputs.nix): Flake `packages` and `apps` exports (`.#install-nixos`, `.#default`), enabling direct execution on generic live media via `sudo nix --extra-experimental-features 'nix-command flakes' run .#install-nixos -- ...` without compiling the ISO.

---

## Documentation

For full provisioning instructions, declarative Disko schemes, and remote deployment recipes, refer to the online guide:

📖 **[System Installation Guide](https://nix.kyle-kwong.com/nix-config/installation/)**
