{ lib }:

let
  truenasHost = "truenas.home.arpa";
  nfsPort = 2049;

  shares = [
    {
      name = "nfs-nas";
      mountPath = "/mnt/nas";
      address = truenasHost;
      port = nfsPort;
      device = "${truenasHost}:/mnt/NAS/network-share";
    }
    {
      name = "nfs-media";
      mountPath = "/mnt/media";
      address = truenasHost;
      port = nfsPort;
      device = "${truenasHost}:/mnt/NAS/media";
    }
    {
      name = "nfs-images";
      mountPath = "/mnt/images";
      address = truenasHost;
      port = nfsPort;
      device = "${truenasHost}:/mnt/apps/images";
    }
  ];

  mkNfsFileSystem = extraOptions: share: {
    name = share.mountPath;
    value = {
      fsType = "nfs4";
      inherit (share) device;

      options = [
        "vers=4.2"
        "nconnect=4"
        "_netdev"
        "noatime"
        "soft"
        "softreval"
        "timeo=30"
        "retrans=2"
        "retry=0"
        "x-systemd.mount-timeout=10s"
      ]
      ++ extraOptions;
    };
  };

  mkFileSystems = extraOptions: lib.listToAttrs (map (mkNfsFileSystem extraOptions) shares);

  tmpfilesRules = map (share: "d ${share.mountPath} 0755 root root -") shares;
in
{
  inherit
    shares
    mkFileSystems
    tmpfilesRules
    ;
}
