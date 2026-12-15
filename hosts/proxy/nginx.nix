{ config, lib, ... }:

let
  acmeDomain = "kyle-kwong.com";
  appsAddress = "192.168.50.20";
  proxmoxAddress = "192.168.50.10";
  truenasAddress = "192.168.51.10";
  unifiAddress = "192.168.1.2";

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

    virtualHosts = {
      "_" = {
        default = true;
        rejectSSL = true;
        locations."/".return = "444";
      };

      "home.kyle-kwong.com" = mkProxyHost {
        proxyPass = "http://${appsAddress}:8088";
        allowWan = true;
      };

      "proxmox.kyle-kwong.com" = mkProxyHost {
        proxyPass = "https://${proxmoxAddress}:8006";
        extraConfig = ''
          proxy_buffering off;
          proxy_read_timeout 3600s;
          proxy_send_timeout 3600s;
          client_max_body_size 0;
        '';
      };

      "ui.kyle-kwong.com" = mkProxyHost {
        proxyPass = "https://${unifiAddress}:11443";
        extraConfig = ''
          proxy_buffering off;
        '';
      };

      "truenas.kyle-kwong.com" = mkProxyHost {
        proxyPass = "https://${truenasAddress}:8443";
        extraConfig = ''
          proxy_read_timeout 3600s;
          proxy_send_timeout 3600s;
          client_max_body_size 0;
        '';
      };

      "dockge-truenas.kyle-kwong.com" = mkProxyHost {
        proxyPass = "http://${truenasAddress}:5001";
        extraConfig = ''
          proxy_read_timeout 3600s;
          proxy_send_timeout 3600s;
        '';
      };

      "jellyfin.kyle-kwong.com" = mkProxyHost {
        proxyPass = "http://${truenasAddress}:8096";
        extraConfig = ''
          proxy_buffering off;
        '';
      };

      "navidrome.kyle-kwong.com" = mkProxyHost {
        proxyPass = "http://${truenasAddress}:4533";
      };

      "qbittorrent.kyle-kwong.com" = mkProxyHost {
        proxyPass = "http://${truenasAddress}:8085";
      };

      "metube.kyle-kwong.com" = mkProxyHost {
        proxyPass = "http://${truenasAddress}:8081";
      };

      "filebrowser.kyle-kwong.com" = mkProxyHost {
        proxyPass = "http://${truenasAddress}:8082";
        extraConfig = ''
          client_max_body_size 0;
          proxy_request_buffering off;
        '';
      };
    };
  };

  networking.firewall.allowedTCPPorts = [
    80
    443
  ];
}
