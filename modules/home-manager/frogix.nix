{ config, lib, ... }:
{
  options.frogix = {
    enable = lib.mkEnableOption "frogix home-manager modules" // {
      # inherited from the system side, where it belongs
      ui.hidden = true;
    };

    user =
      lib.mkOption {
        type = lib.types.str;
        description = "the primary user (inherited from the NixOS side by default)";
      }
      // {
        ui.hidden = true;
      };

    wallpapersDir =
      lib.mkOption {
        type = lib.types.str;
        default = "${config.home.homeDirectory}/Pictures/Wallpapers";
        description = ''
          directory wallpapers are shuffled from; seeded with the bundled
          wallpaper.png while it holds no files
        '';
      }
      // {
        ui = {
          displayName = "Wallpaper folder";
          summary = "Pictures to shuffle";
          input = "dir";
          area = "Theme and wallpaper";
          category = "Appearance";
        };
      };

    screens = lib.mkOption {
      type = lib.types.submodule {
        options = {
          main =
            lib.mkOption {
              type = lib.types.str;
              description = "the main monitor — mandatory; niri/pywal/vitrina reference it directly";
            }
            // {
              ui = {
                displayName = "Main monitor";
                summary = "Output name, like DP-1";
                input = "monitor";
              };
            };
          left =
            lib.mkOption {
              type = lib.types.nullOr lib.types.str;
              default = null;
              description = "the left monitor — niri/pywal use it; rules referencing an unset screen are omitted";
            }
            // {
              ui = {
                displayName = "Left monitor";
                summary = "Output name, like HDMI-A-1";
                input = "monitor";
              };
            };
          right =
            lib.mkOption {
              type = lib.types.nullOr lib.types.str;
              default = null;
              description = "the right monitor — niri/pywal use it; rules referencing an unset screen are omitted";
            }
            // {
              ui = {
                displayName = "Right monitor";
                summary = "Output name, like HDMI-A-3";
                input = "monitor";
              };
            };
          outputs =
            lib.mkOption {
              type = lib.types.listOf lib.types.attrs;
              default = [ ];
              description = "niri monitor rules (mode, scale, position, transform, per-screen layout) — host hardware layout";
            }
            // {
              ui = {
                displayName = "Monitor rules";
                summary = "Mode, scale, position, rotation";
              };
            };

          autoLayout =
            lib.mkOption {
              type = lib.types.nullOr (
                lib.types.submodule {
                  options.widths = lib.mkOption {
                    type = lib.types.attrsOf lib.types.int;
                    description = ''
                      logical (post-scale/transform) width per role — niri computes
                      x offsets cumulatively in left -> main -> right order and
                      top-aligns (y = 0); a position the host wrote still wins
                    '';
                  };
                }
              );
              default = null;
              description = ''
                compute niri output positions from screen widths — niri
                auto-placement sorts unpositioned outputs by name, so the
                physical left -> main -> right arrangement must be explicit
              '';
            }
            // {
              ui = {
                displayName = "Automatic placement";
                summary = "Positions from screen widths";
                area = "Monitors";
                category = "Screens and input";
              };
            };
        };
      };
      description = "monitor names as niri/wlpicker see them";
    };
  };
}
