{ config, ... }:

{
  age.secrets.runner-gitlab = {
    file = ../../../secrets/runner-gitlab.age;
    mode = "0400";
  };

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
      dockerVolumes = [ "/cache" ];
      dockerPrivileged = false;
    };
  };
}
