_:

{
  imports = [
    ./gitlab-runner.nix
  ];

  custom.proxmoxVm.network = {
    address = "192.168.50.30/24";
    gateway = "192.168.50.1";
    dns = [
      "192.168.1.10"
      "192.168.1.11"
    ];
    domains = [ "home.arpa" ];
  };

  virtualisation = {
    docker.enable = false;
    containers = {
      enable = true;
      registries.settings = {
        unqualified-search-registries = [ "docker.io" ];
      };
    };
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
  };

  networking.firewall.interfaces."podman+" = {
    allowedUDPPorts = [ 53 ];
    allowedTCPPorts = [ 53 ];
  };

  users.users.runner.extraGroups = [ "podman" ];
}
