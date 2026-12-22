{
  config,
  lib,
  ...
}:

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

  # direnv >= 2.38.1 mutates $fish_complete_path on XDG_DATA_DIRS changes,
  # triggering Fish's complete_invalidate_path and breaking already-autoloaded
  # completions when entering/exiting nix-direnv devShells.
  programs.fish.interactiveShellInit = lib.mkOrder 2000 ''
    function __direnv_update_fish_complete_path
    end
  '';
}
