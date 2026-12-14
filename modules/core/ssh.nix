{ lib, username, ... }:

let
  keys = import ../../secrets/keys.nix;
  agenixKeys = keys.agenix or { };
  otherMachines = [ ];

  isSshPublicKey =
    key: lib.hasPrefix "ssh-" key || lib.hasPrefix "ecdsa-" key || lib.hasPrefix "sk-" key;
  legacySshUserKeys = lib.filter isSshPublicKey (builtins.attrValues (agenixKeys.users or { }));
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
}
