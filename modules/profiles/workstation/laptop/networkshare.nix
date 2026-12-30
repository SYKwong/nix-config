{
  config,
  lib,
  pkgs,
  username,
  ...
}:

let
  networkShare = import ../../../config/networkshare-config.nix {
    inherit lib username;
  };

  shareChecks = lib.concatMapStringsSep "\n" (
    share:
    "sync_network_share ${
      lib.escapeShellArgs [
        share.name
        share.address
        (toString share.port)
        share.mountPath
      ]
    }"
  ) networkShare.shares;

  unmountActions = lib.concatMapStringsSep "\n" (
    share:
    "unmount_network_share ${
      lib.escapeShellArgs [
        share.name
        share.mountPath
      ]
    }"
  ) networkShare.shares;

  unmountNasShares = pkgs.writeShellApplication {
    name = "unmount-nas-shares";

    runtimeInputs = [
      pkgs.coreutils
      pkgs.systemd
      pkgs.util-linux
    ];

    text = ''
      unmount_network_share() {
        local share_name="$1"
        local mount_path="$2"
        local mount_unit

        mount_unit="$(systemd-escape --path --suffix=mount "$mount_path")"

        if ! findmnt --mountpoint "$mount_path" >/dev/null 2>&1 && ! systemctl is-active --quiet "$mount_unit"; then
          return 0
        fi

        echo "Unmounting $share_name ($mount_path)"
        if timeout 3 umount "$mount_path" >/dev/null 2>&1; then
          return 0
        fi

        echo "$share_name busy or unreachable; force-lazy-unmounting $mount_path"
        umount -c -i -f -l "$mount_path" || true
      }

      ${unmountActions}
    '';
  };

  checkNasShares = pkgs.writeShellApplication {
    name = "check-nas-shares";

    runtimeInputs = [
      pkgs.coreutils
      pkgs.netcat
      pkgs.systemd
      pkgs.util-linux
    ];

    text = ''
      sync_network_share() {
        local share_name="$1"
        local server_address="$2"
        local server_port="$3"
        local mount_path="$4"
        local mount_unit
        local active_state

        mount_unit="$(systemd-escape --path --suffix=mount "$mount_path")"

        if timeout 2 nc -z -w 1 "$server_address" "$server_port" >/dev/null 2>&1; then
          active_state="$(systemctl show -p ActiveState --value "$mount_unit")"
          if [ "$active_state" = "active" ] || [ "$active_state" = "activating" ]; then
            return 0
          fi
          echo "$share_name ($server_address:$server_port) is reachable; mounting $mount_path"
          systemctl start "$mount_unit" || true
          return 0
        fi

        if findmnt --mountpoint "$mount_path" >/dev/null 2>&1 || systemctl is-active --quiet "$mount_unit"; then
          echo "$share_name ($server_address:$server_port) unreachable; force-lazy-unmounting $mount_path"
          umount -c -i -f -l "$mount_path" || true
        fi
      }

      ${shareChecks}
    '';
  };
in
{
  boot.supportedFilesystems = [
    "nfs"
    "cifs"
  ];

  environment.systemPackages = [ pkgs.cifs-utils ];

  systemd.tmpfiles.rules = networkShare.tmpfilesRules;

  fileSystems = networkShare.mkFileSystems (
    [ "noauto" ]
    ++ lib.optional config.custom.vpn.wireguard.enable "x-systemd.after=wg-quick-wg-home.service"
  );

  systemd.services.check-nas-shares = {
    description = "Check NAS share reachability";

    serviceConfig = {
      Type = "oneshot";
      TimeoutStartSec = "30s";
      ExecStart = "${checkNasShares}/bin/check-nas-shares";
    };
  };

  systemd.services.nas-shares-sleep = {
    description = "Unmount NAS shares before sleep and recheck on resume";
    before = [ "sleep.target" ];
    wantedBy = [ "sleep.target" ];

    unitConfig = {
      StopWhenUnneeded = true;
    };

    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${unmountNasShares}/bin/unmount-nas-shares";
      ExecStop = "${pkgs.systemd}/bin/systemctl start --no-block check-nas-shares.service";
    };
  };

  systemd.services.wg-quick-wg-home = lib.mkIf config.custom.vpn.wireguard.enable {
    postStart = lib.mkAfter ''
      ${pkgs.systemd}/bin/systemctl start --no-block check-nas-shares.service
    '';
    preStop = lib.mkBefore ''
      ${unmountNasShares}/bin/unmount-nas-shares
    '';
  };

  systemd.timers.check-nas-shares = {
    description = "Periodically check NAS share reachability";

    wantedBy = [ "timers.target" ];

    timerConfig = {
      OnBootSec = "30s";
      OnUnitActiveSec = "30s";
      AccuracySec = "5s";
    };
  };

  networking.networkmanager.dispatcherScripts = [
    {
      source = pkgs.writeShellScript "check-nas-shares-dispatcher" ''
        case "$2" in
          up)
            ${pkgs.systemd}/bin/systemctl restart --no-block check-nas-shares.service
            ;;
          down|dhcp4-change|dhcp6-change)
            ${pkgs.systemd}/bin/systemctl start --no-block check-nas-shares.service
            ;;
        esac
      '';

      type = "basic";
    }
  ];
}
