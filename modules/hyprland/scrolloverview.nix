{
  lib,
  hyprlandPlugins,
  src,
}:

hyprlandPlugins.mkHyprlandPlugin {
  pluginName = "scrolloverview";
  version = src.shortRev or "dirty";

  inherit src;

  dontUseCmakeConfigure = true;
  dontUseMesonConfigure = true;

  # Match the exact hook installer body so unrelated upstream updates keep the workaround,
  # while any upstream change to initDecorationRenderer() fails the build and prompts cleanup.
  # Disables PR #93's global renderRect/renderTexture/scissor hooks that SIGSEGV on Hyprland v0.57.2.
  postPatch =
    let
      brokenInitDecorationRenderer = lib.removeSuffix "\n" ''
        void initDecorationRenderer() {
            const auto install = [](CFunctionHook*& hook, const char* name, const char* signature, void* replacement) {
                hook = HyprlandAPI::createFunctionHook(SCROLLOVERVIEW_HANDLE, findFnOrThrow(name, {signature}), replacement);
                if (!hook || !hook->hook())
                    throw std::runtime_error(std::string{"[scrolloverview] Failed enabling decoration hook: "} + name);
            };
            install(rectHook, "renderRect", "Render::GL::CHyprOpenGLImpl::renderRect(", reinterpret_cast<void*>(renderDecorationRect));
            install(textureHook, "renderTexture", "Render::GL::CHyprOpenGLImpl::renderTexture(", reinterpret_cast<void*>(renderDecorationTexture));
            install(scissorHook, "scissor", "Render::GL::CHyprOpenGLImpl::scissor(Render::CRenderContext&, Hyprutils::Math::CBox const&, bool)",
                    reinterpret_cast<void*>(scissorDecoration));
        }
      '';
    in
    ''
      substituteInPlace Window.cpp \
        --replace-fail ${lib.escapeShellArg brokenInitDecorationRenderer} 'void initDecorationRenderer() {}'
    '';

  installPhase = ''
    runHook preInstall

    mkdir -p $out/lib
    mv scrolloverview.so $out/lib/libscrolloverview.so

    runHook postInstall
  '';

  meta = {
    homepage = "https://github.com/yayuuu/hyprland-scroll-overview";
    description = "Niri-style scroll overview plugin for Hyprland";
    license = lib.licenses.gpl3Only;
    platforms = lib.platforms.linux;
  };
}
