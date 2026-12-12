{
  config,
  username,
  ...
}:

let
  networkShare = import ../../config/networkshare-config.nix {
    inherit config username;
  };
in
{
  boot.supportedFilesystems = [ "nfs" ];

  systemd.tmpfiles.rules = [
    "d ${networkShare.nfsShare.mountPath} 0755 root root -"
  ];

  fileSystems = networkShare.mkFileSystems [ "x-systemd.automount" ];
}
