_:

{
  imports = [
    ../ssh-jump/common.nix
  ];

  custom.proxmoxVm.network = {
    address = "192.168.50.52/24";
    gateway = "192.168.50.1";
    dns = [ "192.168.50.1" ];
    domains = [ "home.arpa" ];
  };

  custom.sshJumpHa = {
    priority = 100;
    peers = [ "192.168.50.51" ];
  };
}
