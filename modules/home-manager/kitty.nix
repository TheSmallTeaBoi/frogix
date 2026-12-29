{
  config,
  lib,
  ...
}:
let
  cfg = config.frogix.kitty;
in
{
  options.frogix."kitty".enable =
    lib.mkOption {
      type = lib.types.bool;
      default = config.frogix.enable;
      description = "kitty terminal wired to the pywal palette";
    }
    // {
      ui = {
        displayName = "kitty";
        summary = "Terminal with wallpaper colours";
        area = "Terminal";
        category = "Development";
      };
    };

  config = lib.mkIf cfg.enable (
    let
      fontName = config.frogix.look.monoFont;
    in
    {
      programs.kitty = {
        enable = true;
        shellIntegration.enableFishIntegration = true;
        settings = {
          shell_integration = "no-cursor";
          cursor_blink_interval = "0.5 ease-in-out";
          cursor_trail = 1;
          cursor_trail_decay = "0.1 0.4";

          italic_font = "${fontName} Italic";
          bold_italic_font = "${fontName} Bold Italic";
          bold_font = "${fontName} Bold";

          # flat look: fully opaque terminal
          background_opacity = "1.0";

          enable_audio_bell = false;
          confirm_os_window_close = 0;
          window_padding_width = config.frogix.look.padding;
          tab_bar_min_tabs = 2;
          tab_bar_edge = "top";
          tab_bar_style = "powerline";
          tab_powerline_style = "round";
          tab_title_template = "{title}{' :{}:'.format(num_windows) if num_windows > 1 else ''}";
        };
        # pywal writes the palette; without it the include would be a missing
        # file, which kitty treats as a config error.
        # kitty stops blinking after 15 idle seconds; idle is when it should not
        extraConfig =
          lib.optionalString (config.frogix.look.idleMotion && !config.frogix.look.reduceMotion) ''
            cursor_stop_blinking_after 0
          ''
          + lib.optionalString config.frogix.pywal.enable ''
            include ~/.cache/wal/colors-kitty.conf
          '';
        # some sort of race condition with kitty and starship
        # https://github.com/kovidgoyal/kitty/issues/4476#issuecomment-1013617251
        shellIntegration.enableBashIntegration = false;
      };
    }
  );
}
