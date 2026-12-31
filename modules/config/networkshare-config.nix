{
  lib,
  username,
}:

let
  truenasHost = "truenas.home.arpa";
  aiHost = "ai.home.arpa";
  nfsPort = 2049;
  smbPort = 445;

  shares = [
    {
      name = "nfs-nas";
      fsType = "nfs4";
      mountPath = "/mnt/nas";
      address = truenasHost;
      port = nfsPort;
      device = "${truenasHost}:/mnt/NAS/network-share";
    }
    {
      name = "nfs-media";
      fsType = "nfs4";
      mountPath = "/mnt/media";
      address = truenasHost;
      port = nfsPort;
      device = "${truenasHost}:/mnt/NAS/media";
    }
    {
      name = "nfs-images";
      fsType = "nfs4";
      mountPath = "/mnt/images";
      address = truenasHost;
      port = nfsPort;
      device = "${truenasHost}:/mnt/apps/images";
    }
    {
      name = "smb-comfyui-models";
      fsType = "cifs";
      mountPath = "/mnt/comfyui/models";
      address = aiHost;
      port = smbPort;
      device = "//${aiHost}/comfyui-models";
    }
    {
      name = "smb-comfyui-output";
      fsType = "cifs";
      mountPath = "/mnt/comfyui/output";
      address = aiHost;
      port = smbPort;
      device = "//${aiHost}/comfyui-output";
    }
  ];

  mkShareFileSystem = extraOptions: share: {
    name = share.mountPath;
    value = {
      inherit (share) fsType device;

      options =
        (
          if share.fsType == "cifs" then
            [
              "guest"
              "vers=3.1.1"
              "uid=${username}"
              "gid=users"
              "file_mode=0664"
              "dir_mode=0775"
              "_netdev"
              "noatime"
              "soft"
              "x-systemd.mount-timeout=10s"
            ]
          else
            [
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
        )
        ++ extraOptions;
    };
  };

  mkFileSystems = extraOptions: lib.listToAttrs (map (mkShareFileSystem extraOptions) shares);

  tmpfilesRules = [
    "d /mnt/comfyui 0755 root root -"
  ]
  ++ map (share: "d ${share.mountPath} 0755 root root -") shares;
in
{
  inherit
    shares
    mkFileSystems
    tmpfilesRules
    ;
}
