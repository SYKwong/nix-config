{
  lib,
  pkgs,
  username,
  ...
}:

let
  networkShare = import ../../../config/networkshare-config.nix {
    inherit lib username;
  };
in
{
  boot.supportedFilesystems = [
    "nfs"
    "cifs"
  ];

  environment.systemPackages = [ pkgs.cifs-utils ];

  systemd.tmpfiles.rules = networkShare.tmpfilesRules;

  fileSystems = networkShare.mkFileSystems [ "x-systemd.automount" ];
}
