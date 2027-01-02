{
  inputs,
  lib,
  pkgs,
  ...
}:

let
  gufoPkg = inputs.gufo.packages.${pkgs.stdenv.hostPlatform.system}.default;
  gufoModelsDir = "/var/lib/gufo/models";
  gufoContinuationDir = "/var/lib/gufo/continuation";
in
{
  imports = [
    inputs.gufo.nixosModules.model-sync
  ];

  custom.proxmoxLxc.network = {
    address = "192.168.50.40/24";
    gateway = "192.168.50.1";
    dns = [
      "192.168.1.10"
      "192.168.1.11"
    ];
    domains = [ "home.arpa" ];
  };

  environment.systemPackages = [ gufoPkg ];

  users.users.ai.extraGroups = [
    "gufo"
    "render"
    "video"
  ];

  systemd.tmpfiles.rules = [
    "d ${gufoModelsDir} 0750 gufo gufo -"
    "d ${gufoContinuationDir} 0750 gufo gufo -"
  ];

  services.gufo-model-sync = {
    enable = true;
    package = gufoPkg;
    models = [ "qwen4-35b-a3b-q4" ];
    directory = gufoModelsDir;
    onCalendar = "daily";
    randomizedDelaySec = "30m";
  };

  services.llama-swap = {
    enable = true;
    listenAddress = "0.0.0.0";
    port = 8080;
    openFirewall = true;
    settings = {
      healthCheckTimeout = 600;
      models."qwen4-35b-a3b-q4" = {
        aliases = [
          "qwen"
          "qwen4"
        ];
        ttl = 300;
        checkEndpoint = "/ready";
        cmd = lib.concatStringsSep " " [
          "${gufoPkg}/bin/gufo"
          "serve"
          "--host 127.0.0.1"
          "--port \${PORT}"
          "--no-download"
          "llm"
          "--model qwen4-35b-a3b-q4"
          "--context 524288"
          "--served-model-name qwen4-35b-a3b-q4"
          "--served-model-name qwen"
          "--served-model-name qwen4"
          "--cache-disk ${gufoContinuationDir}"
          "--stall-timeout-ms 60000"
        ];
      };
    };
  };

  systemd.services.llama-swap = {
    environment = {
      GUFO_MODELS_DIR = gufoModelsDir;
      HOME = "/var/lib/gufo";
    };
    serviceConfig = {
      DynamicUser = lib.mkForce false;
      PrivateUsers = lib.mkForce false;
      PrivateMounts = lib.mkForce false;
      MemoryDenyWriteExecute = lib.mkForce false;
      ProtectKernelTunables = lib.mkForce false;
      ProtectProc = lib.mkForce "default";
      User = "gufo";
      Group = "gufo";
      SupplementaryGroups = [
        "render"
        "video"
      ];
      StateDirectory = "gufo";
      ReadWritePaths = [ "/var/lib/gufo" ];
      LimitMEMLOCK = "infinity";
      OOMScoreAdjust = 600;
      TimeoutStopSec = 180;
    };
  };
}
