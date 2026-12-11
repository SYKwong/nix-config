{
  lib,
  username,
  hosts ? { },
  ...
}:

let
  keys = import ../../secrets/keys.nix;
  agenixKeys = keys.agenix or { };
  externalHosts = keys.externalHosts or { };
  otherMachines = [ ];

  isSshPublicKey =
    key: lib.hasPrefix "ssh-" key || lib.hasPrefix "ecdsa-" key || lib.hasPrefix "sk-" key;
  legacySshUserKeys = lib.filter isSshPublicKey (builtins.attrValues (agenixKeys.users or { }));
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
      hostName = "192.168.50.246";
      user = "docker";
    };
    nas = {
      hostName = "192.168.50.32";
      user = "kylekwong";
      aliases = [ "media" ];
    };
    proxmox = {
      hostName = "192.168.50.10";
      user = "root";
      aliases = [ "pve" ];
    };
    "ssh-jump" = {
      hostName = "192.168.50.217";
      user = "ssh-jump";
    };
    truenas = {
      hostName = "192.168.51.10";
      user = "truenas_admin";
    };
    unifi = {
      hostName = "192.168.1.2";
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
  services.openssh = {
    enable = true;
    hostKeys = [
      {
        path = "/etc/ssh/ssh_host_ecdsa_key";
        type = "ecdsa";
        bits = 384;
      }
      {
        path = "/etc/ssh/ssh_host_ed25519_key";
        type = "ed25519";
      }
    ];
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      AuthenticationMethods = "publickey";
      PermitRootLogin = "no";
      AllowUsers = [ username ];
      MaxAuthTries = 3;
      LoginGraceTime = 20;
    };
  };

  users.users."${username}".openssh.authorizedKeys.keys = lib.unique (
    (builtins.attrValues (keys.users or { })) ++ legacySshUserKeys ++ otherMachines
  );

  programs.ssh = {
    extraConfig = hostConfigs + externalHostConfigs;

    knownHosts = knownHostEntries // externalKnownHosts;
  };
}
