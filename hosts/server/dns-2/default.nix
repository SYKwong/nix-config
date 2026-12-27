_:

{
  imports = [
    ../dns/common.nix
  ];

  custom.proxmoxLxc.network = {
    address = "192.168.1.11/24";
    gateway = "192.168.1.1";
    dns = [ "127.0.0.1" ];
    domains = [ "home.arpa" ];
  };
}
