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
  options.frogix.look = {
    density = lib.mkOption {
      type = lib.types.enum [
        "compact"
        "roomy"
      ];
      default = "compact";
      description = ''
        how much space the desktop gives itself: compact keeps the bar, the frame
        and the gaps thin, roomy makes them larger and easier to hit
      '';
    };
    roundness = lib.mkOption {
      type = lib.types.numbers.between 0 1.5;
      default = 1.0;
      description = "scales every corner in every app at once: 0 is square, 1 is the normal look";
    };

    floatingBar = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Show the Vitrina bar as separate rounded pills with transparent gaps. Toggle it in Settings under Appearance.";
    };

    reduceMotion = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "fades instead of movement, in the desktop and between windows";
    };

    # Nunito is round like Maple Mono, and heavy enough for headings
    uiFont = lib.mkOption {
      type = lib.types.str;
      default = "Nunito";
      description = "font for interfaces; add the package to `frogix.core.fonts` if you change it";
    };
    boldFont = lib.mkOption {
      type = lib.types.str;
      default = cfg.uiFont;
      defaultText = lib.literalExpression "config.frogix.look.uiFont";
      description = "Font for bold labels, clocks and Vesktop emphasis. Install the family through frogix.core.fonts.";
    };
    monoFont = lib.mkOption {
      type = lib.types.str;
      default = "Maple Mono NF";
      description = "font for the terminal and code; add the package to `frogix.core.fonts` if you change it";
    };

    gap = size (pick 6 10) "space around and between windows";
    focusRingWidth = lib.mkOption {
      type = lib.types.ints.unsigned;
      default = 2;
      internal = true;
      description = "Width of the Niri focus ring in the desktop palette.";
    };
    padding = size (pick 14 20) "space between a window's edge and its text";
    barHeight = size (pick 28 38) "height of the bar";
    frame = size (pick 4 8) "thickness of the frame around the main screen";

    radius = {
      window = corner 16 "corners of windows";
      panel = corner 28 "corners of popups that float on their own";
      card = corner 20 "corners of blocks inside a panel";
      control = corner 14 "corners of buttons, rows and inputs";
    };
  };
}
