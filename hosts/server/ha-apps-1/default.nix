_:

{
  imports = [
    ../ha-apps/common.nix
  ];

  custom.proxmoxVm.network = {
    address = "192.168.50.21/24";
    gateway = "192.168.50.1";
    dns = [
      "192.168.1.10"
      "192.168.1.11"
    ];
    domains = [ "home.arpa" ];
  };
}
