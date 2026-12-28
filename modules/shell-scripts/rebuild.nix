{
  pkgs,
  hostname,
  username,
  config_path,
  logHelpers,
  buildNixosRebootReasonsSnippet,
  noctaliaGitSyncRefreshHelper,
  ...
}:

pkgs.writeShellApplication {
  name = "rebuild";

  runtimeInputs = [
    pkgs.binutils
    pkgs.coreutils
    pkgs.diffutils
    pkgs.gawk
    pkgs.git
    pkgs.gnugrep
    pkgs.nh
    pkgs.nix
    pkgs.systemd
  ];

  text = ''
    ${logHelpers}
    ${noctaliaGitSyncRefreshHelper}
    REPO="${config_path}"
    HOSTNAME="${hostname}"

    if [ "''${EUID}" -ne 0 ]; then
      log_info "Running formatter..."
      (cd "$REPO" && nix fmt)

      log_info "Syncing Atuin history into Fish suggestions..."
      atuin-to-fish || log_warn "Atuin history sync skipped or failed."

      log_info "Verifying fleet configurations evaluate cleanly (excluding installer)..."
      if ! FLEET_EVAL=$(cd "$REPO" && nix eval --no-write-lock-file --raw .#nixosConfigurations \
        --apply 'configs: let filtered = builtins.removeAttrs configs [ "installer" ]; in builtins.concatStringsSep "\n" (builtins.attrValues (builtins.mapAttrs (name: c: "    [OK] " + name + " (drv: " + (builtins.baseNameOf c.config.system.build.toplevel.drvPath) + ")") filtered))'); then
        log_error "Fleet configuration evaluation failed. Aborting rebuild to prevent broken deployments."
        exit 1
      fi
      printf "%s\n" "$FLEET_EVAL"
      log_success "Fleet evaluation passed."

      exec sudo /run/current-system/sw/bin/rebuild "$@"
    fi

    log_info "Building configuration and staging boot entry with nh..."
    if ! sudo nh os boot "$REPO" -H "$HOSTNAME" -e passwordless --bypass-root-check; then
      log_error "Failed to build configuration."
      exit 1
    fi

    log_success "Boot entry created successfully."

    if [ -r /run/agenix/attic-push-token ] && [ -x /run/current-system/sw/bin/attic-push ]; then
      log_info "Queuing background push to Attic cache (homelab)..."
      /run/current-system/sw/bin/attic-push --background /nix/var/nix/profiles/system || true
    fi

    # Antigravity CLI overwrites settings.json at runtime, causing Home Manager
    # to create a .backup on activation. Remove any stale backup to prevent
    # Home Manager from aborting with collision errors on subsequent rebuilds.
    rm -f "/home/${username}/.gemini/antigravity-cli/settings.json.backup"

    log_info "Activating configuration live..."
    LIVE_SWITCH_FAILED=false
    if /nix/var/nix/profiles/system/bin/switch-to-configuration switch; then
      log_success "Live switch succeeded."
      refresh_noctalia_git_sync
    else
      log_warn "Live switch failed. Boot entry is saved and changes will apply on next reboot."
      LIVE_SWITCH_FAILED=true
    fi

    ${buildNixosRebootReasonsSnippet "/nix/var/nix/profiles/system"}
    if [ "$LIVE_SWITCH_FAILED" = true ]; then
      reboot_reasons="''${reboot_reasons:+$reboot_reasons, }live-switch-failed"
    fi

    if [ -n "$reboot_reasons" ]; then
      echo ""
      printf "%b=======================================================%b\n" "$YELLOW" "$RESET"
      printf "%b==> [NOTICE] Pending reboot required%b\n" "$YELLOW" "$RESET"
      printf "    Changed:        %b%s%b\n" "$BOLD" "$reboot_reasons" "$RESET"
      if [[ ", $reboot_reasons," == *", kernel,"* ]]; then
        CONFIG_KERNEL=$(strings /nix/var/nix/profiles/system/kernel | grep -E '^[0-9]+\.[0-9]+' | head -n 1 | awk '{print $1}')
        RUNNING_KERNEL=$(uname -r | awk '{print $1}')
        printf "    Running kernel: %b%s%b\n" "$BOLD" "$RUNNING_KERNEL" "$RESET"
        printf "    Staged kernel:  %b%s%b\n" "$BOLD" "$CONFIG_KERNEL" "$RESET"
      fi
      printf "%b=======================================================%b\n" "$YELLOW" "$RESET"
      echo ""

      REBOOT_PROMPT_TIMEOUT_SECONDS=10
      printf "%bWould you like to reboot now to apply the changes? (y/N): %b" "$BOLD" "$RESET"
      if read -r -t "$REBOOT_PROMPT_TIMEOUT_SECONDS" reply; then
        if [[ "$reply" =~ ^[Yy]$ ]]; then
          reboot
        fi
      else
        echo ""
        log_info "Prompt timed out after ''${REBOOT_PROMPT_TIMEOUT_SECONDS}s. Skipping reboot."
      fi
    fi
  '';
}
