let
  keys = import ./keys.nix;
  agenixKeys = keys.agenix or { };
  allKeys =
    (builtins.attrValues (agenixKeys.users or { }))
    ++ (builtins.attrValues (agenixKeys.systems or { }));
in
{
  "smb-credentials.age".publicKeys = allKeys;
  "wireguard-fw16.age".publicKeys = allKeys;
  "ssh-jump-fw16.age".publicKeys = allKeys;
  "atuin-credentials.age".publicKeys = allKeys;
}
