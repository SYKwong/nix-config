let
  keys = import ./keys.nix;
  agenixKeys = keys.agenix or { };
  userKeys = builtins.attrValues (agenixKeys.users or { });
  allKeys = userKeys ++ (builtins.attrValues (agenixKeys.systems or { }));
  appsServerKeys =
    userKeys
    ++
      builtins.concatMap
        (name: if (agenixKeys.servers or { }) ? ${name} then [ agenixKeys.servers.${name} ] else [ ])
        [
          "ha-apps-1"
          "ha-apps-2"
        ];
  proxyServerKeys =
    userKeys
    ++
      builtins.concatMap
        (name: if (agenixKeys.servers or { }) ? ${name} then [ agenixKeys.servers.${name} ] else [ ])
        [
          "proxy-1"
          "proxy-2"
        ];
  runnerServerKeys =
    userKeys ++ (if (agenixKeys.servers or { }) ? runner then [ agenixKeys.servers.runner ] else [ ]);
  hermesServerKeys =
    userKeys ++ (if (agenixKeys.servers or { }) ? hermes then [ agenixKeys.servers.hermes ] else [ ]);
  sshJumpServerKeys =
    userKeys
    ++
      builtins.concatMap
        (name: if (agenixKeys.servers or { }) ? ${name} then [ agenixKeys.servers.${name} ] else [ ])
        [
          "ssh-jump-1"
          "ssh-jump-2"
        ];
in
{
  "wireguard-fw16.age".publicKeys = allKeys;
  "ssh-jump-fw16.age".publicKeys = allKeys;
  "atuin-credentials.age".publicKeys = allKeys;
  "attic-netrc.age".publicKeys = allKeys;
  "attic-push-token.age".publicKeys = allKeys;
  "apps-glance.age".publicKeys = appsServerKeys;
  "apps-glance-services.age".publicKeys = appsServerKeys;
  "proxy-cloudflare.age".publicKeys = proxyServerKeys;
  "runner-gitlab.age".publicKeys = runnerServerKeys;
  "runner-gitlab-nix.age".publicKeys = runnerServerKeys;
  "runner-wallpaper-key.age".publicKeys = runnerServerKeys;
  "runner-attic-token.age".publicKeys = runnerServerKeys;
  "runner-deploy-key.age".publicKeys = runnerServerKeys;
  "ssh-jump-host-key.age".publicKeys = sshJumpServerKeys;
  "hermes-discord.age".publicKeys = hermesServerKeys;
}
