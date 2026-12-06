{
  config,
  lib,
  ...
}:

let
  cfg = config.custom.wireless.wifi;
in
{
  config = lib.mkMerge [
    (lib.mkIf cfg.enable {
      networking = {
        wireless.iwd.enable = true;
        networkmanager.wifi = {
          backend = "iwd";
          powersave = true;
        };
      };
    })

    (lib.mkIf (!cfg.enable) {
      hardware.wirelessRegulatoryDatabase = lib.mkForce false;

      networking = {
        # Override NetworkManager's default wpa_supplicant enablement when Wi-Fi is disabled
        wireless = {
          enable = lib.mkForce false;
          iwd.enable = lib.mkForce false;
        };
        networkmanager.unmanaged = [ "type:wifi" ];
      };
    })
  ];
}
