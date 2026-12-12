{
  config,
  lib,
  pkgs,
  username,
  ...
}:

let
  networkShare = import ../../config/networkshare-config.nix {
    inherit config username;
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

  checkNasShares = pkgs.writeShellApplication {
    name = "check-nas-shares";

    runtimeInputs = [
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

        mount_unit="$(systemd-escape --path --suffix=mount "$mount_path")"

        if nc -z -w 1 "$server_address" "$server_port" >/dev/null 2>&1; then
          if ! systemctl is-active --quiet "$mount_unit"; then
            echo "$share_name ($server_address:$server_port) is reachable; mounting $mount_path"
            systemctl start "$mount_unit" || true
          fi
          return 0
        fi

        echo "$share_name ($server_address:$server_port) is unreachable"

        if systemctl is-active --quiet "$mount_unit"; then
          echo "$share_name unreachable; lazy-unmounting $mount_path"
          umount -l "$mount_path" || true
        fi
      }

      ${shareChecks}
    '';
  };
in
{
  boot.supportedFilesystems = [ "nfs" ];

  systemd.tmpfiles.rules = [
    "d ${networkShare.nfsShare.mountPath} 0755 root root -"
  ];

  fileSystems = networkShare.mkFileSystems [ "noauto" ];

  systemd.services.check-nas-shares = {
    description = "Check NAS share reachability";

    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${checkNasShares}/bin/check-nas-shares";
    };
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
          up|down|dhcp4-change|dhcp6-change)
            ${pkgs.systemd}/bin/systemctl start check-nas-shares.service
            ;;
        esac
      '';

      type = "basic";
    }
  ];
}
