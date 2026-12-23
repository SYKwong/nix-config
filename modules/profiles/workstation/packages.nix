{ pkgs, inputs, ... }:

{
  environment.systemPackages =
    (with pkgs; [
      brightnessctl
      fd
      ffmpeg
      glow
      jq
      just
      kitty
      libnotify
      luciole
      nodejs
      orca-slicer
      p7zip
      python3
      qimgv
      qmk
      qmk_hid
      ripgrep
      smartmontools
      wget
      wl-clipboard
      unrar

      kdePackages.ark
      kdePackages.dolphin
      kdePackages.ffmpegthumbs
      kdePackages.kio-extras
    ])
    ++ [
      inputs.agenix.packages.${pkgs.stdenv.hostPlatform.system}.default
    ];

  programs = {
    nano.enable = false;
    localsend.enable = true;
  };

  # Enabling upower for Noctalia battery monitoring
  services.upower.enable = true;
}
