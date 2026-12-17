{ lib, ... }:

let
  routes = import ../proxy/routes.nix;

  stripScheme = url: lib.removePrefix "https://" (lib.removePrefix "http://" url);

  mkEndpoint = hostname: route: {
    name = "${route.name} (${stripScheme route.proxyPass})";
    group = if route.allowWan or false then "WAN" else "LAN";
    url = "https://${hostname}/";
    interval = "1m";
    client.timeout = "10s";
    conditions = [
      "[STATUS] == 200"
      "[CERTIFICATE_EXPIRATION] > 168h"
    ];
  };
in
{
  services.gatus = {
    enable = true;
    openFirewall = true;
    settings = {
      web.port = 8080;
      storage = {
        type = "sqlite";
        path = "/var/lib/gatus/data.db";
      };
      ui = {
        title = "Homelab Status | Gatus";
        dashboard-heading = "Homelab Active Hosts";
        dashboard-subheading = "Reverse-proxied services managed via nix-config";
        dark-mode = true;
        default-sort-by = "group";
      };
      endpoints = lib.mapAttrsToList mkEndpoint routes.hosts;
    };
  };
}
