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

  renderHostConfig =
    name: info:
    let
      domain = info.domain or "local";
      aliases = getHostAliases name info;
    in
    if domain == "local" then
      ''
        Host ${
          lib.concatStringsSep " " (
            [
              name
              "${name}.local"
            ]
            ++ aliases
          )
        }
          User ${info.username}
      ''
    else
      ''
        Host ${lib.concatStringsSep " " ([ name ] ++ aliases)}
          HostName ${name}.${domain}
          User ${info.username}
          HostKeyAlias ${name}
      '';

  hostConfigs = lib.concatLines (lib.mapAttrsToList renderHostConfig hosts);

  autoProxmoxHostDefs = lib.mapAttrs (name: _: {
    hostName = "${name}.home.arpa";
    user = "root";
  }) (lib.filterAttrs (name: _: lib.hasPrefix "pve-" name) externalHosts);

  externalHostDefs = autoProxmoxHostDefs // {
    pbs = {
      hostName = "pbs.home.arpa";
      user = "root";
    };
    pdm = {
      hostName = "pdm.home.arpa";
      user = "root";
    };
    truenas = {
      hostName = "truenas.home.arpa";
      user = "truenas_admin";
    };
  };

  activeExternalHostConfigs = lib.filterAttrs (
    name: _: (externalHosts ? ${name}) && !(hosts ? ${name})
  ) externalHostDefs;

  externalHostConfigs = lib.concatLines (
    lib.mapAttrsToList (name: info: ''
      Host ${lib.concatStringsSep " " ([ name ] ++ (info.aliases or [ ]))}
        HostName ${info.hostName}
        User ${info.user}
        HostKeyAlias ${name}
    '') activeExternalHostConfigs
  );

  knownHostEntries = lib.mapAttrs (
    name: key:
    let
      domain = hosts.${name}.domain or "local";
    in
    {
      publicKey = key;
      extraHostNames = [
        "${name}.${domain}"
      ]
      ++ (lib.optionals (hosts ? ${name}) (getHostAliases name hosts.${name}));
    }
  ) effectiveSystemKeys;

  activeExternalKnownHosts = lib.filterAttrs (
    name: _: (externalHosts ? ${name}) && !(effectiveSystemKeys ? ${name})
  ) externalHostDefs;

  externalKnownHosts = lib.mapAttrs (name: info: {
    publicKey = externalHosts.${name};
    extraHostNames = [ info.hostName ] ++ (info.aliases or [ ]);
  }) activeExternalKnownHosts;
in
{
  programs.ssh = {
    extraConfig = hostConfigs + externalHostConfigs;

    knownHosts = knownHostEntries // externalKnownHosts;
  };
}
