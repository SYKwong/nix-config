{
  config,
  lib,
  username,
  ...
}:

{
  custom.vpn.wireguard = {
    enable = true;
    configFile = config.age.secrets.wireguard-fw16.path;
  };

  age.secrets = {
    wireguard-fw16.file = ../../../secrets/wireguard-fw16.age;

    ssh-jump-fw16 = {
      file = ../../../secrets/ssh-jump-fw16.age;
      owner = username;
      group = "users";
      mode = "0400";
    };
  };

  # Prepend Include before Host blocks from modules/profiles/workstation/ssh.nix so it applies unconditionally
  programs.ssh.extraConfig = lib.mkBefore ''
    Include ${config.age.secrets.ssh-jump-fw16.path}
  '';
}
