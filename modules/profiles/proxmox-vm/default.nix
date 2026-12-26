{
  config,
  lib,
  pkgs,
  ...
}:

let
  networkCfg = config.custom.proxmoxVm.network;
  hasStaticAddress = networkCfg.address != null;
in
{
  imports = [
    ./disko.nix
  ];

  options.custom.proxmoxVm.network = {
    address = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "192.168.50.217/24";
      description = "Optional static IPv4 CIDR address for the primary VirtIO NIC; falls back to IPv4 DHCP when null.";
    };

    gateway = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "192.168.50.1";
      description = "IPv4 default gateway address used when static addressing is enabled.";
    };

    dns = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [ "192.168.50.1" ];
      description = "DNS server IP addresses used when static addressing is enabled.";
    };

    domains = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [ "home.arpa" ];
      description = "DNS search domains used when static addressing is enabled.";
    };
  };

  config = {
    assertions = [
      {
        assertion = !hasStaticAddress || networkCfg.gateway != null;
        message = "custom.proxmoxVm.network.gateway must be set when custom.proxmoxVm.network.address is configured.";
      }
    ];

    nixpkgs.hostPlatform = lib.mkDefault "x86_64-linux";

    fileSystems."/".autoResize = true;

    boot = {
      growPartition = true;
      initrd.availableKernelModules = [
        "sd_mod"
        "sr_mod"
        "virtio_blk"
        "virtio_net"
        "virtio_pci"
        "virtio_scsi"
      ];
      kernelParams = [
        "console=tty1"
        "console=ttyS0,115200n8"
      ];
    };

    networking = {
      useDHCP = false;
      useNetworkd = true;
    };

    systemd.network = {
      enable = true;
      wait-online.anyInterface = true;
      networks."10-virtio" = {
        matchConfig.Name = "en*";
        address = lib.optional hasStaticAddress networkCfg.address;
        gateway = lib.optional hasStaticAddress networkCfg.gateway;
        dns = lib.optionals hasStaticAddress networkCfg.dns;
        domains = if hasStaticAddress && networkCfg.domains != [ ] then networkCfg.domains else null;
        networkConfig.DHCP = if hasStaticAddress then "no" else "ipv4";
      };
    };

    services = {
      fstrim.enable = true;
      qemuGuest.enable = true;
      resolved.enable = true;
    };

    security.sudo.wheelNeedsPassword = false;

    nix.gc = {
      automatic = true;
      dates = "weekly";
      options = "--delete-older-than 14d";
    };

    programs.nano.enable = false;

    environment.systemPackages = with pkgs; [
      curl
      htop
      vim
    ];
  };
}
