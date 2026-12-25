{ config, lib, ... }:

let
  routes = import ./routes.nix;
  acmeDomain = routes.domain;

  lanOnlyConfig = ''
    allow 192.168.0.0/16;
    allow 10.0.0.0/8;
    allow 172.16.0.0/12;
    allow 127.0.0.1;
    allow ::1;
    deny all;
  '';

  mkProxyHost =
    {
      proxyPass,
      extraConfig ? "",
      allowWan ? false,
    }:
    {
      useACMEHost = acmeDomain;
      forceSSL = true;
      extraConfig = lib.optionalString (!allowWan) lanOnlyConfig;
      locations."/" = {
        inherit proxyPass extraConfig;
        proxyWebsockets = true;
      };
    };
in
{
  security.acme = {
    acceptTerms = true;
    certs.${acmeDomain} = {
      extraDomainNames = [ "*.${acmeDomain}" ];
      dnsProvider = "cloudflare";
      dnsAuthoritativePropagationCheck = false;
      dnsRecursivePropagationCheck = false;
      extraLegoFlags = [
        "--dns.propagation.wait"
        "15s"
      ];
      environmentFile = config.age.secrets.proxy-cloudflare.path;
      group = config.services.nginx.group;
    };
  };

  services.nginx = {
    enable = true;
    recommendedProxySettings = true;
    recommendedTlsSettings = true;
    recommendedOptimisation = true;
    recommendedGzipSettings = true;
    clientMaxBodySize = "2000m";
    proxyTimeout = "90s";
    upstreams = routes.upstreams or { };

    virtualHosts = {
      "_" = {
        default = true;
        rejectSSL = true;
        locations."/".return = "444";
      };
    }
    // lib.mapAttrs (
      _: route:
      mkProxyHost {
        inherit (route) proxyPass;
        extraConfig = route.extraConfig or "";
        allowWan = route.allowWan or false;
      }
    ) routes.hosts;
  };

  networking.firewall.allowedTCPPorts = [
    80
    443
  ];
}
