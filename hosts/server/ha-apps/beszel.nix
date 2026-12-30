_:

{
  services.beszel.hub = {
    enable = true;
    host = "0.0.0.0";
    port = 8090;
  };

  networking.firewall.allowedTCPPorts = [ 8090 ];
}
