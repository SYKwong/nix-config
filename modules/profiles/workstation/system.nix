{
  config,
  lib,
  username,
  ...
}:

{
  nix.settings = lib.mkIf (config.age.secrets ? attic-netrc) {
    extra-substituters = [ "https://cache.kyle-kwong.com/homelab" ];
    extra-trusted-public-keys = [ "homelab:DnN3wAKH4LlOQ4cfKvfDAKh7NdzGEJFxrOf5TbuaBXA=" ];
    netrc-file = config.age.secrets.attic-netrc.path;
    connect-timeout = 5;
    fallback = true;
  };

  programs = {
    nh = {
      enable = true;
      clean = {
        enable = true;
        extraArgs = "--keep-since 4d --keep 3";
      };
      flake = "/home/${username}/nix-config";
    };

    # Needed for the rebuild script as it uses the root user
    git = {
      enable = true;
      config.safe.directory = [
        "/home/${username}/nix-config"
      ];
    };
  };
}
