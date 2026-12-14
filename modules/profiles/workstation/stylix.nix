{ lib, pkgs, ... }:

let
  cursorThemeName = "Isekaijoucho";

  cursorAliases = {
    pointer = [
      "pointing_hand"
      "9d800788f1b08800ae810202380a0822"
      "e29285e634086352946a0e7090d73106"
    ];
    ew-resize = [
      "e-resize"
      "w-resize"
      "col-resize"
      "size_hor"
      "left_side"
      "right_side"
      "028006030e0e7ebffc7f7070c0600140"
    ];
    ns-resize = [
      "n-resize"
      "s-resize"
      "row-resize"
      "size_ver"
      "top_side"
      "bottom_side"
      "00008160000006810000408080010102"
    ];
    nwse-resize = [
      "nw-resize"
      "se-resize"
      "top_left_corner"
      "bottom_right_corner"
      "c7088f0f3e6c8088236ef8e1e3e70000"
    ];
    nesw-resize = [
      "ne-resize"
      "sw-resize"
      "top_right_corner"
      "bottom_left_corner"
      "fcf1c3c7cd4491d801f1e1c78f100000"
    ];
    move = [
      "size_all"
      "4498f0e0c1937ffe01fd06f973665830"
    ];
    not-allowed = [
      "no-drop"
      "circle"
      "03b6e0fcb3499374a867c041f52298f0"
    ];
    left_ptr_watch = [
      "08e8e1c95fe2fc01f976f1e063a24ccd"
      "3ecb610c1bf2410f44200f48c40d3599"
    ];
    help = [
      "d9ce0ab605698f320427677b458ad60b"
    ];
  };

  linkAliasCommands = lib.concatStringsSep "\n" (
    lib.mapAttrsToList (
      target: aliases:
      lib.concatMapStringsSep "\n" (alias: ''ln -snf "${target}" "$cursorsDir/${alias}"'') aliases
    ) cursorAliases
  );

  isekaijouchoCursor = pkgs.runCommand "isekaijoucho-cursor" { } ''
    themeDir="$out/share/icons/${cursorThemeName}"
    cursorsDir="$themeDir/cursors"
    mkdir -p "$themeDir"
    cp -r --no-dereference ${../../../cursors/isekaijoucho}/. "$themeDir/"
    chmod u+w "$themeDir" "$cursorsDir"
    ${linkAliasCommands}
    for entry in "$cursorsDir"/*; do
      if [ ! -f "$entry" ]; then
        echo "Broken cursor symlink or missing file: $entry" >&2
        exit 1
      fi
    done
  '';
in
{
  stylix = {
    enable = true;
    autoEnable = false;
    base16Scheme = "${pkgs.base16-schemes}/share/themes/catppuccin-mocha.yaml";
    polarity = "dark";

    cursor = {
      package = isekaijouchoCursor;
      name = cursorThemeName;
      size = 48;
    };

    fonts = {
      monospace = {
        package = pkgs.nerd-fonts.jetbrains-mono;
        name = "JetBrainsMono Nerd Font";
      };
      sansSerif = {
        package = pkgs.montserrat;
        name = "Montserrat";
      };
      serif = {
        package = pkgs.montserrat;
        name = "Montserrat";
      };
      sizes = {
        applications = 12;
        terminal = 15;
        desktop = 11;
        popups = 12;
      };
    };

    icons = {
      enable = true;
      dark = "Adwaita";
    };

    targets = {
      chromium.enable = true;
      console.enable = true;
      font-packages.enable = true;
      fontconfig.enable = true;
      gtk.enable = true;
      plymouth.enable = true;
      qt.enable = true;
    };
  };

  environment.systemPackages = [
    pkgs.adwaita-icon-theme
  ];
}
