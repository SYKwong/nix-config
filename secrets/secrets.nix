let
  keys = import ./keys.nix;
  agenixKeys = keys.agenix or { };
  userKeys = builtins.attrValues (agenixKeys.users or { });
  allKeys = userKeys ++ (builtins.attrValues (agenixKeys.systems or { }));
  appsServerKeys =
    userKeys ++ (if (agenixKeys.servers or { }) ? apps then [ agenixKeys.servers.apps ] else [ ]);
  proxyServerKeys =
    userKeys ++ (if (agenixKeys.servers or { }) ? proxy then [ agenixKeys.servers.proxy ] else [ ]);
  runnerServerKeys =
    userKeys ++ (if (agenixKeys.servers or { }) ? runner then [ agenixKeys.servers.runner ] else [ ]);
in
{
  "wireguard-fw16.age".publicKeys = allKeys;
  "ssh-jump-fw16.age".publicKeys = allKeys;
  "atuin-credentials.age".publicKeys = allKeys;
  "attic-netrc.age".publicKeys = allKeys;
  "apps-glance.age".publicKeys = appsServerKeys;
  "apps-glance-services.age".publicKeys = appsServerKeys;
  "proxy-cloudflare.age".publicKeys = proxyServerKeys;
  "runner-gitlab.age".publicKeys = runnerServerKeys;
  "runner-gitlab-nix.age".publicKeys = runnerServerKeys;
  "runner-wallpaper-key.age".publicKeys = runnerServerKeys;
  "runner-attic-token.age".publicKeys = runnerServerKeys;
  "runner-deploy-key.age".publicKeys = runnerServerKeys;
}
