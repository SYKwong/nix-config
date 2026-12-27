{ inputs, ... }:

{
  imports = [
    inputs.unifi-os-server.nixosModules.unifi-os-server
  ];

  custom.proxmoxVm.network = {
    address = "192.168.1.2/24";
    gateway = "192.168.1.1";
    dns = [
      "192.168.1.10"
      "192.168.1.11"
    ];
    domains = [ "home.arpa" ];
  };

  virtualisation = {
    podman = {
      enable = true;
      defaultNetwork.settings.dns_enabled = true;
      autoPrune = {
        enable = true;
        dates = "weekly";
      };
    };
    oci-containers.backend = "podman";
  };

  networking.firewall.interfaces."podman+" = {
    allowedUDPPorts = [ 53 ];
    allowedTCPPorts = [ 53 ];
  };

  services.unifi-os-server = {
    enable = true;
    uosSystemIP = "192.168.1.2";
    openFirewallUiPort = true;
    openFirewallServicePorts = true;
  };
}
