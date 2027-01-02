{
  outputs = inputs: import ./outputs.nix inputs;

  inputs = {
    # Core Package Repository
    nixpkgs.url = "nixpkgs/nixos-unstable";

    # System Infrastructure & Hardware Modules
    agenix = {
      url = "github:ryantm/agenix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    disko = {
      url = "github:nix-community/disko/latest";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    lanzaboote = {
      url = "github:nix-community/lanzaboote/v1.2.0";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nixos-hardware = {
      url = "github:NixOS/nixos-hardware/master";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    unifi-os-server = {
      url = "github:rcambrj/unifi-os-server";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Local AI Inference & Agent (without nixpkgs.follows so upstream patches & caches match)
    gufo.url = "github:gufo-org/gufo/v0.45.0";
    hermes-agent.url = "github:NousResearch/hermes-agent";

    # Desktop Environment & Theming
    hyprland-scroll-overview = {
      url = "github:yayuuu/hyprland-scroll-overview";
      flake = false;
    };

    stylix = {
      url = "github:nix-community/stylix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Applications & User Packages
    helium = {
      url = "github:cjavad/nixpille-helium";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    zen-browser = {
      url = "github:0xc000022070/zen-browser-flake";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Development & Repository Tooling
    nixvim = {
      url = "github:nix-community/nixvim";
    };

    treefmt-nix = {
      url = "github:numtide/treefmt-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # BEGIN_PRIVATE_WALLPAPERS
    wallpapers = {
      url = "git+ssh://git@gitlab.com/kylekwong/private-wallpaper.git";
      flake = false;
    };
    # END_PRIVATE_WALLPAPERS
  };
}
