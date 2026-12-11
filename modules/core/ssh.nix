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

  sshJumpHostConfig = lib.optionalString (externalHosts ? "ssh-jump") ''
    Host ssh-jump
      HostName 192.168.50.217
      User ssh-jump
      HostKeyAlias ssh-jump
  '';

  knownHostEntries = lib.mapAttrs (name: key: {
    publicKey = key;
    extraHostNames = [
      "${name}.local"
    ]
    ++ (lib.optionals (hosts ? ${name}) (getHostAliases name hosts.${name}));
  }) effectiveSystemKeys;

  sshJumpKnownHost = lib.optionalAttrs (externalHosts ? "ssh-jump") {
    "ssh-jump" = {
      publicKey = externalHosts."ssh-jump";
      extraHostNames = [ "192.168.50.217" ];
    };
  };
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
    extraConfig = hostConfigs + sshJumpHostConfig;

    knownHosts = knownHostEntries // sshJumpKnownHost;
  };
}
