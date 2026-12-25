{ lib, ... }:

let
  routes = import ../proxy/routes.nix;

  stripScheme = url: lib.removePrefix "https://" (lib.removePrefix "http://" url);

  resolveGroup =
    hostname: route:
    route.group or (
      if
        lib.hasPrefix "proxmox." hostname
        || lib.hasPrefix "pve-" hostname
        || lib.hasPrefix "truenas." hostname
      then
        "Physical Hosts"
      else if route.allowWan or false then
        "WAN"
      else
        "LAN"
    );

  mkEndpoint = hostname: route: {
    name = "${route.name} (${stripScheme route.proxyPass})";
    group = resolveGroup hostname route;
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
        custom-css = ''
          .container.max-w-7xl {
            max-width: 100% !important;
            padding-left: 2rem !important;
            padding-right: 2rem !important;
          }
          @media (min-width: 1280px) {
            .grid.lg\:grid-cols-3 {
              grid-template-columns: repeat(auto-fill, minmax(24rem, 1fr)) !important;
            }
          }
        '';
      };
      endpoints = lib.mapAttrsToList mkEndpoint (
        lib.filterAttrs (_: route: route.monitor or true) routes.hosts
      );
    };
  };
}
