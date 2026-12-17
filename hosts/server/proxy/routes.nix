let
  appsAddress = "192.168.50.20";
  proxmoxAddress = "192.168.50.10";
  truenasAddress = "192.168.51.10";
  unifiAddress = "192.168.1.2";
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
      proxyPass = "https://${proxmoxAddress}:8006";
      extraConfig = ''
        proxy_buffering off;
        proxy_read_timeout 3600s;
        proxy_send_timeout 3600s;
        client_max_body_size 0;
      '';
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

    "dockge.kyle-kwong.com" = {
      name = "Dockge";
      proxyPass = "http://${truenasAddress}:5001";
      extraConfig = ''
        proxy_read_timeout 3600s;
        proxy_send_timeout 3600s;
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
