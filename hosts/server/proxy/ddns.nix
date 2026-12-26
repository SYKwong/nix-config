{
  config,
  lib,
  pkgs,
  ...
}:

let
  routes = import ./routes.nix;
  zoneName = routes.domain;
  wildcardRecord = "*.${zoneName}";
  wanDomains = builtins.attrNames (lib.filterAttrs (_: route: route.allowWan or false) routes.hosts);
  proxyLanAddress = lib.head (lib.splitString "/" config.custom.proxmoxVm.network.address);

  syncCloudflareLanWildcard = pkgs.writeShellApplication {
    name = "sync-cloudflare-lan-wildcard";
    runtimeInputs = [
      pkgs.curl
      pkgs.jq
    ];
    text = ''
      zones_json=$(curl -fsS -G \
        -H "Authorization: Bearer $CLOUDFLARE_API_TOKEN" \
        --data-urlencode "name=${zoneName}" \
        "https://api.cloudflare.com/client/v4/zones")

      if [ "$(printf '%s' "$zones_json" | jq -r '.success')" != "true" ]; then
        printf 'Failed to query Cloudflare zone: %s\n' "$(printf '%s' "$zones_json" | jq -c '.errors')" >&2
        exit 1
      fi

      zone_id=$(printf '%s' "$zones_json" | jq -r '.result[0].id // empty')
      if [ -z "$zone_id" ]; then
        printf 'Zone not found: %s\n' "${zoneName}" >&2
        exit 1
      fi

      records_json=$(curl -fsS -G \
        -H "Authorization: Bearer $CLOUDFLARE_API_TOKEN" \
        --data-urlencode "type=A" \
        --data-urlencode "name=${wildcardRecord}" \
        "https://api.cloudflare.com/client/v4/zones/$zone_id/dns_records")

      if [ "$(printf '%s' "$records_json" | jq -r '.success')" != "true" ]; then
        printf 'Failed to query DNS record: %s\n' "$(printf '%s' "$records_json" | jq -c '.errors')" >&2
        exit 1
      fi

      record_id=$(printf '%s' "$records_json" | jq -r '.result[0].id // empty')
      current_content=$(printf '%s' "$records_json" | jq -r '.result[0].content // empty')
      current_proxied=$(printf '%s' "$records_json" | jq -r 'if (.result[0] | has("proxied")) then (.result[0].proxied | tostring) else empty end')

      if [ "$current_content" = "${proxyLanAddress}" ] && [ "$current_proxied" = "false" ]; then
        printf 'LAN wildcard A record %s is already up to date (%s, proxied=false)\n' "${wildcardRecord}" "${proxyLanAddress}"
        exit 0
      fi

      payload=$(jq -n \
        --arg name "${wildcardRecord}" \
        --arg content "${proxyLanAddress}" \
        '{
          type: "A",
          name: $name,
          content: $content,
          ttl: 1,
          proxied: false,
          comment: "Managed by nix-config/proxy (LAN wildcard baseline)"
        }')

      if [ -n "$record_id" ]; then
        resp_json=$(curl -fsS -X PUT \
          -H "Authorization: Bearer $CLOUDFLARE_API_TOKEN" \
          -H "Content-Type: application/json" \
          --data "$payload" \
          "https://api.cloudflare.com/client/v4/zones/$zone_id/dns_records/$record_id")
      else
        resp_json=$(curl -fsS -X POST \
          -H "Authorization: Bearer $CLOUDFLARE_API_TOKEN" \
          -H "Content-Type: application/json" \
          --data "$payload" \
          "https://api.cloudflare.com/client/v4/zones/$zone_id/dns_records")
      fi

      if [ "$(printf '%s' "$resp_json" | jq -r '.success')" != "true" ]; then
        printf 'Failed to update LAN wildcard DNS record: %s\n' "$(printf '%s' "$resp_json" | jq -c '.errors')" >&2
        exit 1
      fi

      printf 'Synced LAN wildcard A record %s -> %s (proxied=false)\n' "${wildcardRecord}" "${proxyLanAddress}"
    '';
  };
in
{
  services.cloudflare-ddns = {
    enable = true;
    domains = [ zoneName ] ++ wanDomains;
    proxied = "true";
    provider.ipv6 = "none";
    recordComment = "Managed by nix-config/proxy (WAN DDNS)";
    credentialsFile = config.age.secrets.proxy-cloudflare.path;
  };

  systemd.services.proxy-lan-wildcard-dns = {
    description = "Sync Cloudflare LAN wildcard A record (${wildcardRecord} -> ${proxyLanAddress})";
    after = [
      "network-online.target"
      "cloudflare-ddns.service"
    ];
    wants = [ "network-online.target" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      EnvironmentFile = config.age.secrets.proxy-cloudflare.path;
      ExecStart = "${syncCloudflareLanWildcard}/bin/sync-cloudflare-lan-wildcard";
      DynamicUser = true;
      NoNewPrivileges = true;
      ProtectSystem = "strict";
      ProtectHome = true;
      PrivateTmp = true;
    };
  };
}
