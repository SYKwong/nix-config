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
  gufoServeWithIdleComfyuiFree = pkgs.writeShellApplication {
    name = "gufo-serve-with-idle-comfyui-free";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.curl
      pkgs.jq
    ];
    text = ''
      comfyui_url="http://127.0.0.1:8188"
      queue_json="$(curl -sf --max-time 3 "$comfyui_url/queue" || true)"
      if [ -n "$queue_json" ] && [ "$(jq -r '((.queue_running // []) | length) + ((.queue_pending // []) | length)' <<<"$queue_json" 2>/dev/null || echo 1)" -eq 0 ]; then
        if curl -sf --max-time 5 -X POST "$comfyui_url/free" \
          -H "Content-Type: application/json" \
          -d '{"unload_models":true,"free_memory":true}' >/dev/null; then
          sleep 1
        fi
      fi
      exec ${gufoPkg}/bin/gufo "$@"
    '';
  };
in
{
  imports = [
    inputs.gufo.nixosModules.model-sync
  ];

  nixpkgs.config.rocmSupport = true;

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
    "comfyui"
    "gufo"
    "render"
    "video"
  ];

  systemd.tmpfiles.rules = [
    "d ${gufoModelsDir} 0750 gufo gufo -"
    "d ${gufoContinuationDir} 0750 gufo gufo -"
    "d /var/lib/comfyui/models 2775 comfyui comfyui -"
    "d /var/lib/comfyui/models/checkpoints 2775 comfyui comfyui -"
    "d /var/lib/comfyui/models/diffusion_models 2775 comfyui comfyui -"
    "d /var/lib/comfyui/models/loras 2775 comfyui comfyui -"
    "d /var/lib/comfyui/models/text_encoders 2775 comfyui comfyui -"
    "d /var/lib/comfyui/models/vae 2775 comfyui comfyui -"
    "d /var/lib/comfyui/output 2775 comfyui comfyui -"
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
          "${gufoServeWithIdleComfyuiFree}/bin/gufo-serve-with-idle-comfyui-free"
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

  networking.firewall.allowedTCPPorts = [ 8188 ];

  services.comfyui = {
    enable = true;
    listen = [ "0.0.0.0" ];
    port = 8188;
    extraArgs = [ "--enable-manager" ];
    extraPackages = ps: [ ps.comfyui-manager ];
  };

  systemd.services.comfyui = {
    # Work around ROCm 7.x + PyTorch idle busy-poll that pins one CPU core at 100%.
    environment = {
      ROCPROFILER_REGISTER_ENABLED = "0";
      HSA_TOOLS_DISABLE_REGISTER = "1";
    };
    serviceConfig = {
      PrivateUsers = lib.mkForce false;
      ProtectKernelTunables = lib.mkForce false;
      ProtectProc = lib.mkForce "default";
      StateDirectoryMode = lib.mkForce "0770";
      SupplementaryGroups = [
        "render"
        "video"
      ];
      LimitMEMLOCK = "infinity";
      OOMScoreAdjust = 500;
    };
  };

  services.samba = {
    enable = true;
    openFirewall = true;
    nmbd.enable = false;
    winbindd.enable = false;
    settings = {
      global = {
        workgroup = "WORKGROUP";
        "server string" = "ai";
        security = "user";
        "map to guest" = "Bad User";
        "hosts allow" = "192.168. 127.0.0.1";
        "hosts deny" = "0.0.0.0/0";
        "server min protocol" = "SMB3";
        "load printers" = "no";
        printing = "bsd";
        "printcap name" = "/dev/null";
        "disable spoolss" = "yes";
      };
      "comfyui-models" = {
        path = "/var/lib/comfyui/models";
        browseable = "yes";
        "read only" = "no";
        "guest ok" = "yes";
        "force user" = "comfyui";
        "force group" = "comfyui";
        "create mask" = "0664";
        "directory mask" = "0775";
      };
      "comfyui-output" = {
        path = "/var/lib/comfyui/output";
        browseable = "yes";
        "read only" = "no";
        "guest ok" = "yes";
        "force user" = "comfyui";
        "force group" = "comfyui";
        "create mask" = "0664";
        "directory mask" = "0775";
      };
    };
  };
}
