{
  config,
  lib,
  username,
  ...
}:

{
  # Override nixos-hardware's 0x10 (DC_DISABLE_PSR) to also disable PSR-SU (0x200)
  # and Panel Replay (0x400), preventing dmub_replay_enable resume warnings/lag
  # while keeping Display IPS (0x800) enabled.
  boot.kernelParams = lib.mkAfter [ "amdgpu.dcdebugmask=0x610" ];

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
