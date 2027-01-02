{
  lib,
  ...
}:

let
  routes = import ../proxy/routes.nix;
  proxyAddress = "192.168.50.2";

  proxyRouteDnsMappings = lib.mapAttrs (_: _: proxyAddress) routes.hosts;

  localHostDnsMappings = {
    "uxg-fiber.home.arpa" = "192.168.1.1";
    "unifi.home.arpa" = "192.168.1.2";
    "dns-1.home.arpa" = "192.168.1.10";
    "dns-2.home.arpa" = "192.168.1.11";
    "mini-pc-k8.home.arpa" = "192.168.1.30,192.168.1.31";
    "proxy.home.arpa" = proxyAddress;
    "proxy-1.home.arpa" = "192.168.50.3";
    "proxy-2.home.arpa" = "192.168.50.4";
    "pbs.home.arpa" = "192.168.50.9";
    "pve-n150.home.arpa" = "192.168.50.10";
    "pve-aix1pro.home.arpa" = "192.168.50.11";
    "ha-apps-1.home.arpa" = "192.168.50.21";
    "ha-apps-2.home.arpa" = "192.168.50.22";
    "runner.home.arpa" = "192.168.50.30";
    "ai.home.arpa" = "192.168.50.40";
    "hermes.home.arpa" = "192.168.50.41";
    "ssh-jump.home.arpa" = "192.168.50.50";
    "ssh-jump-1.home.arpa" = "192.168.50.51";
    "ssh-jump-2.home.arpa" = "192.168.50.52";
    "truenas.home.arpa" = "192.168.51.10";
  };
in
{
  # Blocky owns port 53 directly; disable systemd-resolved stub listener
  services.resolved.enable = lib.mkForce false;

  networking = {
    useHostResolvConf = lib.mkForce false;
    nameservers = [ "127.0.0.1" ];
    search = [ "home.arpa" ];
    firewall = {
      allowedUDPPorts = [ 53 ];
      allowedTCPPorts = [ 53 ];
    };
  };

  services.unbound = {
    enable = true;
    resolveLocalQueries = false;
    enableRootTrustAnchor = true;
    settings.server = {
      interface = [ "127.0.0.1" ];
      port = 5335;
      do-ip4 = true;
      do-ip6 = false;
      do-udp = true;
      do-tcp = true;
      access-control = [ "127.0.0.0/8 allow" ];

      qname-minimisation = true;
      harden-glue = true;
      harden-dnssec-stripped = true;
      harden-referral-path = true;
      harden-algo-downgrade = true;
      use-caps-for-id = false;
      aggressive-nsec = true;
      hide-identity = true;
      hide-version = true;
      prefetch = true;
      prefetch-key = true;
      so-reuseport = true;

      private-address = [
        "10.0.0.0/8"
        "172.16.0.0/12"
        "192.168.0.0/16"
        "169.254.0.0/16"
        "fd00::/8"
        "fe80::/10"
      ];
      private-domain = [
        "home.arpa"
        routes.domain
      ];
    };
  };

  services.blocky = {
    enable = true;
    enableConfigCheck = true;
    settings = {
      ports.dns = 53;

      upstreams.groups.default = [ "127.0.0.1:5335" ];
      bootstrapDns = "127.0.0.1:5335";

      customDNS = {
        customTTL = "5m";
        filterUnmappedTypes = true;
        mapping = localHostDnsMappings // proxyRouteDnsMappings;
      };

      conditional = {
        fallbackUpstream = false;
        mapping."home.arpa" = "192.168.1.1";
      };

      blocking =
        let
          familyVlanCidr = "192.168.20.0/24";
        in
        {
          denylists = {
            ads = [
              "https://cdn.jsdelivr.net/gh/hagezi/dns-blocklists@latest/wildcard/pro.txt"
            ];
            # Family VLAN uses Multi Normal instead of Multi Pro to avoid breaking
            # shopping/referral links and consumer smart TV apps.
            ads_family = [
              "https://cdn.jsdelivr.net/gh/hagezi/dns-blocklists@latest/wildcard/multi.txt"
            ];
            lg_tv = [
              "https://cdn.jsdelivr.net/gh/hagezi/dns-blocklists@latest/wildcard/native.lgwebos.txt"
            ];
          };
          clientGroupsBlock = {
            default = [ "ads" ];
            ${familyVlanCidr} = [
              "ads_family"
              "lg_tv"
            ];
          };
          loading = {
            refreshPeriod = "24h";
            strategy = "fast";
            downloads = {
              timeout = "60s";
              attempts = 5;
              cooldown = "10s";
            };
          };
        };

      caching = {
        minTime = "5m";
        maxTime = "30m";
        prefetching = true;
      };
    };
  };

  systemd.services.blocky = {
    after = [
      "unbound.service"
      "network-online.target"
    ];
    wants = [
      "unbound.service"
      "network-online.target"
    ];
  };
}
