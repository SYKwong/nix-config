{
  documentation.nixos.enable = false;
  nixpkgs.config.allowUnfree = true;
  system.stateVersion = "26.05";
  time.timeZone = "America/Los_Angeles";

  nix = {
    settings = {
      experimental-features = [
        "nix-command"
        "flakes"
      ];
      extra-substituters = [ "https://gufo.cachix.org" ];
      extra-trusted-public-keys = [
        "gufo.cachix.org-1:rfZe3n4lHINgyoACKzs5EthIZmBNvEyCCtufUpth0PE="
      ];
      warn-dirty = false;
    };
    optimise.automatic = true;
  };
}
