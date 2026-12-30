let
  aiAddress = "192.168.50.40";
  haApps1Address = "192.168.50.21";
  haApps2Address = "192.168.50.22";
  pbsAddress = "192.168.50.9";
  pveAix1proAddress = "192.168.50.11";
  pveN150Address = "192.168.50.10";
  truenasAddress = "192.168.51.10";
  unifiAddress = "192.168.1.2";

  haFailoverExtraConfig = ''
    proxy_connect_timeout 2s;
    proxy_next_upstream error timeout http_502 http_503 http_504;
  '';

  proxmoxExtraConfig = ''
    proxy_buffering off;
    proxy_read_timeout 3600s;
    proxy_send_timeout 3600s;
    client_max_body_size 0;
  '';
in
{
  domain = "kyle-kwong.com";

  upstreams = {
    ha_apps_glance.servers = {
      "${haApps1Address}:8088" = {
        max_fails = 2;
        fail_timeout = "15s";
      };
      "${haApps2Address}:8088" = {
        backup = true;
        max_fails = 2;
        fail_timeout = "15s";
      };
    };

    ha_apps_gatus.servers = {
      "${haApps1Address}:8080" = {
        max_fails = 2;
        fail_timeout = "15s";
      };
      "${haApps2Address}:8080" = {
        backup = true;
        max_fails = 2;
        fail_timeout = "15s";
      };
    };

    ha_apps_beszel.servers = {
      "${haApps1Address}:8090" = {
        max_fails = 2;
        fail_timeout = "15s";
      };
      "${haApps2Address}:8090" = {
        backup = true;
        max_fails = 2;
        fail_timeout = "15s";
      };
    };

    proxmox_cluster.servers = {
      "${pveAix1proAddress}:8006" = {
        max_fails = 2;
        fail_timeout = "10s";
      };
      "${pveN150Address}:8006" = {
        backup = true;
        max_fails = 2;
        fail_timeout = "10s";
      };
    };
  };

  hosts = {
    "home.kyle-kwong.com" = {
      name = "Glance";
      proxyPass = "http://ha_apps_glance";
      extraConfig = haFailoverExtraConfig;
      allowWan = true;
    };

    "status.kyle-kwong.com" = {
      name = "Gatus";
      proxyPass = "http://ha_apps_gatus";
      extraConfig = haFailoverExtraConfig;
    };

    "monitor.kyle-kwong.com" = {
      name = "Beszel";
      proxyPass = "http://ha_apps_beszel";
      extraConfig = haFailoverExtraConfig;
    };

    "ai.kyle-kwong.com" = {
      name = "Gufo AI";
      proxyPass = "http://${aiAddress}:8080";
      extraConfig = ''
        proxy_buffering off;
        proxy_read_timeout 600s;
        proxy_send_timeout 600s;
        client_max_body_size 100M;
      '';
    };

    "comfyui.kyle-kwong.com" = {
      name = "ComfyUI";
      proxyPass = "http://${aiAddress}:8188";
      extraConfig = ''
        proxy_buffering off;
        proxy_read_timeout 3600s;
        proxy_send_timeout 3600s;
        client_max_body_size 100M;
      '';
    };

    "chat.kyle-kwong.com" = {
      name = "Open WebUI";
      proxyPass = "http://${truenasAddress}:8087";
      extraConfig = ''
        proxy_buffering off;
        proxy_read_timeout 600s;
        proxy_send_timeout 600s;
        client_max_body_size 100M;
      '';
    };

    "proxmox.kyle-kwong.com" = {
      name = "Proxmox";
      proxyPass = "https://proxmox_cluster";
      extraConfig = proxmoxExtraConfig + ''
        proxy_connect_timeout 3s;
        proxy_next_upstream error timeout http_502 http_503 http_504;
      '';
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

    "pbs.kyle-kwong.com" = {
      name = "Proxmox Backup Server";
      proxyPass = "https://${pbsAddress}:8007";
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

    "cache.kyle-kwong.com" = {
      name = "Attic Nix Cache";
      proxyPass = "http://${truenasAddress}:8086";
      allowWan = true;
      monitor = false;
      extraConfig = ''
        client_max_body_size 0;
        proxy_request_buffering off;
        proxy_buffering off;
        proxy_read_timeout 600s;
        proxy_send_timeout 600s;
        limit_except GET HEAD {
          allow 192.168.50.30;
          allow 192.168.1.0/24;
          deny all;
        }
      '';
    };
  };
}
