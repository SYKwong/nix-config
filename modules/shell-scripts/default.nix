{
  pkgs,
  hostname,
  username,
  hosts ? { },
  ...
}:

let
  config_path = "/home/${username}/nix-config";

  logHelpers = ''
    if [ -t 1 ]; then
      # shellcheck disable=SC2034
      BOLD="\033[1m"
      GREEN="\033[1;32m"
      BLUE="\033[1;34m"
      YELLOW="\033[1;33m"
      RED="\033[1;31m"
      RESET="\033[0m"
    else
      # shellcheck disable=SC2034
      BOLD=""
      GREEN=""
      BLUE=""
      YELLOW=""
      RED=""
      RESET=""
    fi

    log_info() {
      printf "%b==> [INFO]%b %s\n" "$BLUE" "$RESET" "$*"
    }
    log_success() {
      printf "%b==> [OK]%b %s\n" "$GREEN" "$RESET" "$*"
    }
    log_warn() {
      printf "%b==> [WARN]%b %s\n" "$YELLOW" "$RESET" "$*"
    }
    log_error() {
      printf "%b==> [ERROR]%b %s\n" "$RED" "$RESET" "$*"
    }
  '';

  noctaliaGitSyncRefreshHelper = ''
    refresh_noctalia_git_sync() {
      local noctalia_bin="/etc/profiles/per-user/${username}/bin/noctalia"
      [ -x "$noctalia_bin" ] || return 0

      local user_uid
      user_uid=$(id -u "${username}" 2>/dev/null || true)
      [ -n "$user_uid" ] || return 0

      local runtime_dir="/run/user/$user_uid"
      local sock_path
      local sock_name
      local wayland_display
      local dispatched=false

      for sock_path in "$runtime_dir"/noctalia-*.sock; do
        [ -S "$sock_path" ] || continue
        sock_name=$(basename "$sock_path")
        case "$sock_name" in
          noctalia-dmenu-*) continue ;;
        esac
        wayland_display="''${sock_name#noctalia-}"
        wayland_display="''${wayland_display%.sock}"
        [ -n "$wayland_display" ] || continue

        if [ "''${EUID}" -eq 0 ]; then
          sudo -u "${username}" \
            XDG_RUNTIME_DIR="$runtime_dir" \
            WAYLAND_DISPLAY="$wayland_display" \
            "$noctalia_bin" msg plugin local/git_sync:git_sync all refresh >/dev/null 2>&1 || true
        else
          XDG_RUNTIME_DIR="$runtime_dir" \
            WAYLAND_DISPLAY="$wayland_display" \
            "$noctalia_bin" msg plugin local/git_sync:git_sync all refresh >/dev/null 2>&1 || true
        fi
        dispatched=true
      done

      if [ "$dispatched" = false ] && [ "''${EUID}" -ne 0 ] && [ -n "''${WAYLAND_DISPLAY:-}" ]; then
        "$noctalia_bin" msg plugin local/git_sync:git_sync all refresh >/dev/null 2>&1 || true
      fi
    }
  '';

  bwrapMaskSecrets = ''
    for secret_dir in \
      "$HOME/.ssh" \
      "$HOME/.gnupg" \
      "$HOME/.aws" \
      "$HOME/.azure" \
      "$HOME/.kube" \
      "$HOME/.config/gh" \
      "$HOME/.config/glab-cli" \
      "$HOME/.config/sops" \
      /run/agenix.d \
      /run/secrets
    do
      if [ -d "$secret_dir" ] && [ ! -L "$secret_dir" ]; then
        BWRAP_ARGS+=(--tmpfs "$secret_dir")
      fi
    done

    for secret_file in \
      "$HOME/.netrc" \
      "$HOME/.git-credentials" \
      "$HOME/.npmrc"
    do
      if [ -f "$secret_file" ]; then
        BWRAP_ARGS+=(--ro-bind /dev/null "$secret_file")
      fi
    done
  '';

  mkSafeNodeSandbox =
    commandName:
    pkgs.writeShellApplication {
      name = "safe-${commandName}";

      runtimeInputs = with pkgs; [
        bubblewrap
        coreutils
      ];

      text = ''
        NPM_CACHE_DIR="''${XDG_CACHE_HOME:-$HOME/.cache}/npm"
        mkdir -p "$NPM_CACHE_DIR" "$HOME/.npm"

        BWRAP_ARGS=(
          --ro-bind / /
          --tmpfs /tmp
          --bind "$PWD" "$PWD"
          --bind "$NPM_CACHE_DIR" "$HOME/.npm"
          --dev /dev
          --proc /proc
          --die-with-parent
          --clearenv
          --setenv PATH "$PATH:${pkgs.nodejs}/bin"
          --setenv HOME "$HOME"
          --setenv USER "''${USER:-$(id -un)}"
          --setenv TERM "''${TERM:-dumb}"
          --setenv LANG "''${LANG:-C.UTF-8}"
          --setenv TMPDIR "/tmp"
        )

        ${bwrapMaskSecrets}
        exec bwrap "''${BWRAP_ARGS[@]}" ${commandName} "$@"
      '';
    };

  buildNixosRebootReasonsSnippet = targetDir: ''
    reboot_reasons=""
    for boot_part in kernel initrd kernel-modules firmware; do
      booted_path="/run/booted-system/$boot_part"
      target_path="${targetDir}/$boot_part"
      if [ -e "$booted_path" ] && [ -e "$target_path" ] && [ "$(readlink -f "$booted_path")" != "$(readlink -f "$target_path")" ]; then
        reboot_reasons="''${reboot_reasons:+$reboot_reasons, }$boot_part"
      fi
    done
    if [ -f /run/booted-system/kernel-params ] && [ -f "${targetDir}/kernel-params" ] && ! cmp -s /run/booted-system/kernel-params "${targetDir}/kernel-params"; then
      reboot_reasons="''${reboot_reasons:+$reboot_reasons, }kernel-params"
    fi
  '';

  common = {
    inherit
      pkgs
      hostname
      username
      hosts
      config_path
      logHelpers
      buildNixosRebootReasonsSnippet
      noctaliaGitSyncRefreshHelper
      bwrapMaskSecrets
      mkSafeNodeSandbox
      ;
  };

  rebuild = import ./rebuild.nix common;

  scripts = {
    inherit rebuild;
    attic-push = import ./attic-push.nix common;
    deploy-nixos-hosts = import ./deploy-nixos-hosts.nix common;
    post-install = import ./post-install.nix common;
    provision-proxmox-lxc = import ./provision-proxmox-lxc.nix common;
    provision-proxmox-vm = import ./provision-proxmox-vm.nix common;
    setup-proxmox-node = import ./setup-proxmox-node.nix common;
    kb-light-manager = import ./kb-light-manager.nix common;
    rofi-keybinds = import ./rofi-keybinds.nix common;
    display-brightness = import ./display-brightness.nix common;
    hypr-virtual-monitor = import ./hypr-virtual-monitor.nix common;
    safe-python = import ./safe-python.nix common;
    safe-npm = import ./safe-npm.nix common;
    safe-npx = import ./safe-npx.nix common;
    update-homelab = import ./update-homelab.nix common;
    update-system = import ./update-system.nix common;
    update-wallpaper = import ./update-wallpaper.nix (common // { inherit rebuild; });
  };
in
{
  imports = [
    ./tui-wrap.nix
  ];

  environment.systemPackages = builtins.attrValues scripts;
}
