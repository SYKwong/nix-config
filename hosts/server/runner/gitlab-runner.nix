{
  config,
  lib,
  pkgs,
  ...
}:

let
  installRunnerCredentials = pkgs.writeShellScript "install-runner-credentials" ''
    ${pkgs.coreutils}/bin/install -m 0400 "$CREDENTIALS_DIRECTORY/wallpaper-key" /run/gitlab-runner/wallpaper-key
    ${pkgs.coreutils}/bin/install -m 0400 "$CREDENTIALS_DIRECTORY/attic-token" /run/gitlab-runner/attic-token
  '';
in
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
    runner-wallpaper-key = {
      file = ../../../secrets/runner-wallpaper-key.age;
      mode = "0400";
    };
    runner-attic-token = {
      file = ../../../secrets/runner-attic-token.age;
      mode = "0400";
    };
  };

  programs.git.enable = true;

  programs.ssh = {
    knownHosts."gitlab.com".publicKey =
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAfuCHKVTjquxvt6CM6tdG4SLp1Btn/nOeHHE5UOzRdf";
    extraConfig = ''
      Host gitlab.com
        IdentityFile /run/gitlab-runner/wallpaper-key
        IdentitiesOnly yes
    '';
  };

  environment.systemPackages = [
    pkgs.attic-client
    pkgs.dix
  ];

  systemd.tmpfiles.rules = [
    "d /var/lib/gitlab-runner/cache 0755 root root -"
  ];

  systemd.services.gitlab-runner = {
    reloadIfChanged = lib.mkForce false;
    restartTriggers = [
      config.age.secrets.runner-wallpaper-key.file
      config.age.secrets.runner-attic-token.file
    ];
    serviceConfig = {
      LoadCredential = [
        "wallpaper-key:${config.age.secrets.runner-wallpaper-key.path}"
        "attic-token:${config.age.secrets.runner-attic-token.path}"
      ];
      RuntimeDirectory = [ "gitlab-runner" ];
      RuntimeDirectoryMode = "0700";
      ExecStartPre = lib.mkAfter [ "${installRunnerCredentials}" ];
    };
  };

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
