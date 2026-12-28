# pywal templates for apps that otherwise bring a look of their own. Same roles
# as everything in pywal.nix, same fonts and corners from frogix.look. pywal.nix
# merges `templates` into xdg.configFile and handles delivery.
#
# wal reads a line like `a { b: c }` as a broken marker and drops the whole
# file, so css rules keep their braces on lines of their own.
{
  config,
  lib,
  pkgs,
}:
let
  look = config.frogix.look;
  px = n: "${toString n}px";
  toml = pkgs.formats.toml { };

  # an app's home-manager settings, followed by palette lines
  extend =
    name: settings: extra:
    pkgs.runCommand "wal-${name}" { } ''
      sed -e 's/{/{{/g' -e 's/}/}}/g' -e 's/^palette = "ansi"$/palette = "wal"/' \
        ${toml.generate name settings} > $out
      cat ${pkgs.writeText "extra-${name}" extra} >> $out
    '';

  # Firefox reads its stylesheets once, but follows the GTK theme while it runs,
  # and rice-sync puts the palette in that. So these are written in the theme's
  # colours instead of being filled in by wal, and recolour without a restart.
  firefoxRoles =
    let
      mix = n: "color-mix(in srgb, -moz-dialogtext ${toString n}%, -moz-dialog)";
      roles = {
        background = "-moz-dialog";
        foreground = "-moz-dialogtext";
        raised = mix 6;
        overlay = mix 10;
        border = mix 17;
        subtle = mix 68;
        accent = "var(--frogix-accent)";
        on_accent = "var(--frogix-on-accent)";
        accent_soft = "color-mix(in srgb, var(--frogix-accent) 80%, -moz-dialogtext)";
      };
    in
    css:
    # without frogix.gtk there is no theme to follow: wal fills the colours in
    # and Firefox picks them up when it restarts.
    if !config.frogix.gtk.enable then
      css
    else
      # Firefox swaps the accent and its text when the text is the darker one,
      # which it is in dark mode. swap them back.
      ''
        :root {
          --frogix-accent: AccentColor;
          --frogix-on-accent: AccentColorText;
        }

        @media (prefers-color-scheme: dark) {
          :root {
            --frogix-accent: AccentColorText;
            --frogix-on-accent: AccentColor;
          }
        }

      ''
      + builtins.replaceStrings (map (r: "{${r}}") (lib.attrNames roles)) (lib.attrValues roles) css;

  firefoxVars = ''
    --color-accent-primary: {accent} !important;
    --color-accent-primary-hover: {accent_soft} !important;
    --color-accent-primary-active: {accent_soft} !important;
    --button-background-color-primary: {accent} !important;
    --button-background-color-primary-hover: {accent_soft} !important;
    --button-text-color-primary: {on_accent} !important;
    --button-background-color: {overlay} !important;
    --button-background-color-hover: {border} !important;
    --button-text-color: {foreground} !important;
    --button-border-radius: ${px look.radius.control} !important;
    --border-radius-small: ${px look.radius.control} !important;
    --border-radius-medium: ${px look.radius.card} !important;
    --border-radius-large: ${px look.radius.panel} !important;
    --focus-outline-color: {accent} !important;
    --link-color: {accent} !important;
    --text-color: {foreground} !important;
    --text-color-deemphasized: {subtle} !important;
    --border-color: {border} !important;
    --border-color-deemphasized: transparent !important;
    --background-color-canvas: {background} !important;
    --background-color-box: {raised} !important;
    --icon-color: {foreground} !important;
  '';
in
{
  # Papirus' blue folders with their four flat colours as markers. rice-sync
  # fills those in from the palette, so folders match the accent; every other
  # icon still comes from Papirus itself.
  folderIcons = pkgs.runCommand "frogix-folder-icons" { } ''
    for size in 22 24 32 48 64; do
      src=${pkgs.papirus-icon-theme}/share/icons/Papirus/''${size}x$size/places
      out_dir=$out/''${size}x$size/places
      mkdir -p $out_dir
      for icon in $src/*.svg; do
        real=$(basename "$(readlink -f $icon)")
        case $real in
          folder-bluegrey* | user-bluegrey*) ;;
          folder-blue*.svg | user-blue*.svg)
            if [ -L $icon ]; then
              ln -s $real $out_dir/$(basename $icon)
            else
              sed -e 's/#5294e2/@front@/g' -e 's/#4877b1/@back@/g' \
                -e 's/#1d344f/@glyph@/g' -e 's/#e4e4e4/@paper@/g' $icon > $out_dir/$real
            fi
            ;;
        esac
      done
    done
    {
      printf '[Icon Theme]\nName=@name@\nComment=Papirus with folders in the wallpaper accent\n'
      printf 'Inherits=@base@,hicolor\nDirectories=22x22/places,24x24/places,32x32/places,48x48/places,64x64/places\n'
      for size in 22 24 32 48; do
        printf '\n[%sx%s/places]\nContext=Places\nSize=%s\nType=Fixed\n' $size $size $size
      done
      printf '\n[64x64/places]\nContext=Places\nSize=64\nMinSize=64\nMaxSize=256\nType=Scalable\n'
    } > $out/index.theme
  '';

  templates = {
    # Uses reserved 256-colour role slots (250=accent, 251=on_accent,
    # 252=second, 254=subtle, 255=border) pushed live via OSC 4 by rice-apply
    # and colors-kitty.conf, plus -1 (terminal default), so running fzf adopts
    # the exact wallpaper accent across dark->dark and dark<->light switches.
    "wal/templates/fzfrc".text = ''
      --layout=reverse
      --border=none
      --padding=1,2
      --info=inline-right
      --separator=""
      --gutter=" "
      --pointer="▌"
      --marker="▌"
      --color=fg:-1,bg:-1,gutter:-1,hl:250:bold
      --color=fg+:251:bold,bg+:250,hl+:251:bold:underline
      --color=border:255,label:254,prompt:250,pointer:250,marker:252
      --color=info:254,spinner:250,header:254,query:-1:regular
      --color=scrollbar:255,preview-border:255
    '';

    # a Herdr theme; rice-sync copies it into the app's themes folder
    "wal/templates/herdr.json".text = ''
      {
        "background": "{background}",
        "foreground": "{foreground}",
        "selection": "{selection}",
        "cursor": "{accent}",
        "ansi": [
          "{color0}", "{color1}", "{color2}", "{color3}", "{color4}", "{color5}", "{color6}", "{color7}",
          "{color8}", "{color9}", "{color10}", "{color11}", "{color12}", "{color13}", "{color14}", "{color15}"
        ],
        "colors": {
          "background": "{background}",
          "foreground": "{foreground}",
          "surface": "{background}",
          "popover": "{raised}",
          "raised": "{raised}",
          "hover": "{overlay}",
          "border": "{border}",
          "input": "{raised}",
          "muted": "{subtle}",
          "dim": "{faint}",
          "accent": "{accent}",
          "accent_foreground": "{on_accent}",
          "ring": "{accent}",
          "working": "{warning}",
          "blocked": "{error}",
          "done": "{success}",
          "idle": "{faint}",
          "unknown": "{faint}"
        }
      }
    '';

    # a Feishin custom theme, delivered the same way. @mode@ is filled in there
    "wal/templates/feishin.json".text = ''
      {
        "mode": "@mode@",
        "app": {
          "content-background": "{background}",
          "sidebar-background": "{sunken}",
          "playerbar-background": "{sunken}",
          "border-color": "transparent",
          "card-background": "{raised}",
          "input-background": "{raised}",
          "button-default-background": "{raised}",
          "button-primary-background": "{accent}",
          "button-primary-foreground": "{on_accent}",
          "scrollbar-handle-background": "{border}",
          "scrollbar-handle-hover-background": "{faint}",
          "scrollbar-handle-active-background": "{faint}",
          "scrollbar-handle-border-radius": "999px"
        },
        "colors": {
          "background": "{background}",
          "background-alternate": "{sunken}",
          "foreground": "{foreground}",
          "foreground-muted": "{subtle}",
          "primary": "{accent}",
          "state-error": "{error}",
          "state-info": "{info}",
          "state-success": "{success}",
          "state-warning": "{warning}",
          "surface": "{raised}",
          "surface-foreground": "{foreground}"
        },
        "mantineOverride": {
          "defaultRadius": "${px look.radius.control}",
          "fontFamily": "${look.uiFont}, sans-serif",
          "fontFamilyMonospace": "${look.monoFont}, monospace"
        }
      }
    '';

    # Firefox's own interface. it reads this at startup only
    "wal/templates/firefox-chrome.css".text = firefoxRoles ''
      :root {
        ${firefoxVars}
        --toolbox-bgcolor: {background} !important;
        --toolbox-bgcolor-inactive: {background} !important;
        --toolbox-textcolor: {foreground} !important;
        --toolbox-textcolor-inactive: {subtle} !important;
        --lwt-accent-color: {background} !important;
        --lwt-text-color: {foreground} !important;
        --toolbar-bgcolor: {background} !important;
        --toolbar-background-color: {background} !important;
        --toolbar-color: {foreground} !important;
        --toolbar-text-color: {foreground} !important;
        --toolbar-field-background-color: {raised} !important;
        --toolbar-field-color: {foreground} !important;
        --toolbar-field-border-color: transparent !important;
        --toolbar-field-focus-background-color: {raised} !important;
        --toolbar-field-focus-color: {foreground} !important;
        --toolbar-field-focus-border-color: {accent} !important;
        --toolbarbutton-icon-fill: {foreground} !important;
        --toolbarbutton-hover-background: {overlay} !important;
        --toolbarbutton-active-background: {border} !important;
        --toolbarbutton-border-radius: ${px look.radius.control} !important;
        --tab-selected-bgcolor: {accent} !important;
        --tab-selected-textcolor: {on_accent} !important;
        --tab-background-color-selected: {accent} !important;
        --tab-text-color-selected: {on_accent} !important;
        --tab-hover-background-color: {raised} !important;
        --tab-background-color-hover: {raised} !important;
        --tab-border-radius: ${px look.radius.control} !important;
        --tab-loading-fill: {accent} !important;
        --urlbar-box-bgcolor: {overlay} !important;
        --urlbar-box-text-color: {foreground} !important;
        --urlbarView-highlight-background: {accent} !important;
        --urlbarView-highlight-color: {on_accent} !important;
        --urlbarView-hover-background: {overlay} !important;
        --arrowpanel-background: {raised} !important;
        --arrowpanel-color: {foreground} !important;
        --arrowpanel-border-color: transparent !important;
        --arrowpanel-border-radius: ${px look.radius.card} !important;
        --panel-background-color: {raised} !important;
        --panel-text-color: {foreground} !important;
        --panel-border-color: transparent !important;
        --panel-border-radius: ${px look.radius.card} !important;
        --panel-separator-color: {border} !important;
        --sidebar-background-color: {background} !important;
        --sidebar-text-color: {foreground} !important;
        --chrome-content-separator-color: transparent !important;
        --tabpanel-background-color: {background} !important;
        font-family: "${look.uiFont}", sans-serif !important;
      }

      window,
      #main-window,
      toolbar,
      tab,
      button,
      input,
      menupopup,
      panel {
        font-family: "${look.uiFont}", sans-serif !important;
      }

      /* Hide CSD window close/min/max controls — Niri owns window management */
      .titlebar-buttonbox-container,
      .titlebar-spacer {
        display: none !important;
      }

      #navigator-toolbox {
        background-color: {background} !important;
        color: {foreground} !important;
        border-bottom: none !important;
      }

      #nav-bar,
      #TabsToolbar,
      #PersonalToolbar {
        background-color: {background} !important;
        color: {foreground} !important;
        border: none !important;
        box-shadow: none !important;
      }

      #sidebar-splitter {
        border: none !important;
        background-color: transparent !important;
      }

      .tabbrowser-tab:not([selected], [multiselected]) {
        color: {subtle} !important;
      }

      .tabbrowser-tab:not([selected], [multiselected]):hover {
        color: {foreground} !important;
      }

      #sidebar-main,
      #sidebar-box {
        background-color: {background} !important;
        color: {foreground} !important;
      }

      .tabbrowser-tab[selected],
      .tabbrowser-tab[selected] .tab-label,
      .tabbrowser-tab[selected] .tab-text,
      .tabbrowser-tab[selected] .tab-icon-image,
      .tabbrowser-tab[selected] .tab-close-button {
        color: {on_accent} !important;
        fill: {on_accent} !important;
      }

      .tabbrowser-tab[selected] .tab-background {
        background-color: {accent} !important;
        background-image: none !important;
        border: none !important;
        box-shadow: none !important;
      }

      #urlbar-background,
      #searchbar {
        border-radius: 999px !important;
        border: none !important;
        box-shadow: none !important;
      }

      .urlbarView-body-outer {
        border-top: none !important;
      }

      .tab-background,
      .toolbarbutton-icon,
      .toolbarbutton-badge-stack,
      .urlbarView-row-inner {
        transition: background-color 140ms ease !important;
      }
    '';

    # Firefox's built-in pages: new tab, settings, add-ons
    "wal/templates/firefox-content.css".text = firefoxRoles ''
      @-moz-document url-prefix("about:"), url-prefix("chrome:") {
        :root {
          ${firefoxVars}
          --in-content-page-background: {background} !important;
          --in-content-page-color: {foreground} !important;
          --in-content-box-background: {raised} !important;
          --in-content-box-border-color: transparent !important;
          --in-content-border-color: transparent !important;
          --in-content-button-background: {raised} !important;
          --in-content-button-background-hover: {overlay} !important;
          --in-content-button-background-active: {border} !important;
          --in-content-primary-button-background: {accent} !important;
          --in-content-primary-button-text-color: {on_accent} !important;
          --in-content-accent-color: {accent} !important;
          --in-content-accent-color-active: {accent_soft} !important;
          --card-background-color: {raised} !important;
          --card-border-color: transparent !important;
          --input-background-color: {raised} !important;
          --input-border-color: transparent !important;
          --newtab-background-color: {background} !important;
          --newtab-background-color-secondary: {raised} !important;
          --newtab-text-primary-color: {foreground} !important;
          --newtab-text-secondary-color: {subtle} !important;
          --newtab-primary-action-background: {accent} !important;
          --newtab-wordmark-color: {foreground} !important;
          font-family: "${look.uiFont}", sans-serif !important;
        }

        body,
        button,
        input,
        select,
        menulist {
          font-family: "${look.uiFont}", sans-serif !important;
        }

        body {
          background-color: {background} !important;
          color: {foreground} !important;
        }

        button,
        menulist,
        input[type="text"],
        input[type="search"],
        search-textbox {
          border: none !important;
          box-shadow: none !important;
          border-radius: ${px look.radius.control}px !important;
        }

        .card,
        groupbox,
        richlistbox {
          border: none !important;
          box-shadow: none !important;
          border-radius: ${px look.radius.card}px !important;
        }

        #categories > .category {
          border-radius: ${px look.radius.control}px !important;
        }

        #categories > .category[selected] {
          background-color: {accent} !important;
          color: {on_accent} !important;
        }
      }
    '';
  }
  // lib.optionalAttrs config.programs.starship.enable {
    # Reserved 256-color OSC 4 role slots (248=raised, 249=error, 250=accent,
    # 251=on_accent, 254=subtle, 15=foreground) instead of 24-bit hex: Kitty
    # repaints indexed cells live on reload, so prompts already on screen
    # recolour instantly instead of staying frozen in the previous wallpaper.
    "wal/templates/starship.toml".source = extend "starship.toml" config.programs.starship.settings ''

      [palettes.wal]
      accent = "250"
      chip = "248"
      on_accent = "251"
      text = "15"
      subtle = "254"
      error = "249"
    '';
  }
  // lib.optionalAttrs config.programs.lazygit.enable {
    # Wallpaper-tinted neutral ANSI names (white=color15 fg, black=color0 bg,
    # reverse, default) let Kitty's live OSC 4/10/11 recolour running lazygit
    # cleanly across every hue and dark<->light switch without stale blue.
    "wal/templates/lazygit.yml".text = ''
      disableStartupPopups: true
      update:
        method: never
      gui:
        border: rounded
        nerdFontsVersion: "3"
        theme:
          activeBorderColor: ["white", "bold"]
          inactiveBorderColor: ["default"]
          searchingActiveBorderColor: ["cyan", "bold"]
          optionsTextColor: ["default"]
          selectedLineBgColor: ["reverse"]
          inactiveViewSelectedLineBgColor: ["default"]
          cherryPickedCommitFgColor: ["black"]
          cherryPickedCommitBgColor: ["white"]
          markedBaseCommitFgColor: ["black"]
          markedBaseCommitBgColor: ["cyan"]
          unstagedChangesColor: ["red"]
          defaultFgColor: ["default"]
    '';
  }
  // lib.optionalAttrs config.programs.bottom.enable {
    # Wallpaper-tinted neutral ANSI roles (white=color15 fg, black=color0 bg,
    # dark gray=color8 subtle, reset=default) + semantic series colours so
    # running btm recolours atomically across all hues and dark<->light
    # switches with zero stale blue and high contrast in both modes.
    "wal/templates/bottom.toml".source = extend "bottom.toml" config.programs.bottom.settings ''

      [styles.cpu]
      all_entry_color = "white"
      avg_entry_color = "cyan"
      cpu_core_colors = ["yellow", "cyan", "green", "magenta", "blue", "red", "light cyan", "light green"]

      [styles.memory]
      ram_color = "green"
      swap_color = "yellow"
      cache_color = "cyan"
      gpu_colors = ["magenta", "yellow", "green"]

      [styles.network]
      rx_color = "green"
      tx_color = "cyan"
      rx_total_color = "light green"
      tx_total_color = "light cyan"

      [styles.tables.headers]
      color = "dark gray"
      bold = false

      [styles.graphs]
      graph_color = "dark gray"

      [styles.graphs.legend_text]
      color = "dark gray"

      [styles.widgets]
      border_color = "dark gray"
      selected_border_color = "white"
      widget_border_type = "Rounded"

      [styles.widgets.widget_title]
      color = "reset"

      [styles.widgets.text]
      color = "reset"

      [styles.widgets.selected_text]
      color = "black"
      bg_color = "white"

      [styles.widgets.disabled_text]
      color = "dark gray"
    '';
  };
}
