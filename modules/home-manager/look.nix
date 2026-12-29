# The shape of the desktop, shared by every module that draws something, so
# apps agree on fonts, corners and spacing. Colours come from pywal-frogix.py.
#
# The language: soft shapes with no outlines, set apart by tone alone. Wherever
# you are (tab, workspace, row, folder) is one solid accent shape that slides
# to the next place. Things grow with a small bounce and leave without one.
{ config, lib, ... }:
let
  cfg = config.frogix.look;
  roomy = cfg.density == "roomy";
  pick = compact: wide: if roomy then wide else compact;
  round = n: builtins.floor (n * cfg.roundness + 0.5);

  size =
    default: description:
    lib.mkOption {
      type = lib.types.ints.unsigned;
      inherit default description;
      defaultText = lib.literalMD "from `frogix.look.density`";
    };
  corner =
    base: description:
    lib.mkOption {
      type = lib.types.ints.unsigned;
      default = round base;
      defaultText = lib.literalMD "${toString base} times `frogix.look.roundness`";
      inherit description;
    };
in
{
  imports = [
    (lib.mkRemovedOptionModule [ "frogix" "look" "frame" ] "The frame around the screen is gone.")
  ];

  options.frogix.look = {
    density =
      lib.mkOption {
        type = lib.types.enum [
          "compact"
          "roomy"
        ];
        default = "compact";
        description = ''
          how much space the desktop gives itself: compact keeps the bar
          and the gaps thin, roomy makes them larger and easier to hit
        '';
      }
      // {
        ui = {
          displayName = "Density";
          summary = "Compact or roomy";
        };
      };
    roundness =
      lib.mkOption {
        type = lib.types.numbers.between 0 1.5;
        default = 1.0;
        description = "scales every corner in every app at once: 0 is square, 1 is the normal look";
      }
      // {
        ui = {
          displayName = "Roundness";
          summary = "0 square, 1 normal";
        };
      };

    floatingBar =
      lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Show the Vitrina bar as separate rounded pills with transparent gaps. Toggle it in Settings under Appearance.";
      }
      // {
        ui = {
          displayName = "Floating bar";
          summary = "Separate rounded pills";
        };
      };

    reduceMotion =
      lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "fades instead of movement, in the desktop and between windows";
      }
      // {
        ui = {
          displayName = "Reduce motion";
          summary = "Fades instead of movement";
        };
      };

    idleMotion =
      lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = ''
          Small animations while nothing is happening: a light crossing whatever
          is selected (workspaces, Settings, Discord, GTK lists), a cursor that
          keeps breathing (kitty, Emacs), and a slow drift on the lock and login
          screens. `reduceMotion` turns them off too. The Settings switch acts
          on the desktop shell at once; other apps and the login screen follow
          the configuration.
        '';
      }
      // {
        ui = {
          displayName = "Idle animations";
          summary = "Small motion while nothing happens";
        };
      };

    # Nunito is round like Maple Mono, and heavy enough for headings
    uiFont =
      lib.mkOption {
        type = lib.types.str;
        default = "Nunito";
        description = "font for interfaces; add the package to `frogix.core.fonts` if you change it";
      }
      // {
        ui = {
          displayName = "Interface font";
          summary = "Menus and labels";
          input = "font";
        };
      };
    boldFont =
      lib.mkOption {
        type = lib.types.str;
        default = cfg.uiFont;
        defaultText = lib.literalExpression "config.frogix.look.uiFont";
        description = "Font for bold labels, clocks and Vesktop emphasis. Install the family through frogix.core.fonts.";
      }
      // {
        ui = {
          displayName = "Bold font";
          summary = "Labels and clocks";
          input = "font";
        };
      };
    monoFont =
      lib.mkOption {
        type = lib.types.str;
        default = "Maple Mono NF";
        description = "font for the terminal and code; add the package to `frogix.core.fonts` if you change it";
      }
      // {
        ui = {
          displayName = "Code font";
          summary = "Terminal and code";
          input = "font";
        };
      };

    gap = size (pick 6 10) "space around and between windows" // {
      ui = {
        displayName = "Window gap";
        summary = "Space around windows";
        unit = "px";
      };
    };
    focusRingWidth = lib.mkOption {
      type = lib.types.ints.unsigned;
      default = 2;
      internal = true;
      description = "Width of the Niri focus ring in the desktop palette.";
    };
    padding = size (pick 14 20) "space between a window's edge and its text" // {
      ui = {
        displayName = "Window padding";
        summary = "Space inside windows";
        unit = "px";
      };
    };
    barHeight = size (pick 28 38) "height of the bar" // {
      ui = {
        displayName = "Bar height";
        summary = "Pixels";
        unit = "px";
        area = "Look";
        category = "Appearance";
      };
    };

    radius = {
      window = corner 16 "corners of windows" // {
        ui = {
          displayName = "Window corners";
          summary = "Windows";
          unit = "px";
        };
      };
      panel = corner 28 "corners of popups that float on their own" // {
        ui = {
          displayName = "Popup corners";
          summary = "Floating popups";
          unit = "px";
        };
      };
      card = corner 20 "corners of blocks inside a panel" // {
        ui = {
          displayName = "Card corners";
          summary = "Blocks inside panels";
          unit = "px";
        };
      };
      control = corner 14 "corners of buttons, rows and inputs" // {
        ui = {
          displayName = "Control corners";
          summary = "Buttons and inputs";
          unit = "px";
        };
      };
    };
  };
}
