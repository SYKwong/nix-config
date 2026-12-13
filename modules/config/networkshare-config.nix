{ lib }:

let
  truenasAddress = "192.168.51.10";
  nfsPort = 2049;

  shares = [
    {
      name = "nfs-nas";
      mountPath = "/mnt/nas";
      address = truenasAddress;
      port = nfsPort;
      device = "${truenasAddress}:/mnt/NAS/network-share";
    }
    {
      name = "nfs-media";
      mountPath = "/mnt/media";
      address = truenasAddress;
      port = nfsPort;
      device = "${truenasAddress}:/mnt/NAS/media";
    }
  ];

  mkNfsFileSystem = extraOptions: share: {
    name = share.mountPath;
    value = {
      fsType = "nfs4";
      inherit (share) device;

      options = [
        "vers=4.2"
        "_netdev"
        "noatime"
        "soft"
        "timeo=100"
        "retrans=2"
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
