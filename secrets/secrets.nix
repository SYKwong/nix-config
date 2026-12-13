let
  keys = import ./keys.nix;
  agenixKeys = keys.agenix or { };
  allKeys =
    (builtins.attrValues (agenixKeys.users or { }))
    ++ (builtins.attrValues (agenixKeys.systems or { }));
in
{
  "wireguard-fw16.age".publicKeys = allKeys;
  "ssh-jump-fw16.age".publicKeys = allKeys;
  "atuin-credentials.age".publicKeys = allKeys;
}
