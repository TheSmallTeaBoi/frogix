{
  pkgs,
  config,
  lib,
  ...
}:
let
  cfg = config.frogix.qutebrowser;
  qute-containers = pkgs.fetchFromGitHub {
    owner = "s-praveen-kumar";
    repo = "qute-containers";
    rev = "main";
    sha256 = "sha256-g684sPSEJTRSk2V8LVrQsNeRIYtaQueRpZeREWtmQKw=";
  };

  sponsorblock = pkgs.replaceVars ./qute-sponsorblock/sponsorblock.js {
    skipCategories = builtins.toJSON cfg.sponsorblock.skipCategories;
  };
in
{
  options.frogix.qutebrowser = {
    enable =
      lib.mkOption {
        type = lib.types.bool;
        default = config.frogix.enable;
        description = "qutebrowser with the pywal rice: palette colors, ricecdp live light/dark, qute-darkreader, containers, sponsorblock, and qute-ublock";
      }
      // {
        ui = {
          displayName = "qutebrowser";
          summary = "Keyboard-driven browser";
          area = "Browser";
          category = "Apps";
        };
      };

    scrollFactor =
      lib.mkOption {
        type = lib.types.numbers.between 0.1 10;
        default = 1.0;
        example = 2.0;
        description = ''
          How far scrolling moves in qutebrowser, as a multiple of normal. niri
          applies it to every wheel and touchpad scroll sent to the window,
          high-resolution wheels included. Needs `frogix.niri`.
        '';
      }
      // {
        ui = {
          displayName = "Scroll speed";
          summary = "Multiple of normal";
        };
      };

    darkreader = {
      enable =
        lib.mkOption {
          type = lib.types.bool;
          default = cfg.enable;
          description = ''
            Fast Dark Reader-like website themer that remaps websites to the
            active pywal colorscheme in both dark and light modes, updating open
            tabs live on wallpaper and mode changes without reloading. Exposes a
            floating per-site panel (`<Space>td`), quick site toggle
            (`<Space>tD`), and
            `:darkreader-{panel,toggle,global-toggle,mode,accent,status,reload}`.
          '';
        }
        // {
          ui = {
            displayName = "Theme websites";
            summary = "Match pages to your colours";
          };
        };

      mode =
        lib.mkOption {
          type = lib.types.enum [
            "dynamic"
            "filter"
          ];
          default = "dynamic";
          description = ''
            Default website theming engine: `dynamic` rewrites page CSS rules and
            custom properties to live pywal CSS variables (zero flash, <1 ms
            palette swaps, preserves images/video); `filter` applies a GPU SVG
            colour matrix tuned to the active palette. Can be switched per site at
            runtime.
          '';
        }
        // {
          ui = {
            displayName = "Website theming method";
            summary = "Default engine";
          };
        };

      accentTint =
        lib.mkOption {
          type = lib.types.bool;
          default = true;
          description = ''
            Tint website primary links and blue UI accents with the active pywal
            `accent` role. When disabled, keeps a contrast-adjusted palette blue
            instead. Can be toggled per site at runtime.
          '';
        }
        // {
          ui = {
            displayName = "Tint links";
            summary = "Use the accent colour";
          };
        };
    };

    ublock.enable =
      lib.mkOption {
        type = lib.types.bool;
        default = cfg.enable;
        description = ''
          uBlock Origin-like engine layered on top of qutebrowser's native Rust
          Brave adblocker: $redirect surrogates, per-URL DocumentCreation cosmetic
          CSS + native :has() + ##+js() scriptlets, incremental QWebChannel/Rust
          generic cosmetic filtering (skipped when generichide is active),
          budgeted procedural filters, and :ublock-{status,toggle,cosmetic-toggle,zap,reload}.
        '';
      }
      // {
        ui = {
          displayName = "Stronger ad blocking";
          summary = "uBlock Origin-like";
        };
      };

    backForwardCache.enable =
      lib.mkOption {
        type = lib.types.bool;
        default = cfg.enable;
        description = ''
          Keep recently left pages in memory, so going back or forward shows them
          at once, with scroll position and form contents intact, instead of
          loading them again. Uses some extra RAM. Pages can opt out, in which
          case they reload as before.
        '';
      }
      // {
        ui = {
          displayName = "Instant back and forward";
          summary = "Keep recent pages in memory";
        };
      };

    # both off by default: they depend on the GPU and its VA-API driver
    hardwareVideo = {
      enable =
        lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = ''
            Decode video on the GPU through VA-API, which QtWebEngine ships
            turned off. Needs a working VA-API driver. Tested with
            nvidia-vaapi-driver on an RTX 2060; if videos stay black, turn it
            off again.
          '';
        }
        // {
          ui = {
            displayName = "GPU video decoding";
            summary = "VA-API";
          };
        };
      blockAv1 =
        lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = ''
            Make YouTube send VP9 or H.264 instead of AV1. For GPUs that cannot
            decode AV1, such as NVIDIA cards older than the RTX 30 series.
          '';
        }
        // {
          ui = {
            displayName = "Avoid AV1 video";
            summary = "For GPUs that cannot decode it";
          };
        };
    };

    sponsorblock.skipCategories =
      lib.mkOption {
        type = lib.types.listOf (
          lib.types.enum [
            "sponsor"
            "selfpromo"
            "interaction"
            "intro"
            "outro"
            "preview"
            "hook"
            "music_offtopic"
            "filler"
          ]
        );
        default = [ "sponsor" ];
        example = [
          "sponsor"
          "selfpromo"
          "interaction"
        ];
        description = ''
          SponsorBlock categories skipped automatically on YouTube. Each skip shows
          a notice with an Undo button. The other categories are only marked on
          the seekbar, except `filler`, which is hidden unless listed here.
        '';
      }
      // {
        ui = {
          displayName = "Skip on YouTube";
          summary = "SponsorBlock categories";
        };
      };
  };

  config = lib.mkIf cfg.enable {
    xdg.configFile."qutebrowser/ricecolors.py".source = ./qute-rice/ricecolors.py;

    # live light/dark for websites over the devtools protocol (see the module's
    # docstring; needs QTWEBENGINE_REMOTE_DEBUGGING, set on the niri spawn line)
    xdg.configFile."qutebrowser/ricecdp.py".source = ./qute-rice/ricecdp.py;
    # palette and mode changes without a :config-source (see its docstring)
    xdg.configFile."qutebrowser/ricelive.py".source = ./qute-rice/ricelive.py;
    # Vitrina-styled Qt chrome (sliding accent tab pill, rounded completion/downloads/toasts)
    xdg.configFile."qutebrowser/vitrina_ui.py".source = ./qute-rice/vitrina_ui.py;
    xdg.configFile."qutebrowser/greasemonkey/sponsorblock.js".source = sponsorblock;
    xdg.configFile."qutebrowser/greasemonkey/no-av1.js" = lib.mkIf cfg.hardwareVideo.blockAv1 {
      source = ./qute-no-av1.js;
    };
    xdg.configFile."qutebrowser/qute_ublock" = lib.mkIf cfg.ublock.enable {
      source = ./qute-ublock;
      recursive = true;
    };
    xdg.configFile."qutebrowser/qute_darkreader" = lib.mkIf cfg.darkreader.enable {
      source = ./qute-darkreader;
      recursive = true;
    };

    xdg.dataFile = {
      "qutebrowser/userscripts/container-open" = {
        source = "${qute-containers}/container-open";
        executable = true;
      };
      "qutebrowser/userscripts/container-add" = {
        source = "${qute-containers}/container-add";
        executable = true;
      };
      "qutebrowser/userscripts/container-rm" = {
        source = "${qute-containers}/container-rm";
        executable = true;
      };
      "qutebrowser/userscripts/container-ls" = {
        source = "${qute-containers}/container-ls";
        executable = true;
      };
    };

    # the config file that defines CONTAINER_LIST, CONTAINER_BASE and helper funcs
    xdg.dataFile."qutebrowser/userscripts/containers_config".source =
      "${qute-containers}/containers_config";

    programs.qutebrowser = {
      enable = true;
      settings = {
        hints.chars = "strdnaei";
        scrolling.smooth = true;

        # same interface font as GTK, Qt and vitrina
        fonts.default_family = [ config.frogix.look.uiFont ];
        fonts.default_size = "11pt";

        tabs.show = "multiple";
        # tabs the size of tabs, and corners from frogix.look where qutebrowser
        # draws its own boxes
        tabs.max_width = 260;
        tabs.title.alignment = "left";
        hints.radius = config.frogix.look.radius.control;
        keyhint.radius = config.frogix.look.radius.card;
        prompt.radius = config.frogix.look.radius.card;
        completion.shrink = true;
        completion.scrollbar.width = 8;
        scrolling.bar = "overlay";
        # (no custom adblock userscript — see content.blocking below)

        colors.webpage = {
          # fallback only — extraConfig below re-sets this from
          # ~/.config/rice/mode, and ricelive follows it at runtime.
          preferred_color_scheme = "dark";
          darkmode.enabled = false;
          darkmode.algorithm = "lightness-cielab";
        };

        statusbar.show = "in-mode";

        # restored tabs load on focus, so startup does not load all of them
        session.lazy_restore = lib.mkDefault true;
        auto_save.session = true;

        content = {
          pdfjs = true;
          persistent_storage = true;

          # native Rust Brave adblocker, extended by qute_ublock (see
          # frogix.qutebrowser.ublock) for $redirect surrogates, cosmetic CSS,
          # scriptlets, and incremental generic filtering without full-document
          # reflow sweeps. Matches uBlock Origin's default filter set (+ Fanboy
          # Annoyance) without overlapping AdGuard/regional lists or the legacy
          # Python blocked-hosts set.
          blocking = {
            method = lib.mkDefault "adblock";
            adblock.lists = lib.mkDefault [
              # uBlock Origin built-in lists
              "https://github.com/uBlockOrigin/uAssets/raw/master/filters/filters.txt"
              "https://raw.githubusercontent.com/uBlockOrigin/uAssets/master/filters/filters-2024.txt"
              "https://raw.githubusercontent.com/uBlockOrigin/uAssets/master/filters/filters-2025.txt"
              "https://raw.githubusercontent.com/uBlockOrigin/uAssets/master/filters/filters-2026.txt"
              "https://github.com/uBlockOrigin/uAssets/raw/master/filters/badware.txt"
              "https://github.com/uBlockOrigin/uAssets/raw/master/filters/privacy.txt"
              "https://github.com/uBlockOrigin/uAssets/raw/master/filters/unbreak.txt"
              "https://github.com/uBlockOrigin/uAssets/raw/master/filters/quick-fixes.txt"
              # EasyList / EasyPrivacy / Peter Lowe (uBO defaults)
              "https://easylist.to/easylist/easylist.txt"
              "https://easylist.to/easylist/easyprivacy.txt"
              "https://pgl.yoyo.org/adservers/serverlist.php?hostformat=adblockplus&showintro=0&mimetype=plaintext"
              # Cookie/popup annoyances
              "https://secure.fanboy.co.nz/fanboy-annoyance.txt"
            ];
          };
          javascript.can_open_tabs_automatically = lib.mkDefault false;
        };

        editor.command = [
          "emacsclient"
          "-c"
          "{file}"
        ];

      };
      keyBindings = {
        normal = {
          # Open bitwarden in this website
          " p" = "open -t https://vault.bitwarden.com/#/vault?search={url:host}";

          # Easier for me than the uppercase letters
          " h" = "back";
          " l" = "forward";

          # "Toggle"
          " tr" = "spawn --userscript readability";
          " td" =
            if cfg.darkreader.enable then
              "darkreader-panel"
            else
              "config-cycle colors.webpage.darkmode.enabled true false";
          " tD" = lib.mkIf cfg.darkreader.enable "darkreader-toggle";
          " tu" = "ublock-panel";

          # Tabs
          " 1" = "tab-focus 1";
          " 2" = "tab-focus 2";
          " 3" = "tab-focus 3";
          " 4" = "tab-focus 4";
          " 5" = "tab-focus 5";
          " 6" = "tab-focus 6";
          " 7" = "tab-focus 7";
          " 8" = "tab-focus 8";
          " 9" = "tab-focus 9";
          " `" = "tab-focus last";

          # "Buffer"
          " bd" = "tab-close";
          " bD" = "tab-only";
          " bn" = "tab-next";
          " bp" = "tab-prev";
          " bm" = "tab-move";
          " bb" = "tab-select";

          # Two browser windows, one per screen
          " bt" = "cmd-set-text -s :tab-take";

          # Containers
          " co" = "spawn --userscript container-open";
          " ca" = "cmd-set-text -s :spawn --userscript container-add";
          " cd" = "cmd-set-text -s :spawn --userscript container-rm";
          " cl" = "spawn --userscript container-ls";
          " cf" = "hint links userscript container-open";

          # MPV
          " mo" = "spawn mpv --force-window=immediate {url}";
          " mf" = "hint links mpv --force-window=immediate {url}";

        };
      };

      searchEngines = {
        # General
        g = "https://www.google.com/search?hl=en&q={}";
        ddg = "https://duckduckgo.com/?q={}";
        so = "https://stackoverflow.com/search?q={}";
        r = "https://www.reddit.com/search/?q={}";
        yt = "https://www.youtube.com/results?search_query={}";

        # Wikipedia
        w = "https://en.wikipedia.org/wiki/Special:Search?search={}&go=Go&ns0=1";
        ws = "https://es.wikipedia.org/wiki/Special:Search?search={}&go=Go&ns0=1";

        # Arch / Nix
        aw = "https://wiki.archlinux.org/?search={}";
        nw = "https://wiki.nixos.org/index.php?search={}";
        no = "https://search.nixos.org/options?query={}";
        np = "https://search.nixos.org/packages?query={}";
        hm = "https://home-manager-options.extranix.com/?query={}";
        nh = "https://mynixos.com/search?q={}";

        # Development
        gh = "https://github.com/search?q={}";
        gl = "https://gitlab.com/search?search={}";

        # Documentation
        mdn = "https://developer.mozilla.org/en-US/search?q={}";
        rs = "https://docs.rs/releases/search?query={}";
        npm = "https://www.npmjs.com/search?q={}";
      };

      perDomainSettings = {
        # Otherwise google doesn't let you sign in because "insecure"
        "https://accounts.google.com/*".content.headers.user_agent =
          "Mozilla/5.0 ({os_info}; rv:135.0) Gecko/20100101 Firefox/135";

        # Per-site dark mode is set in extraConfig, where it follows the rice
        # mode. Entries here are written after extraConfig and would override it.
      };

      extraConfig =
        #python
        ''
          import os

          # rice mode (see pywal.nix), read at startup. Later changes arrive
          # through ricelive, without re-running this file.
          mode_path = os.path.expanduser('~/.config/rice/mode')
          try:
              with open(mode_path) as f:
                  rice_mode = f.read().strip()
          except OSError:
              rice_mode = 'dark'
          if rice_mode != 'light':
              rice_mode = 'dark'

          config.set('colors.webpage.preferred_color_scheme', rice_mode)

          # and push it to the live pages: preferred_color_scheme is a startup-only
          # blink flag, ricecdp flips the media feature over devtools instead.
          # qute://* internal pages are styled live by ricelive.py via a
          # QWebEngineScript + per-tab JS injection (content.user_stylesheets
          # does not support URL patterns).
          import ricecdp
          ricecdp.apply()
        ''
        + lib.optionalString (!cfg.darkreader.enable) ''
          config.set('colors.webpage.darkmode.enabled', rice_mode == 'dark',
                     'www.w3schools.com')
        ''
        + lib.optionalString cfg.hardwareVideo.enable ''

          # Checked on QtWebEngine 6.140 with nvidia, 2026-12-25. The first
          # feature is off in QtWebEngine and the second accepts nvidia's
          # driver. Without GBM the GPU decodes but the picture stays black.
          c.qt.args.append('enable-features=AcceleratedVideoDecoder,VaapiIgnoreDriverChecks')
          c.qt.environ['QTWEBENGINE_FORCE_USE_GBM'] = '1'
        ''
        + lib.optionalString cfg.backForwardCache.enable ''

          # QtWebEngine ships this off and qutebrowser 3.7 has no setting for
          # it. Drop this once qutebrowser does. The timer waits for the
          # profiles, which do not exist yet while config.py runs.
          def enable_bfcache():
              from PyQt6.QtWebEngineCore import QWebEngineSettings
              from qutebrowser.browser.webengine import webenginesettings
              for profile in (webenginesettings.default_profile,
                              webenginesettings.private_profile):
                  if profile is not None:
                      profile.settings().setAttribute(
                          QWebEngineSettings.WebAttribute.BackForwardCacheEnabled, True)

          from PyQt6.QtCore import QTimer
          QTimer.singleShot(0, enable_bfcache)
        ''
        + lib.optionalString cfg.ublock.enable ''

          # uBlock Origin-like engine layered on top of braveadblock's Rust Engine
          import qute_ublock
          qute_ublock.apply()
        ''
        + lib.optionalString cfg.darkreader.enable ''

          # Fast pywal-native website themer (dark + light, live CSS-var swaps)
          import qute_darkreader
          qute_darkreader.apply(
              default_mode=${builtins.toJSON cfg.darkreader.mode},
              default_accent=${if cfg.darkreader.accentTint then "True" else "False"},
          )
        ''
        + lib.optionalString config.frogix.pywal.enable ''

          wal_options = {
              'vertical': ${if config.frogix.look.density == "roomy" then "8" else "6"},
              'horizontal': ${if config.frogix.look.density == "roomy" then "16" else "14"},
          }
          if os.path.exists('${config.home.homeDirectory}/.cache/wal/colors.json'):
              import ricecolors
              ricecolors.color(c, wal_options)

          import ricelive
          ricelive.start(wal_options, ricecdp)
        ''
        + ''

          import json
          import vitrina_ui
          vitrina_ui.start(json.loads(${
            builtins.toJSON (
              builtins.toJSON {
                radius_control = config.frogix.look.radius.control;
                radius_card = config.frogix.look.radius.card;
                radius_panel = config.frogix.look.radius.panel;
                gap = config.frogix.look.gap;
                bar_height = config.frogix.look.barHeight;
                reduce_motion = config.frogix.look.reduceMotion;
                idle_motion = config.frogix.look.idleMotion;
                ui_font = config.frogix.look.uiFont;
                bold_font = config.frogix.look.boldFont;
                density = config.frogix.look.density;
              }
            )
          }))

          c.content.javascript.log_message.excludes = {
            'userscript:_qute_stylesheet' : ['*Refused to apply inline style   because it violates the following Content Security Policy directive:   *'],
            'userscript:_qute_js' : ['*TrustedHTML*']
          }
        '';
    };
  };
}
