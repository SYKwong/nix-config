{ pkgs, ... }:

{
  imports = [
    ./gatus.nix
    ./glance.nix
  ];

  custom.proxmoxVm.network = {
    address = "192.168.50.20/24";
    gateway = "192.168.50.1";
    dns = [
      "192.168.1.10"
      "192.168.1.11"
    ];
    domains = [ "home.arpa" ];
  };

  virtualisation = {
    containers.enable = true;
    podman = {
      enable = true;
      dockerCompat = true;
      dockerSocket.enable = true;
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

  users.users.apps.extraGroups = [ "podman" ];

  environment.systemPackages = with pkgs; [
    rsync
  ];
}
