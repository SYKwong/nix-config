{
  config,
  pkgs,
  ...
}:

let
  glanceDir = ./glance;
  glanceHelperPython = pkgs.python3.withPackages (ps: [
    ps.flask
    ps.requests
    ps.waitress
  ]);
in
{
  users.users.glance = {
    isSystemUser = true;
    group = "glance";
  };
  users.groups.glance = { };

  age.secrets = {
    apps-glance = {
      file = ../../../secrets/apps-glance.age;
      mode = "0400";
    };
    "apps-glance-services.yml" = {
      file = ../../../secrets/apps-glance-services.age;
      owner = "glance";
      group = "glance";
      mode = "0400";
    };
  };

  systemd.services.glance-helper = {
    description = "Glance qBittorrent stats helper";
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    wantedBy = [ "multi-user.target" ];

    serviceConfig = {
      ExecStart = "${glanceHelperPython}/bin/python3 ${./glance/glance_helper.py}";
      EnvironmentFile = config.age.secrets.apps-glance.path;
      Restart = "on-failure";
      RestartSec = "5s";
      DynamicUser = true;
      NoNewPrivileges = true;
      ProtectSystem = "strict";
      ProtectHome = true;
      PrivateTmp = true;
      LockPersonality = true;
      RestrictAddressFamilies = [
        "AF_INET"
        "AF_INET6"
      ];
    };
  };

  systemd.services.glance = {
    description = "Glance self-hosted dashboard";
    after = [
      "network-online.target"
      "glance-helper.service"
    ];
    wants = [
      "network-online.target"
      "glance-helper.service"
    ];
    wantedBy = [ "multi-user.target" ];
    restartTriggers = [
      config.age.secrets.apps-glance.file
      config.age.secrets."apps-glance-services.yml".file
    ];

    serviceConfig = {
      ExecStart = "${pkgs.glance}/bin/glance --config ${glanceDir}/glance.yml";
      WorkingDirectory = "${glanceDir}";
      EnvironmentFile = config.age.secrets.apps-glance.path;
      Restart = "on-failure";
      RestartSec = "5s";
      User = "glance";
      Group = "glance";
      NoNewPrivileges = true;
      ProtectSystem = "strict";
      ProtectHome = true;
      PrivateTmp = true;
      LockPersonality = true;
      RestrictAddressFamilies = [
        "AF_INET"
        "AF_INET6"
      ];
    };
  };

  networking.firewall.allowedTCPPorts = [ 8088 ];
}
