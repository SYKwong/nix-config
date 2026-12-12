{
  config,
  username,
}:

let
  cifsShare = {
    name = "cifs-data";
    mountPath = "/home/${username}/data";
    address = "192.168.50.32";
    port = 445;
    shareName = "data";
  };

  nfsShare = {
    name = "nfs-nas";
    mountPath = "/mnt/nas";
    address = "192.168.51.10";
    port = 2049;
    device = "192.168.51.10:/mnt/NAS/network-share";
  };

  shares = [
    cifsShare
    nfsShare
  ];

  mkCifsFileSystem = extraOptions: {
    ${cifsShare.mountPath} = {
      fsType = "cifs";
      device = "//${cifsShare.address}/${cifsShare.shareName}";

      options = [
        "credentials=${config.age.secrets.smb-credentials.path}"

        "vers=3.0"
        "noperm"
        "_netdev"

        "uid=${username}"
        "gid=users"
        "file_mode=0664"
        "dir_mode=0775"

        "x-systemd.mount-timeout=10s"
      ]
      ++ extraOptions;
    };
  };

  mkNfsFileSystem = extraOptions: {
    ${nfsShare.mountPath} = {
      fsType = "nfs4";
      inherit (nfsShare) device;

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
in
{
  inherit
    cifsShare
    nfsShare
    shares
    mkCifsFileSystem
    mkNfsFileSystem
    ;

  mkFileSystems = extraOptions: (mkCifsFileSystem extraOptions) // (mkNfsFileSystem extraOptions);
}
