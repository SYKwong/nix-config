{
  xdg.desktopEntries = {
    Line = {
      name = "Line";
      exec = "helium --app=\"chrome-extension://ophjlpahpchlmihnnnihgmmeilfjmjjc/index.html#/\"";
      icon = ../../icons/Line.png;
      terminal = false;
    };

    # Force XWayland: nordvpn-gui is a Flutter app that ignores GTK_CSD=0 under Wayland,
    # rendering an unconfigurable in-app custom titlebar that conflicts with tiling/compositor rules.
    nordvpn-gui = {
      name = "NordVPN GUI";
      genericName = "VPN Client";
      comment = "NordVPN's GUI to manage vpn connection, settings, etc.";
      icon = "nordvpn";
      exec = "env GDK_BACKEND=x11 nordvpn-gui";
      categories = [ "Network" ];
    };

    # Upstream uses %U, which passes raw file:// URIs from Kitty/eza hyperlinks and file managers;
    # orca-slicer does not strip file:// URIs and fails with "does not contain any geometry data".
    "com.orcaslicer.OrcaSlicer" = {
      name = "OrcaSlicer";
      genericName = "3D Printing Software";
      icon = "OrcaSlicer";
      exec = "orca-slicer %F";
      terminal = false;
      categories = [
        "Graphics"
        "3DGraphics"
        "Engineering"
      ];
      mimeType = [
        "model/stl"
        "model/3mf"
        "application/vnd.ms-3mfdocument"
        "application/prs.wavefront-obj"
        "model/obj"
        "application/x-amf"
        "x-scheme-handler/orcaslicer"
        "model/step"
      ];
      settings = {
        StartupNotify = "false";
        StartupWMClass = "orca-slicer";
      };
    };
  };
}
