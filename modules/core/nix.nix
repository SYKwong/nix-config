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
      warn-dirty = false;
    };
    optimise.automatic = true;
  };
}
