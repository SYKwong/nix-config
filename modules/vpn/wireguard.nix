{
  config,
  lib,
  ...
}:

let
  cfg = config.custom.vpn.wireguard;
in
{
  options.custom.vpn.wireguard = {
    enable = lib.mkEnableOption "home WireGuard VPN";
    configFile = lib.mkOption {
      type = lib.types.str;
      description = "Path to the wg-quick configuration file (e.g. an agenix secret path).";
    };
  };

  config = lib.mkIf cfg.enable {
    networking.wg-quick.interfaces.wg-home = {
      autostart = false;
      inherit (cfg) configFile;
    };
  };
}
