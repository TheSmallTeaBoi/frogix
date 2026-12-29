{ lib, ... }:
{
  options.frogix = {
    enable = lib.mkEnableOption "the frogix module suite" // {
      ui = {
        displayName = "Use frogix";
        summary = "Turn the whole frogix suite on";
        area = "Basics";
        category = "System";
      };
    };

    user =
      lib.mkOption {
        type = lib.types.str;
        description = "the primary user the frogix modules configure (no default: set it in your host)";
      }
      // {
        # who you are is not something to change from a text field
        ui.hidden = true;
      };
  };
}
