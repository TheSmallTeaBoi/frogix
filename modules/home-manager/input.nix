# Mouse, touchpad and keyboard under niri. The Settings app changes the ones a
# host leaves alone, see settings.nix.
{ config, lib, ... }:
let
  cfg = config.frogix.input;
  toggle =
    default: description:
    lib.mkOption {
      type = lib.types.bool;
      inherit default description;
    };
  speed = lib.mkOption {
    type = lib.types.numbers.between (-1) 1;
    default = 0;
    description = "pointer speed, from -1 (slow) to 1 (fast)";
  };
in
{
  options.frogix.input = {
    mouse = {
      speed = speed // {
        ui = {
          displayName = "Mouse speed";
          summary = "-1 to 1";
        };
      };
      acceleration =
        toggle false "move further when the mouse moves faster. Off suits games, which often ignore it anyway"
        // {
          ui = {
            displayName = "Mouse acceleration";
            summary = "Faster moves go further";
          };
        };
      naturalScroll = toggle false "scroll the content instead of the view, like on a phone" // {
        ui = {
          displayName = "Mouse natural scrolling";
          summary = "Content follows your fingers";
        };
      };
      leftHanded = toggle false "swap the left and right buttons" // {
        ui = {
          displayName = "Left handed";
          summary = "Swap the buttons";
        };
      };
    };
    touchpad = {
      speed = speed // {
        ui = {
          displayName = "Touchpad speed";
          summary = "-1 to 1";
        };
      };
      tap = toggle true "tap the touchpad to click" // {
        ui = {
          displayName = "Tap to click";
          summary = "Tap the touchpad";
        };
      };
      naturalScroll = toggle true "scroll the content instead of the view, like on a phone" // {
        ui = {
          displayName = "Touchpad natural scrolling";
          summary = "Content follows your fingers";
        };
      };
      ignoreWhileTyping = toggle true "ignore the touchpad while typing" // {
        ui = {
          displayName = "Ignore while typing";
          summary = "Touchpad off while you type";
        };
      };
    };
    keyboard = {
      layout =
        lib.mkOption {
          type = lib.types.str;
          default = "us";
          example = "us,es";
          description = "XKB keyboard layout; several, separated by commas, can be switched between";
        }
        // {
          ui = {
            displayName = "Keyboard layout";
            summary = "Comma separated to switch";
          };
        };
      capsLock =
        lib.mkOption {
          type = lib.types.enum [
            "normal"
            "ctrl"
            "escape"
          ];
          default = "normal";
          description = "what the Caps Lock key does";
        }
        // {
          ui = {
            displayName = "Caps Lock";
            summary = "What the key does";
          };
        };
      repeatDelay =
        lib.mkOption {
          type = lib.types.ints.between 100 2000;
          default = 180;
          description = "milliseconds a key is held before it repeats";
        }
        // {
          ui = {
            displayName = "Repeat delay";
            summary = "Milliseconds";
            unit = "ms";
          };
        };
      repeatRate =
        lib.mkOption {
          type = lib.types.ints.between 1 200;
          default = 60;
          description = "how many times a second a held key repeats";
        }
        // {
          ui = {
            displayName = "Repeat rate";
            summary = "Per second";
            unit = "/s";
          };
        };
    };
    remaps =
      lib.mkOption {
        type = lib.types.attrsOf (lib.types.attrsOf lib.types.str);
        default = { };
        example = {
          "Logitech G305" = {
            BTN_SIDE = "KEY_LEFTCTRL + KEY_C";
            WHEEL_LEFT = "KEY_VOLUMEDOWN";
            KEY_F13 = "disable";
          };
        };
        description = "keys and buttons that do something else, per device, through Input Remapper (needs `services.input-remapper.enable`). Device names are the ones the Settings app shows; keys are Linux names like `KEY_A` and `BTN_SIDE`, or `WHEEL_UP`, `WHEEL_DOWN`, `WHEEL_LEFT` and `WHEEL_RIGHT`. A device listed here is locked in the Settings app, the others can be changed there";
      }
      // {
        ui = {
          displayName = "Remapped keys";
          summary = "Per device, via Input Remapper";
        };
      };
    focusFollowsMouse =
      toggle true "the window under the pointer is the active one, without a click"
      // {
        ui = {
          displayName = "Focus follows mouse";
          summary = "No click needed";
        };
      };
  };

  config.wayland.windowManager.niri.settings.input = lib.mkIf config.frogix.niri.enable (
    let
      flag = on: name: lib.optionalAttrs on { ${name} = { }; };
    in
    {
      # settings/settings.py builds the same from what is chosen in the app.
      # keep the two in step
      mouse = {
        accel-profile = if cfg.mouse.acceleration then "adaptive" else "flat";
        accel-speed = cfg.mouse.speed;
      }
      // flag cfg.mouse.naturalScroll "natural-scroll"
      // flag cfg.mouse.leftHanded "left-handed";
      touchpad = {
        accel-speed = cfg.touchpad.speed;
      }
      // flag cfg.touchpad.tap "tap"
      // flag cfg.touchpad.naturalScroll "natural-scroll"
      // flag cfg.touchpad.ignoreWhileTyping "dwt";
      keyboard = {
        xkb = {
          inherit (cfg.keyboard) layout;
          options = lib.concatStringsSep "," (
            [ "compose:menu" ]
            ++ lib.optional (cfg.keyboard.capsLock == "ctrl") "ctrl:nocaps"
            ++ lib.optional (cfg.keyboard.capsLock == "escape") "caps:escape"
          );
        };
        repeat-delay = cfg.keyboard.repeatDelay;
        repeat-rate = cfg.keyboard.repeatRate;
      };
    }
    # an included file can turn this on but not off, so while it is up to the
    # Settings app it only exists in the file that one writes
    // flag (
      config.frogix.settings.knobs."input.focusFollowsMouse".locked && cfg.focusFollowsMouse
    ) "focus-follows-mouse"
  );
}
