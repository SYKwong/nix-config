{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.custom.gaming;
in
{
  imports = [
    ./nadare.nix
    ./steam.nix
  ];

  options.custom.gaming = {
    enable =
      lib.mkEnableOption "gaming stack (32-bit graphics, ntsync, Steam, Nadare, Gamescope, GameMode, ProtonUp-Qt, controller udev rules)"
      // {
        default = true;
      };
  };

  config = lib.mkIf cfg.enable {
    boot.kernelModules = [ "ntsync" ];

    hardware.graphics.enable32Bit = lib.mkDefault true;

    programs = {
      gamescope = {
        enable = true;
        enableWsi = true;
      };

      gamemode = {
        enable = true;
      };
    };

    environment.systemPackages = [ pkgs.protonup-qt ];

    services.udev.packages = [ pkgs.game-devices-udev-rules ];
  };
}
