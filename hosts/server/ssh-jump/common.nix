{
  config,
  lib,
  pkgs,
  ...
}:

let
  vipAddress = "192.168.50.50/24";
  localAddress = lib.head (lib.splitString "/" config.custom.proxmoxVm.network.address);
  haCfg = config.custom.sshJumpHa;
  sharedHostKeyFile = ../../../secrets/ssh-jump-host-key.age;
  hasSharedHostKey = builtins.pathExists sharedHostKeyFile;

  checkSshd = pkgs.writeShellApplication {
    name = "keepalived-check-sshd";
    runtimeInputs = [ pkgs.systemd ];
    text = ''
      systemctl is-active --quiet sshd.service
    '';
  };
in
{
  options.custom.sshJumpHa = {
    priority = lib.mkOption {
      type = lib.types.ints.between 1 254;
      description = "Keepalived VRRP priority for this ssh-jump node (higher wins MASTER).";
    };

    peers = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      description = "Unicast VRRP peer IPv4 addresses for other ssh-jump HA nodes.";
    };
  };

  config = {
    networking.extraHosts = ''
      192.168.1.31 mini-pc-k8.home.arpa
      192.168.1.30 mini-pc-k8.home.arpa
    '';

    age.secrets = lib.optionalAttrs hasSharedHostKey {
      ssh-jump-host-key = {
        file = sharedHostKeyFile;
        owner = "root";
        group = "root";
        mode = "0600";
      };
    };

    services.openssh = {
      openFirewall = true;
      ports = [
        22
        2222
      ];
      hostKeys = lib.mkIf hasSharedHostKey (
        lib.mkForce [
          {
            path = config.age.secrets.ssh-jump-host-key.path;
            type = "ecdsa";
            bits = 384;
          }
          {
            path = "/etc/ssh/ssh_host_ed25519_key";
            type = "ed25519";
          }
        ]
      );
      settings = {
        AllowTcpForwarding = "local";
        X11Forwarding = false;
        AllowAgentForwarding = false;
        GatewayPorts = "no";
        PermitTunnel = "no";
        LogLevel = "VERBOSE";
      };
      extraConfig = ''
        Match LocalPort 2222
          PermitTTY no
          ForceCommand /run/current-system/sw/bin/nologin
          PermitOpen mini-pc-k8.home.arpa:22
        Match All
      '';
    };

    services.keepalived = lib.mkIf hasSharedHostKey {
      enable = true;
      openFirewall = true;
      enableScriptSecurity = true;

      vrrpScripts.chk_sshd = {
        script = lib.getExe checkSshd;
        interval = 2;
        timeout = 2;
        fall = 2;
        rise = 2;
        user = "nobody";
      };

      vrrpInstances.ssh_jump_vip = {
        interface = "ens18";
        state = "BACKUP";
        virtualRouterId = 52;
        inherit (haCfg) priority;
        unicastSrcIp = localAddress;
        unicastPeers = haCfg.peers;
        virtualIps = [
          { addr = vipAddress; }
        ];
        trackScripts = [ "chk_sshd" ];
      };
    };
  };
}
