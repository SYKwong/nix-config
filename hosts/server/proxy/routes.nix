let
  appsAddress = "192.168.50.20";
  pveAix1proAddress = "192.168.50.11";
  pveN150Address = "192.168.50.10";
  truenasAddress = "192.168.51.10";
  unifiAddress = "192.168.1.2";

  proxmoxExtraConfig = ''
    proxy_buffering off;
    proxy_read_timeout 3600s;
    proxy_send_timeout 3600s;
    client_max_body_size 0;
  '';
in
{
  domain = "kyle-kwong.com";

  hosts = {
    "home.kyle-kwong.com" = {
      name = "Glance";
      proxyPass = "http://${appsAddress}:8088";
      allowWan = true;
    };

    "status.kyle-kwong.com" = {
      name = "Gatus";
      proxyPass = "http://${appsAddress}:8080";
    };

    "proxmox.kyle-kwong.com" = {
      name = "Proxmox";
      proxyPass = "https://${pveAix1proAddress}:8006";
      extraConfig = proxmoxExtraConfig;
      monitor = false;
    };

    "pve-aix1pro.kyle-kwong.com" = {
      name = "Proxmox (AI X1 Pro)";
      proxyPass = "https://${pveAix1proAddress}:8006";
      extraConfig = proxmoxExtraConfig;
    };

    "pve-n150.kyle-kwong.com" = {
      name = "Proxmox (N150)";
      proxyPass = "https://${pveN150Address}:8006";
      extraConfig = proxmoxExtraConfig;
    };

    "ui.kyle-kwong.com" = {
      name = "UniFi";
      proxyPass = "https://${unifiAddress}:11443";
      extraConfig = ''
        proxy_buffering off;
      '';
    };

    "truenas.kyle-kwong.com" = {
      name = "TrueNAS";
      proxyPass = "https://${truenasAddress}:8443";
      extraConfig = ''
        proxy_read_timeout 3600s;
        proxy_send_timeout 3600s;
        client_max_body_size 0;
      '';
    };

    "jellyfin.kyle-kwong.com" = {
      name = "Jellyfin";
      proxyPass = "http://${truenasAddress}:8096";
      extraConfig = ''
        proxy_buffering off;
      '';
    };

    "navidrome.kyle-kwong.com" = {
      name = "Navidrome";
      proxyPass = "http://${truenasAddress}:4533";
    };

    "qbittorrent.kyle-kwong.com" = {
      name = "qBittorrent";
      proxyPass = "http://${truenasAddress}:8085";
    };

    "metube.kyle-kwong.com" = {
      name = "MeTube";
      proxyPass = "http://${truenasAddress}:8081";
    };

    "filebrowser.kyle-kwong.com" = {
      name = "FileBrowser";
      proxyPass = "http://${truenasAddress}:8082";
      extraConfig = ''
        client_max_body_size 0;
        proxy_request_buffering off;
      '';
    };
  };
}
