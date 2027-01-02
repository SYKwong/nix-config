{
  lib,
  ...
}:

let
  networkShare = import ../../../config/networkshare-config.nix {
    inherit lib;
  };
in
{
  boot.supportedFilesystems = [
    "nfs"
  ];

  systemd.tmpfiles.rules = networkShare.tmpfilesRules;

  fileSystems = networkShare.mkFileSystems [ "x-systemd.automount" ];
}
