{
  inputs,
  lib,
  pkgs,
  ...
}:

let
  upstreamUnifiPkg =
    inputs.unifi-os-server.packages.${pkgs.stdenv.hostPlatform.system}.unifi-os-server;
  patchedUnifiVersion = "6.0.27";
in
{
  imports = [
    inputs.unifi-os-server.nixosModules.unifi-os-server
  ];

  assertions = [
    {
      assertion = lib.versionOlder upstreamUnifiPkg.version patchedUnifiVersion;
      message = "Upstream unifi-os-server is now ${upstreamUnifiPkg.version} (>= ${patchedUnifiVersion}); remove the temporary CVE-2026-162357 override in hosts/server/unifi/default.nix.";
    }
  ];

  custom.proxmoxVm.network = {
    address = "192.168.1.2/24";
    gateway = "192.168.1.1";
    dns = [
      "192.168.1.10"
      "192.168.1.11"
    ];
    domains = [ "home.arpa" ];
  };

  virtualisation = {
    podman = {
      enable = true;
      defaultNetwork.settings.dns_enabled = true;
      autoPrune = {
        enable = true;
        dates = "weekly";
      };
    };
    oci-containers.backend = "podman";
  };

  networking.firewall.interfaces."podman+" = {
    allowedUDPPorts = [ 53 ];
    allowedTCPPorts = [ 53 ];
  };

  services.unifi-os-server = {
    enable = true;
    # Temporary override for CVE-2026-162355..162364 until rcambrj/unifi-os-server#14 merges.
    package = upstreamUnifiPkg.overrideAttrs (old: {
      version = patchedUnifiVersion;
      src = pkgs.fetchurl {
        url = "https://fw-download.ubnt.com/data/unifi-os-server/dfa9-linux-x64-6.0.27-e48ba1cc-6d25-52a0-a95b-bc97d6e517cf.27-x64";
        sha256 = "sha256-iYOPyMhERp1TZBLnqFf+srPnMFe8UCgBEzHxYTWrzho=";
      };
      passthru = (old.passthru or { }) // {
        imageTag = "uosserver:9aafbc2b0962";
      };
    });
    uosSystemIP = "192.168.1.2";
    openFirewallUiPort = true;
    openFirewallServicePorts = true;
  };
}
