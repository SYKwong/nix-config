{ config, ... }:

{
  custom.vpn.wireguard = {
    enable = true;
    configFile = config.age.secrets.wireguard-fw16.path;
  };

  age.secrets.wireguard-fw16.file = ../../secrets/wireguard-fw16.age;
}
