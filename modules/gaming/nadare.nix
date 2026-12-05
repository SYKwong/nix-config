{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:

let
  src = inputs.nadare;
  pyproject = builtins.fromTOML (builtins.readFile "${src}/pyproject.toml");

  # Map PEP 503 normalized PyPI names that differ from nixpkgs python3Packages attribute names.
  pythonPackageAliases = { };

  isNonLinuxDependency =
    requirement:
    let
      markerParts = lib.splitString ";" requirement;
      marker = if builtins.length markerParts > 1 then builtins.elemAt markerParts 1 else "";
    in
    builtins.match ".*(sys_platform[[:space:]]*==[[:space:]]*['\"](win32|darwin)['\"]|os_name[[:space:]]*==[[:space:]]*['\"]nt['\"]).*" marker
    != null;

  extractPackageName =
    requirement:
    let
      trimmedRequirement = lib.strings.trim requirement;
      nameMatch = builtins.match "^([A-Za-z0-9._-]+).*" trimmedRequirement;
      rawPackageName =
        if nameMatch != null then
          builtins.head nameMatch
        else
          throw "nadare: unable to parse PEP 508 dependency '${requirement}' from pyproject.toml";
      normalizedName = lib.toLower (builtins.replaceStrings [ "_" "." ] [ "-" "-" ] rawPackageName);
    in
    pythonPackageAliases.${normalizedName} or normalizedName;

  resolvePythonDependencies =
    requirements:
    let
      linuxRequirements = builtins.filter (requirement: !isNonLinuxDependency requirement) requirements;
    in
    map (
      requirement:
      let
        packageAttribute = extractPackageName requirement;
      in
      pkgs.python3Packages.${packageAttribute}
        or (throw "nadare: Python dependency '${requirement}' (resolved as python3Packages.${packageAttribute}) is not in nixpkgs")
    ) linuxRequirements;

  baseDependencies = pyproject.project.dependencies or [ ];
  signinDependencies = pyproject.project.optional-dependencies.signin or [ ];
  buildSystemRequirements = pyproject.build-system.requires or [ "setuptools" ];

  primaryRuntimeTools = with pkgs; [
    umu-launcher
    bubblewrap
    _7zz
    xdelta
    vulkan-tools
  ];

  fallbackRuntimeTools = with pkgs; [
    util-linux
    xdg-utils
  ];

  defaultGuiEntrypoint = lib.concatStringsSep "\n" [
    "    if argv is None:"
    "        import sys"
    "        cli_args = sys.argv[1:]"
    "        if not cli_args:"
    "            return run_cli([\"gui\"])"
    "        if cli_args == [\"--cli\"]:"
    "            return run_cli([])"
    "    return run_cli(argv)"
  ];

  nadarePackage = pkgs.python3Packages.buildPythonApplication {
    pname = "nadare";
    version = "${pyproject.project.version}+${src.shortRev or "dirty"}";
    pyproject = true;

    inherit src;

    postPatch = ''
      substituteInPlace src/nadare/core/graphics.py \
        --replace-fail \
          'return shutil.which("vulkaninfo", path=_VULKANINFO_PATH)' \
          'return shutil.which("vulkaninfo") or shutil.which("vulkaninfo", path=_VULKANINFO_PATH)' \
        --replace-fail \
          '"/usr/share/vulkan/icd.d",' \
          '"/run/opengl-driver/share/vulkan/icd.d", "/usr/share/vulkan/icd.d",'

      substituteInPlace src/nadare/core/gamesandbox.py src/nadare/core/userns.py \
        --replace-fail '"/bin/true"' '"${pkgs.coreutils}/bin/true"'

      substituteInPlace src/nadare/__main__.py \
        --replace-fail '    return run_cli(argv)' ${lib.escapeShellArg defaultGuiEntrypoint}
    '';

    build-system = resolvePythonDependencies buildSystemRequirements;

    nativeBuildInputs = [
      pkgs.qt6.wrapQtAppsHook
    ];

    buildInputs = with pkgs.qt6; [
      qtbase
      qtwayland
      qtwebengine
    ];

    dependencies = resolvePythonDependencies (baseDependencies ++ signinDependencies);

    dontWrapQtApps = true;

    postInstall = ''
      install -Dm644 packaging/nadare.desktop "$out/share/applications/nadare.desktop"
      install -Dm644 packaging/nadare.svg "$out/share/icons/hicolor/scalable/apps/nadare.svg"
      if [ -f packaging/flatpak/io.github.frostlinuxdev.Nadare.metainfo.xml ]; then
        install -Dm644 packaging/flatpak/io.github.frostlinuxdev.Nadare.metainfo.xml \
          "$out/share/metainfo/io.github.frostlinuxdev.Nadare.metainfo.xml"
      fi
    '';

    preFixup = ''
      makeWrapperArgs+=(
        "''${qtWrapperArgs[@]}"
        --set-default QT_QPA_PLATFORM xcb
        --set QTWEBENGINE_RESOURCES_PATH "${pkgs.qt6.qtwebengine}/resources"
        --prefix LD_LIBRARY_PATH : "${lib.makeLibraryPath [ pkgs.vulkan-loader ]}"
        --prefix PATH : "${lib.makeBinPath primaryRuntimeTools}"
        --suffix PATH : "${lib.makeBinPath fallbackRuntimeTools}"
      )
    '';

    doCheck = false;
    pythonImportsCheck = [
      "nadare"
      "nadare.__main__"
    ];

    meta = {
      homepage = "https://github.com/frostlinuxdev/nadare";
      description = "Open-source Linux launcher for anime games using Wine and Proton";
      license = lib.licenses.gpl3Only;
      mainProgram = "nadare";
      platforms = lib.platforms.linux;
    };
  };
in
{
  config = lib.mkIf config.custom.gaming.enable {
    environment.systemPackages = [ nadarePackage ];
  };
}
