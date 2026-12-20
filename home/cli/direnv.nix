{ config, ... }:

{
  programs.direnv = {
    enable = true;
    nix-direnv.enable = true;
    enableFishIntegration = true;
    config = {
      global.warn_timeout = "30s";
      whitelist.prefix = [
        "${config.home.homeDirectory}/Projects/3d"
        "${config.home.homeDirectory}/Projects/flake-templates"
        "${config.home.homeDirectory}/Projects/homelab-docs"
        "${config.home.homeDirectory}/Projects/homelab-stacks"
        "${config.home.homeDirectory}/Projects/nix-docs"
        "${config.home.homeDirectory}/Projects/playground"
      ];
    };
  };
}
