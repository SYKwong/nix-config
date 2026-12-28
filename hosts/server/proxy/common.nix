{
  config,
  lib,
  pkgs,
  ...
}:

let
  vipAddress = "192.168.50.2/24";
  localAddress = lib.head (lib.splitString "/" config.custom.proxmoxVm.network.address);
  haCfg = config.custom.proxyHa;

  checkNginx = pkgs.writeShellApplication {
    name = "keepalived-check-nginx";
    runtimeInputs = [ pkgs.systemd ];
    text = ''
      systemctl is-active --quiet nginx.service
    '';
  };
in
{
  imports = [
    ./nginx.nix
    ./ddns.nix
  ];

  options.custom.proxyHa = {
    priority = lib.mkOption {
      type = lib.types.ints.between 1 254;
      description = "Keepalived VRRP priority for this proxy node (higher wins MASTER).";
    };

    peers = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      description = "Unicast VRRP peer IPv4 addresses for other proxy HA nodes.";
    };
  };

  config = {
    age.secrets.proxy-cloudflare = {
      file = ../../../secrets/proxy-cloudflare.age;
      mode = "0400";
    };

    services.keepalived = {
      enable = true;
      openFirewall = true;
      enableScriptSecurity = true;

      vrrpScripts.chk_nginx = {
        script = lib.getExe checkNginx;
        interval = 2;
        timeout = 2;
        fall = 2;
        rise = 2;
        user = "nobody";
      };

      vrrpInstances.proxy_vip = {
        interface = "ens18";
        state = "BACKUP";
        virtualRouterId = 51;
        inherit (haCfg) priority;
        unicastSrcIp = localAddress;
        unicastPeers = haCfg.peers;
        virtualIps = [
          { addr = vipAddress; }
        ];
        trackScripts = [ "chk_nginx" ];
      };
    };
  };
}
