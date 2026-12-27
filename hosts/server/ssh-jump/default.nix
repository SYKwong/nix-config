{
  custom.proxmoxVm.network = {
    address = "192.168.50.217/24";
    gateway = "192.168.50.1";
    dns = [ "192.168.50.1" ];
    domains = [ "home.arpa" ];
  };

  networking.extraHosts = ''
    192.168.1.31 mini-pc-k8.home.arpa
    192.168.1.30 mini-pc-k8.home.arpa
  '';

  services.openssh = {
    openFirewall = true;
    ports = [
      22
      2222
    ];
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
}
