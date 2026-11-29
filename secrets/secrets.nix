let
  keys = import ./keys.nix;
  allKeys = (builtins.attrValues keys.users) ++ (builtins.attrValues keys.systems);
in
{
  "smb-credentials.age".publicKeys = allKeys;
  "wireguard-fw16.age".publicKeys = allKeys;
  "atuin-credentials.age".publicKeys = allKeys;
}
