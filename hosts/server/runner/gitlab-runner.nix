{ config, ... }:

{
  age.secrets.runner-gitlab = {
    file = ../../../secrets/runner-gitlab.age;
    mode = "0400";
  };

  systemd.tmpfiles.rules = [
    "d /var/lib/gitlab-runner/cache 0755 root root -"
  ];

  services.gitlab-runner = {
    enable = true;
    settings = {
      concurrent = 2;
      check_interval = 1;
    };
    services.home-runner = {
      authenticationTokenConfigFile = config.age.secrets.runner-gitlab.path;
      executor = "docker";
      dockerImage = "nixos/nix:latest";
      dockerVolumes = [ "/var/lib/gitlab-runner/cache:/cache" ];
      dockerPrivileged = false;
    };
  };
}
