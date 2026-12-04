{ inputs, ... }:

{
  imports = [
    inputs.zen-browser.homeModules.beta
  ];

  stylix.targets.zen-browser = {
    enable = true;
    profileNames = [ "default" ];
  };

  programs.zen-browser = {
    enable = true;
    setAsDefaultBrowser = true;

    policies =
      let
        mkExtensionSettings = builtins.mapAttrs (
          _: pluginId: {
            install_url = "https://addons.mozilla.org/firefox/downloads/latest/${pluginId}/latest.xpi";
            installation_mode = "force_installed";
          }
        );
      in
      {
        AutofillAddressEnabled = true;
        AutofillCreditCardEnabled = false;
        DisableAppUpdate = true;
        DisableFeedbackCommands = true;
        DisableFirefoxStudies = true;
        DisablePocket = true;
        DisableTelemetry = true;
        DontCheckDefaultBrowser = true;
        NoDefaultBookmarks = true;
        OfferToSaveLogins = true;
        EnableTrackingProtection = {
          Value = true;
          Locked = true;
          Cryptomining = true;
          Fingerprinting = true;
        };

        ExtensionSettings = mkExtensionSettings {
          "uBlock0@raymondhill.net" = "ublock-origin";
          "{762f9885-5a13-4abd-9c77-433dcd38b8fd}" = "return-youtube-dislikes";
          "sponsorBlocker@ajay.app" = "sponsorblock";
          "enhancerforyoutube@maximerf.addons.mozilla.org" = "enhancer-for-youtube";
          "{58204f8b-01c2-4bbc-98f8-9a90458fd9ef}" = "blocktube";
        };
      };

    profiles.default = {
      settings = {
        "zen.tabs.show-newtab-vertical" = false;
        "zen.tabs.vertical.right-side" = true;
        "zen.theme.hide-unified-extensions-button" = true;
        "zen.urlbar.behavior" = "float";
        "zen.urlbar.suggestions.quick-actions" = false;
        "zen.view.compact.enable-at-startup" = true;
        "zen.welcome-screen.seen" = true;
        "zen.workspaces.continue-where-left-off" = true;
        "zen.workspaces.show-workspace-indicator" = false;

        # Zen Mod Preferences
        "mod.ivaon.urlbar.hide_results" = "0";
        "mod.superpins.essentials.grid-count" = "1";
        "mod.superpins.pins.grid-count" = "1";
        "theme.nosidebarscrollbar.before125b" = false;
        "uc.essentials.gap" = "";
        "uc.essentials.transition-speed" = "100ms";
        "uc.essentials.width" = "Thin";
        "uc.pins.bg" = false;
        "uc.pins.essentials-layout" = false;
        "uc.pins.legacy-layout" = false;
        "uc.pins.transition-speed" = "100ms";

        "toolkit.legacyUserProfileCustomizations.stylesheets" = true;

        "browser.startup.homepage" = "https://home.kyle-kwong.com";
        "browser.translations.enable" = false;
        "browser.translations.neverTranslateLanguages" = "zh-Hant";
        "browser.urlbar.addons.featureGate" = false;
        "browser.urlbar.autoFill" = true;
        "browser.urlbar.quicksuggest.enabled" = false;
        "browser.urlbar.suggest.addons" = false;
        "browser.urlbar.suggest.bookmark" = false;
        "browser.urlbar.suggest.history" = true;
        "browser.urlbar.suggest.openpage" = false;
        "browser.urlbar.suggest.quickactions" = false;
        "browser.urlbar.suggest.remotetab" = false;
        "browser.urlbar.suggest.topsites" = false;
        "browser.uiCustomization.state" = builtins.toJSON {
          placements = {
            "widget-overflow-fixed-list" = [ ];
            "unified-extensions-area" = [
              "sponsorblocker_ajay_app-browser-action"
              "ublock0_raymondhill_net-browser-action"
              "_762f9885-5a13-4abd-9c77-433dcd38b8fd_-browser-action" # Return YouTube Dislike
              "enhancerforyoutube_maximerf_addons_mozilla_org-browser-action"
              "_58204f8b-01c2-4bbc-98f8-9a90458fd9ef_-browser-action" # BlockTube
            ];
            "nav-bar" = [
              "urlbar-container"
              "unified-extensions-button"
            ];
            "TabsToolbar" = [
              "tabbrowser-tabs"
              "ai-window-toggle"
              "smartwindow-group-tabs-button"
            ];
            "zen-sidebar-foot-buttons" = [
              "zen-toggle-compact-mode"
              "logins-button"
              "preferences-button"
            ];
          };
          currentVersion = 26;
        };
      };

      keyboardShortcuts = [
        {
          id = "key_openDownloads";
          key = "j";
          modifiers = {
            control = false;
            alt = false;
            shift = false;
            meta = false;
            accel = true;
          };
        }
        {
          id = "key_search2";
          disabled = true;
        }
      ];

      mods = [
        "e122b5d9-d385-4bf8-9971-e137809097d0" # No Top Sites
        "4ab93b88-151c-451b-a1b7-a1e0e28fa7f8" # No Sidebar Scrollbar
        "a6335949-4465-4b71-926c-4a52d34bc9c0" # Better Find Bar
        "b51ff956-6aea-47ab-80c7-d6c047c0d510" # Disable Status Bar
        "ad97bb70-0066-4e42-9b5f-173a5e42c6fc" # SuperPins
      ];

      pinsForce = true;
      pinsForceAction = "remove";
      pins = {
        "nix-config" = {
          id = "a1b2c3d4-e5f6-7890-abcd-ef1234567890";
          url = "https://gitlab.com/kylekwong/nix-config";
          position = 100;
          isEssential = true;
        };

        "github" = {
          id = "b1c2d3e4-f5a6-7890-abcd-ef1234567890";
          url = "https://github.com";
          position = 200;
          isEssential = true;
        };
      };

      spaceRouting = {
        defaultExternalRoute = "little-window";
      };

      userChrome = ''
        #zen-sidebar-top-buttons,
        #zen-sidebar-top-buttons-separator,
        .pinned-tabs-container-separator,
        #vertical-pinned-tabs-splitter,
        #urlbar-zoom-button,
        #zen-copy-url-button,
        #zen-page-actions-copy-url,
        #pageAction-urlbar-_test-copy-link,
        #pageAction-urlbar-copy-url,
        .urlbar-page-action[action-id="copy-url"],
        .urlbar-page-action[action-id="zen-copy-url"],
        .titlebar-button.titlebar-close,
        .titlebar-close,
        #titlebar-close,
        #back-button,
        #forward-button,
        #stop-reload-button,
        #reload-button,
        #stop-button {
          display: none !important;
        }

        #urlbar-results .urlbarView-row:nth-child(n+3) {
          display: none !important;
        }

        #urlbar-results:has(.urlbarView-row:first-child:not([type="search"])) .urlbarView-row:nth-child(n+2) {
          display: none !important;
        }

        :root:not([zen-compact-mode="true"]) #nav-bar {
          margin-top: 12px !important;
        }

        :root[zen-compact-mode="true"] #nav-bar {
          margin-top: 0px !important;
        }

        :root[zen-little-window]:not([zen-little-window-urlbar-only]) #zen-appcontent-navbar-wrapper {
          display: none !important;
        }

        :root[zen-little-window]:not([zen-little-window-urlbar-only]) #zen-tabbox-wrapper {
          margin: 0 !important;
        }

        :root[zen-little-window]:not([zen-little-window-urlbar-only]) #tabbrowser-tabbox #tabbrowser-tabpanels .browserSidebarContainer {
          border-radius: 0 !important;
          box-shadow: none !important;
        }
      '';
    };
  };
}
