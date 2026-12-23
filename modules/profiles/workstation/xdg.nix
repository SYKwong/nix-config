{ pkgs, ... }:
{
  xdg = {
    terminal-exec = {
      enable = true;
      settings.default = [ "kitty.desktop" ];
    };
    mime = {
      enable = true;
      defaultApplications = {
        "inode/directory" = "dev.noctalia.luciole.desktop";
        "text/*" = "nvim.desktop";
        "image/*" = "qimgv.desktop";
        "video/*" = "mpv.desktop";
        "application/zip" = "org.kde.ark.desktop";
        "application/x-7z-compressed" = "org.kde.ark.desktop";
        "application/x-rar" = "org.kde.ark.desktop";
        "model/stl" = "com.orcaslicer.OrcaSlicer.desktop";
        "model/3mf" = "com.orcaslicer.OrcaSlicer.desktop";
        "application/vnd.ms-3mfdocument" = "com.orcaslicer.OrcaSlicer.desktop";
        "model/step" = "com.orcaslicer.OrcaSlicer.desktop";
        "model/obj" = "com.orcaslicer.OrcaSlicer.desktop";
        "application/prs.wavefront-obj" = "com.orcaslicer.OrcaSlicer.desktop";
        "application/x-amf" = "com.orcaslicer.OrcaSlicer.desktop";
        "x-scheme-handler/orcaslicer" = "com.orcaslicer.OrcaSlicer.desktop";
      };
    };
    portal = {
      enable = true;
      extraPortals = [ pkgs.luciole ];
      config.hyprland = {
        default = [
          "hyprland"
          "gtk"
        ];
        "org.freedesktop.impl.portal.FileChooser" = [
          "luciole"
          "gtk"
        ];
        "org.freedesktop.impl.portal.Secret" = [ "gnome-keyring" ];
      };
    };
  };

  services.gvfs.enable = true;

  environment.etc."xdg/kdeglobals".text = ''
    [General]
    TerminalApplication=kitty
    TerminalService=kitty.desktop
  '';
}
