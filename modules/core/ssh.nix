{
  lib,
  username,
  hosts ? { },
  ...
}:

let
  keys = import ../../secrets/keys.nix;
  externalHosts = keys.externalHosts or { };
  otherMachines = [ ];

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
  }) keys.systems;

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

  users.users."${username}".openssh.authorizedKeys.keys =
    builtins.attrValues keys.users ++ otherMachines;

  programs.ssh = {
    extraConfig = hostConfigs + sshJumpHostConfig;

    knownHosts = knownHostEntries // sshJumpKnownHost;
  };
}
