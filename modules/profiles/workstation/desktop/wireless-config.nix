{ lib, ... }:

{
  custom.wireless = {
    wifi.enable = lib.mkDefault false;
    bluetooth.powerOnBoot = lib.mkDefault true;
  };
}
