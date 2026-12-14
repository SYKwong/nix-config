{ hostname, ... }:

{
  networking = {
    hostName = hostname;
    enableIPv6 = false;
    firewall = {
      enable = true;
    };
  };
}
