{ hostname, ... }:

{
  networking = {
    hostName = hostname;
    enableIPv6 = false;
    firewall = {
      enable = true;
    };
  };

  # Prevent stale NXDOMAIN caches across the fleet when new *.home.arpa hosts are deployed.
  services.resolved.settings.Resolve.Cache = "no-negative";
}
