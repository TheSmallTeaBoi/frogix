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
    "wal/templates/fzfrc".text = ''
      --layout=reverse
      --border=none
      --padding=1,2
      --info=inline-right
      --separator=""
      --gutter=" "
      --pointer="▌"
      --marker="▌"
      --color=fg:{foreground},bg:-1,gutter:-1,hl:{accent}:regular
      --color=fg+:{on_accent}:bold,bg+:{accent},hl+:{on_accent}:bold:underline
      --color=border:{border},label:{subtle},prompt:{accent},pointer:{accent},marker:{second}
      --color=info:{faint},spinner:{accent},header:{subtle},query:{foreground}:regular
      --color=scrollbar:{border},preview-border:{border}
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
          "defaultRadius": "${px look.radius.control}"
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

      #navigator-toolbox {
        background-color: {background} !important;
        color: {foreground} !important;
        border-bottom: none !important;
      }

      #nav-bar,
      #PersonalToolbar {
        background-color: {background} !important;
        color: {foreground} !important;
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

      .tabbrowser-tab[selected] {
        color: {on_accent} !important;
      }

      #urlbar-background,
      #searchbar {
        border-radius: 999px !important;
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
          --in-content-primary-button-background: {accent} !important;
          --in-content-primary-button-text-color: {on_accent} !important;
          --newtab-background-color: {background} !important;
          --newtab-background-color-secondary: {raised} !important;
          --newtab-text-primary-color: {foreground} !important;
          --newtab-text-secondary-color: {subtle} !important;
          --newtab-primary-action-background: {accent} !important;
          --newtab-wordmark-color: {foreground} !important;
          font-family: "${look.uiFont}", sans-serif !important;
        }

        body {
          background-color: {background} !important;
          color: {foreground} !important;
          font-family: "${look.uiFont}", sans-serif !important;
        }
      }
    '';
  }
  // lib.optionalAttrs config.programs.starship.enable {
    "wal/templates/starship.toml".source = extend "starship.toml" config.programs.starship.settings ''

      [palettes.wal]
      accent = "{accent}"
      chip = "{raised}"
      on_accent = "{on_accent}"
      text = "{foreground}"
      subtle = "{subtle}"
      error = "{error}"
    '';
  }
  // lib.optionalAttrs config.programs.lazygit.enable {
    "wal/templates/lazygit.yml".text = ''
      gui:
        border: rounded
        nerdFontsVersion: "3"
        theme:
          activeBorderColor: ["{accent}"]
          inactiveBorderColor: ["{faint}"]
          searchingActiveBorderColor: ["{second}"]
          optionsTextColor: ["{subtle}"]
          selectedLineBgColor: ["{selection}"]
          inactiveViewSelectedLineBgColor: ["{raised}"]
          cherryPickedCommitFgColor: ["{on_accent}"]
          cherryPickedCommitBgColor: ["{accent}"]
          markedBaseCommitFgColor: ["{on_second}"]
          markedBaseCommitBgColor: ["{second}"]
          unstagedChangesColor: ["{error}"]
          defaultFgColor: ["{foreground}"]
    '';
  }
  // lib.optionalAttrs config.programs.bottom.enable {
    "wal/templates/bottom.toml".source = extend "bottom.toml" config.programs.bottom.settings ''

      [styles.cpu]
      all_entry_color = "{accent}"
      avg_entry_color = "{second}"
      cpu_core_colors = ["{color4}", "{color6}", "{color2}", "{color3}", "{color5}", "{color12}", "{color14}", "{color10}"]

      [styles.memory]
      ram_color = "{accent}"
      swap_color = "{second}"
      cache_color = "{third}"
      gpu_colors = ["{third}", "{color5}", "{color3}"]

      [styles.network]
      rx_color = "{accent}"
      tx_color = "{second}"
      rx_total_color = "{accent_soft}"
      tx_total_color = "{second}"

      [styles.tables.headers]
      color = "{subtle}"
      bold = false

      [styles.graphs]
      graph_color = "{faint}"

      [styles.graphs.legend_text]
      color = "{subtle}"

      [styles.widgets]
      border_color = "{border}"
      selected_border_color = "{accent}"
      widget_border_type = "Rounded"

      [styles.widgets.widget_title]
      color = "{foreground}"

      [styles.widgets.text]
      color = "{foreground}"

      [styles.widgets.selected_text]
      color = "{on_accent}"
      bg_color = "{accent}"

      [styles.widgets.disabled_text]
      color = "{faint}"
    '';
  };
}
