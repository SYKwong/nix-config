inputs:

let
  inherit (inputs) nixpkgs;

  hosts = {
    framework16 = {
      role = "workstation";
      username = "fw16-kyle";

      extraModules = [
        inputs.nixos-hardware.nixosModules.framework-16-7040-amd
        inputs.lanzaboote.nixosModules.lanzaboote

        ./modules/hardware/framework.nix
        ./modules/profiles/workstation/laptop
        ./modules/lanzaboote
      ];
    };

    mini-pc-k8 = {
      role = "workstation";
      username = "k8-kyle";

      extraModules = [
        inputs.nixos-hardware.nixosModules.common-cpu-amd
        inputs.nixos-hardware.nixosModules.common-cpu-amd-pstate
        inputs.nixos-hardware.nixosModules.common-gpu-amd
        inputs.nixos-hardware.nixosModules.common-pc-ssd

        ./modules/profiles/workstation/desktop
        ./modules/power-management/ppd.nix
      ];
    };

    ai = {
      role = "server";
      profile = "proxmox-lxc";
      username = "ai";
      domain = "home.arpa";
      extraModules = [ ];
    };

    hermes = {
      role = "server";
      username = "hermes";
      domain = "home.arpa";
      extraModules = [ ];
    };

    "ha-apps-1" = {
      role = "server";
      username = "ha-apps-1";
      domain = "home.arpa";
      module = ./hosts/server/ha-apps/ha-apps-1.nix;
      extraModules = [ ];
    };

    "ha-apps-2" = {
      role = "server";
      username = "ha-apps-2";
      domain = "home.arpa";
      module = ./hosts/server/ha-apps/ha-apps-2.nix;
      extraModules = [ ];
    };

    dns-1 = {
      role = "server";
      profile = "proxmox-lxc";
      username = "dns-1";
      domain = "home.arpa";
      module = ./hosts/server/dns/dns-1.nix;
      extraModules = [ ];
    };

    dns-2 = {
      role = "server";
      profile = "proxmox-lxc";
      username = "dns-2";
      domain = "home.arpa";
      module = ./hosts/server/dns/dns-2.nix;
      extraModules = [ ];
    };

    "proxy-1" = {
      role = "server";
      username = "proxy-1";
      domain = "home.arpa";
      module = ./hosts/server/proxy/proxy-1.nix;
      extraModules = [ ];
    };

    "proxy-2" = {
      role = "server";
      username = "proxy-2";
      domain = "home.arpa";
      module = ./hosts/server/proxy/proxy-2.nix;
      extraModules = [ ];
    };

    runner = {
      role = "server";
      username = "runner";
      domain = "home.arpa";
      extraModules = [ ];
    };

    "ssh-jump-1" = {
      role = "server";
      username = "ssh-jump";
      domain = "home.arpa";
      module = ./hosts/server/ssh-jump/ssh-jump-1.nix;
      extraModules = [ ];
    };

    "ssh-jump-2" = {
      role = "server";
      username = "ssh-jump";
      domain = "home.arpa";
      module = ./hosts/server/ssh-jump/ssh-jump-2.nix;
      extraModules = [ ];
    };

    unifi = {
      role = "server";
      username = "unifi";
      domain = "home.arpa";
      extraModules = [ ];
    };
  };

  coreModules = [
    inputs.disko.nixosModules.disko
    inputs.agenix.nixosModules.default
    ./modules/core
    ./overlays
  ];

  workstationModules = [
    inputs.home-manager.nixosModules.home-manager
    inputs.stylix.nixosModules.stylix

    ./modules/profiles/workstation
    ./modules/gaming
    ./modules/home-manager
    ./modules/hyprland
    ./modules/input-method
    ./modules/secrets
    ./modules/shell-scripts
    ./modules/sunshine
    ./modules/systemd-services
    ./modules/vpn
    ./modules/wireless
  ];

  serverProfileModules = {
    proxmox-vm = [ ./modules/profiles/proxmox-vm ];
    proxmox-lxc = [ ./modules/profiles/proxmox-lxc ];
  };

  roleModules = {
    workstation = workstationModules;
  };

in
{
  # Expose hosts for Bash
  lib.hostInfo = hosts;

  formatter.x86_64-linux =
    (inputs.treefmt-nix.lib.evalModule nixpkgs.legacyPackages.x86_64-linux ./treefmt)
    .config.build.wrapper;

  checks.x86_64-linux =
    let
      pkgs = nixpkgs.legacyPackages.x86_64-linux;
      shellScripts =
        (import ./modules/shell-scripts {
          inherit pkgs hosts;
          hostname = "ci";
          username = "ci";
        }).environment.systemPackages;
      cdDeployServers = import ./hosts/server/runner/cd-deploy-servers.nix {
        inherit pkgs;
        hostname = "runner";
      };
    in
    {
      shell-scripts = pkgs.linkFarm "shell-scripts-check" (
        map (drv: {
          inherit (drv) name;
          path = drv;
        }) (shellScripts ++ [ cdDeployServers ])
      );
    };

  inherit (import ./hosts/installer/outputs.nix { inherit nixpkgs; }) packages apps;

  nixosConfigurations =
    (nixpkgs.lib.mapAttrs (
      name: info:
      let
        role = info.role or "workstation";
        profileModules =
          if role == "server" then
            serverProfileModules.${info.profile or "proxmox-vm"}
          else
            roleModules.${role};
      in
      nixpkgs.lib.nixosSystem {
        specialArgs = {
          inherit inputs;
          inherit hosts;
          inherit (info) username;
          hostname = name;
        };

        modules =
          coreModules
          ++ profileModules
          ++ [
            (info.module or ./hosts/${role}/${name})
          ]
          ++ (info.extraModules or [ ]);
      }
    ) hosts)
    // {
      installer = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        specialArgs = {
          inherit inputs;
          hostname = "installer";
        };
        modules = [
          inputs.disko.nixosModules.disko
          ./hosts/installer
        ];
      };
    };
}
