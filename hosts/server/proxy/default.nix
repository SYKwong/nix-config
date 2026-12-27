_:

{
  imports = [
    ./nginx.nix
    ./ddns.nix
  ];

  custom.proxmoxVm.network = {
    address = "192.168.50.2/24";
    gateway = "192.168.50.1";
    dns = [
      "192.168.1.10"
      "192.168.1.11"
    ];
    domains = [ "home.arpa" ];
  };

  age.secrets.proxy-cloudflare = {
    file = ../../../secrets/proxy-cloudflare.age;
    mode = "0400";
  };
}
