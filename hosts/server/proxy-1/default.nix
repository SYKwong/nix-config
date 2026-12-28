_:

{
  imports = [
    ../proxy/common.nix
  ];

  custom.proxmoxVm.network = {
    address = "192.168.50.3/24";
    gateway = "192.168.50.1";
    dns = [
      "192.168.1.10"
      "192.168.1.11"
    ];
    domains = [ "home.arpa" ];
  };

  custom.proxyHa = {
    priority = 150;
    peers = [ "192.168.50.4" ];
  };
}
