{
  lib,
  hosts ? { },
  ...
}:

let
  keys = import ../../../secrets/keys.nix;
  agenixKeys = keys.agenix or { };
  externalHosts = keys.externalHosts or { };

  isSshPublicKey =
    key: lib.hasPrefix "ssh-" key || lib.hasPrefix "ecdsa-" key || lib.hasPrefix "sk-" key;
  legacySshSystemKeys = lib.filterAttrs (_: isSshPublicKey) (agenixKeys.systems or { });
  # Prefer primary ECDSA P-384 host keys, falling back to legacy Ed25519 host keys until migrated
  effectiveSystemKeys = legacySshSystemKeys // (keys.systems or { });

  getHostAliases =
    name: info:
    let
      hasKyleSuffix = lib.hasSuffix "-kyle" info.username;
      alias = if hasKyleSuffix then lib.removeSuffix "-kyle" info.username else "";
      autoAliases = lib.optional (alias != name && alias != "") alias;
    in
    lib.unique (autoAliases ++ (info.aliases or [ ]));

  hostConfigs = lib.concatLines (
    lib.mapAttrsToList (name: info: ''
      Host ${
        lib.concatStringsSep " " (
          [
            name
            "${name}.local"
          ]
          ++ (getHostAliases name info)
        )
      }
        User ${info.username}
    '') hosts
  );

  externalHostDefs = {
    docker = {
      hostName = "docker.home.arpa";
      user = "docker";
    };
    proxmox = {
      hostName = "proxmox.home.arpa";
      user = "root";
      aliases = [ "pve" ];
    };
    "ssh-jump" = {
      hostName = "ssh-jump.home.arpa";
      user = "ssh-jump";
    };
    truenas = {
      hostName = "truenas.home.arpa";
      user = "truenas_admin";
    };
    unifi = {
      hostName = "unifi.home.arpa";
      user = "unifi";
    };
  };

  activeExternalHosts = lib.filterAttrs (name: _: externalHosts ? ${name}) externalHostDefs;

  externalHostConfigs = lib.concatLines (
    lib.mapAttrsToList (name: info: ''
      Host ${lib.concatStringsSep " " ([ name ] ++ (info.aliases or [ ]))}
        HostName ${info.hostName}
        User ${info.user}
        HostKeyAlias ${name}
    '') activeExternalHosts
  );

  knownHostEntries = lib.mapAttrs (name: key: {
    publicKey = key;
    extraHostNames = [
      "${name}.local"
    ]
    ++ (lib.optionals (hosts ? ${name}) (getHostAliases name hosts.${name}));
  }) effectiveSystemKeys;

  externalKnownHosts = lib.mapAttrs (name: info: {
    publicKey = externalHosts.${name};
    extraHostNames = [ info.hostName ] ++ (info.aliases or [ ]);
  }) activeExternalHosts;
in
{
  programs.ssh = {
    extraConfig = hostConfigs + externalHostConfigs;

    knownHosts = knownHostEntries // externalKnownHosts;
  };
}
