{
  config,
  lib,
  pkgs,
  hosts ? { },
  hostname ? "runner",
  ...
}:

let
  keys = import ../../../secrets/keys.nix;
  cdDeployServers = import ./cd-deploy-servers.nix { inherit pkgs hostname; };
  serverHosts = lib.filterAttrs (_: info: (info.role or "workstation") == "server") hosts;

  serverSshConfig = lib.concatLines (
    lib.mapAttrsToList (
      name: info:
      let
        domain = info.domain or "home.arpa";
        hostName = if name == hostname then "127.0.0.1" else "${name}.${domain}";
      in
      ''
        Host ${name}
          HostName ${hostName}
          User ${info.username}
          HostKeyAlias ${name}
          IdentityFile /run/gitlab-runner/deploy-key
          IdentitiesOnly yes
      ''
    ) serverHosts
  );

  serverKnownHosts = lib.mapAttrs (name: info: {
    publicKey = keys.systems.${name};
    extraHostNames = [ "${name}.${info.domain or "home.arpa"}" ];
  }) (lib.filterAttrs (name: _: (keys.systems or { }) ? ${name}) serverHosts);

  installRunnerCredentials = pkgs.writeShellScript "install-runner-credentials" ''
    ${pkgs.coreutils}/bin/install -m 0400 "$CREDENTIALS_DIRECTORY/wallpaper-key" /run/gitlab-runner/wallpaper-key
    ${pkgs.coreutils}/bin/install -m 0400 "$CREDENTIALS_DIRECTORY/attic-token" /run/gitlab-runner/attic-token
    ${pkgs.coreutils}/bin/install -m 0400 "$CREDENTIALS_DIRECTORY/deploy-key" /run/gitlab-runner/deploy-key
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
    runner-deploy-key = {
      file = ../../../secrets/runner-deploy-key.age;
      mode = "0400";
    };
  };

  nix.settings = {
    min-free = 20 * 1024 * 1024 * 1024;
    max-free = 45 * 1024 * 1024 * 1024;
  };

  programs.git.enable = true;

  programs.ssh = {
    knownHosts = serverKnownHosts // {
      "gitlab.com".publicKey =
        "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAfuCHKVTjquxvt6CM6tdG4SLp1Btn/nOeHHE5UOzRdf";
    };
    extraConfig = ''
      Host gitlab.com
        IdentityFile /run/gitlab-runner/wallpaper-key
        IdentitiesOnly yes
    ''
    + serverSshConfig;
  };

  environment.systemPackages = [
    pkgs.attic-client
    pkgs.dix
    cdDeployServers
  ];

  systemd.tmpfiles.rules = [
    "d /var/lib/gitlab-runner/cache 0755 root root -"
  ];

  systemd.services.gitlab-runner = {
    reloadIfChanged = lib.mkForce false;
    restartTriggers = [
      config.age.secrets.runner-wallpaper-key.file
      config.age.secrets.runner-attic-token.file
      config.age.secrets.runner-deploy-key.file
    ];
    serviceConfig = {
      LoadCredential = [
        "wallpaper-key:${config.age.secrets.runner-wallpaper-key.path}"
        "attic-token:${config.age.secrets.runner-attic-token.path}"
        "deploy-key:${config.age.secrets.runner-deploy-key.path}"
      ];
      RuntimeDirectory = [ "gitlab-runner" ];
      RuntimeDirectoryMode = "0700";
      ExecStartPre = lib.mkAfter [ "${installRunnerCredentials}" ];
      KillSignal = "SIGQUIT";
      KillMode = "process";
      TimeoutStopSec = "30min";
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
      cdDeployServers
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
