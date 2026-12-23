{
  config,
  lib,
  pkgs,
  ...
}:

let
  supportedCatppuccinFlavors = [
    "catppuccin-latte"
    "catppuccin-frappe"
    "catppuccin-macchiato"
    "catppuccin-mocha"
  ];
  stylixSchemeSlug =
    if config.stylix.enable or false then
      lib.attrByPath [ "lib" "stylix" "colors" "slug" ] "" config
    else
      "";
  isCatppuccinStylix = builtins.elem stylixSchemeSlug supportedCatppuccinFlavors;
in
{
  i18n.inputMethod = {
    enable = true;
    type = "fcitx5";

    fcitx5 = {
      waylandFrontend = true;
      ignoreUserConfig = true; # Required for using the following settings
      addons =
        (with pkgs; [
          fcitx5-mozc-ut
          kdePackages.fcitx5-chinese-addons
          fcitx5-table-extra
        ])
        ++ lib.optionals isCatppuccinStylix [
          (pkgs.catppuccin-fcitx5.override { withRoundedCorners = true; })
        ];

      settings = {
        inputMethod = {
          "Groups/0" = {
            Name = "Default";
            "Default Layout" = "us";
            DefaultIM = "keyboard-us";
          };
          "Groups/0/Items/0".Name = "keyboard-us";
          "Groups/0/Items/1".Name = "quick-classic";
          "Groups/0/Items/2".Name = "mozc";
        };

        globalOptions = {
          "Hotkey/TriggerKeys" = {
            "0" = "Alt+Shift+Shift_L";
          };
          "Behavior" = {
            "ShareInputState" = "All";
            "ShowInputMethodInformation" = "False";
          };
        };

        addons = {
          classicui.globalSection = {
            Theme = if isCatppuccinStylix then "${stylixSchemeSlug}-mauve" else "default-dark";
            "Vertical Candidate List" = "True";
            Font = "Sans 15";
            MenuFont = "Sans 15";
            TrayFont = "Sans Bold 15";
            PreferTextIcon = "True";
          };

          punctuation.globalSection = {
            Enabled = "False";
          };

          quickphrase.globalSection = {
            TriggerKey = "";
          };
        };
      };
    };
  };
}
