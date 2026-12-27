{
  config,
  lib,
  modulesPath,
  pkgs,
  username,
  ...
}:

let
  networkCfg = config.custom.proxmoxLxc.network;
  hasStaticAddress = networkCfg.address != null;
  keys = import ../../../secrets/keys.nix;
in
{
  imports = [
    (modulesPath + "/virtualisation/proxmox-lxc.nix")
  ];

  options.custom.proxmoxLxc.network = {
    address = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "192.168.50.40/24";
      description = "Optional static IPv4 CIDR address for eth0; falls back to Proxmox-managed networking when null.";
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
        message = "custom.proxmoxLxc.network.gateway must be set when custom.proxmoxLxc.network.address is configured.";
      }
    ];

    nixpkgs.hostPlatform = lib.mkDefault "x86_64-linux";

    proxmoxLXC = {
      manageHostName = true;
      manageNetwork = hasStaticAddress;
      privileged = false;
    };

    boot.loader = {
      systemd-boot.enable = lib.mkForce false;
      efi.canTouchEfiVariables = lib.mkForce false;
    };

    zramSwap.enable = lib.mkForce false;
    systemd.oomd.enable = lib.mkForce false;

    networking = {
      useDHCP = false;
      useHostResolvConf = lib.mkForce (!hasStaticAddress);
    };

    systemd.network = lib.mkIf hasStaticAddress {
      enable = true;
      wait-online.anyInterface = true;
      networks."10-eth0" = {
        matchConfig.Name = "eth0";
        address = [ networkCfg.address ];
        gateway = [ networkCfg.gateway ];
        inherit (networkCfg) dns;
        domains = if networkCfg.domains != [ ] then networkCfg.domains else null;
        networkConfig.DHCP = "no";
      };
    };

    services.resolved.enable = hasStaticAddress;

    security.sudo.wheelNeedsPassword = false;

    users.users."${username}".openssh.authorizedKeys.keys = lib.optional (
      (keys.ci.runnerDeployKey or null) != null
    ) keys.ci.runnerDeployKey;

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
