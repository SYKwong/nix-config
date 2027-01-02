{
  config,
  inputs,
  pkgs,
  username,
  ...
}:

let
  hermesServiceUser = "hermes-svc";
  hermesServiceGroup = "hermes-svc";
in
{
  imports = [
    inputs.hermes-agent.nixosModules.default
  ];

  custom.proxmoxVm.network = {
    address = "192.168.50.41/24";
    gateway = "192.168.50.1";
    dns = [
      "192.168.1.10"
      "192.168.1.11"
    ];
    domains = [ "home.arpa" ];
  };

  age.secrets.hermes-discord = {
    file = ../../../secrets/hermes-discord.age;
    owner = hermesServiceUser;
    group = hermesServiceGroup;
    mode = "0400";
  };

  users.users.${username}.extraGroups = [ hermesServiceGroup ];

  # Ensure agenix decrypts /run/agenix/hermes-discord before hermes-agent writes .env.
  system.activationScripts."hermes-agent-setup".deps = [ "agenix" ];

  services.hermes-agent = {
    enable = true;
    package = inputs.hermes-agent.packages.${pkgs.stdenv.hostPlatform.system}.messaging;
    user = hermesServiceUser;
    group = hermesServiceGroup;
    addToSystemPackages = true;

    environmentFiles = [
      config.age.secrets.hermes-discord.path
    ];

    hermesHomeFiles = {
      "SOUL.md" = ./SOUL.md;
    };

    extraPackages = with pkgs; [
      curl
      git
      jq
      ripgrep
    ];

    settings = {
      model = {
        default = "qwen4";
        provider = "custom";
        base_url = "http://ai.home.arpa:8080/v1";
        api_key = "local";
        context_length = 131072;
      };

      terminal = {
        backend = "local";
        timeout = 180;
      };

      memory = {
        memory_enabled = true;
        user_profile_enabled = true;
      };

      discord = {
        require_mention = false;
        auto_thread = true;
        free_response_auto_thread = false;
        reactions = true;
      };
    };
  };

  systemd.services.hermes-agent = {
    restartTriggers = [
      config.age.secrets.hermes-discord.file
      ./SOUL.md
    ];
  };
}
