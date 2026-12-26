{ config, pkgs, ... }:

{
  age.secrets = {
    runner-gitlab = {
      file = ../../../secrets/runner-gitlab.age;
      mode = "0400";
    };
    runner-gitlab-nix = {
      file = ../../../secrets/runner-gitlab-nix.age;
      mode = "0400";
    };
  };

  programs.git.enable = true;

  environment.systemPackages = [
    pkgs.dix
  ];

  systemd.tmpfiles.rules = [
    "d /var/lib/gitlab-runner/cache 0755 root root -"
  ];

  services.gitlab-runner = {
    enable = true;
    extraPackages = with pkgs; [
      bash
      coreutils
      git
      gnugrep
      nix
    ];
    settings = {
      concurrent = 2;
      check_interval = 1;
    };
    services = {
      home-runner = {
        authenticationTokenConfigFile = config.age.secrets.runner-gitlab.path;
        executor = "docker";
        dockerImage = "nixos/nix:latest";
        dockerVolumes = [ "/var/lib/gitlab-runner/cache:/cache" ];
        dockerPrivileged = false;
      };
      nix-runner = {
        authenticationTokenConfigFile = config.age.secrets.runner-gitlab-nix.path;
        executor = "shell";
      };
    };
  };
}
