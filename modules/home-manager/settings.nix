# What the Settings app may change, and what the configuration has decided.
#
# Everything the app offers is a normal frogix option. Set one in your
# configuration and the app shows it locked. Leave it alone, or give it with
# lib.mkDefault, and the app can change it. Its choices are kept in
# ~/.config/frogix/settings.json and never win over the configuration.
{
  config,
  lib,
  options,
  pkgs,
  nixosConfig ? null,
  ...
}:
let
  cfg = config.frogix;
  niri = config.wayland.windowManager.niri.settings;

  paths = [
    "pywal.mode"
    "pywal.matchMode"
    "pywal.cycleInterval"
    "look.floatingBar"
    "look.reduceMotion"
    "look.idleMotion"
    "vitrina.extraLyrics"
    "daylight.nightLight"
    "daylight.warmth"
    "input.mouse.speed"
    "input.mouse.acceleration"
    "input.mouse.naturalScroll"
    "input.mouse.leftHanded"
    "input.touchpad.speed"
    "input.touchpad.tap"
    "input.touchpad.naturalScroll"
    "input.touchpad.ignoreWhileTyping"
    "input.keyboard.layout"
    "input.keyboard.capsLock"
    "input.keyboard.repeatDelay"
    "input.keyboard.repeatRate"
    "input.focusFollowsMouse"
    "idle.lock"
    "idle.screenOff"
    "idle.sleep"
  ]
  ++ map (kind: "xdg.apps.${kind}") (builtins.attrNames cfg.xdg.types);

  knob =
    path:
    let
      option = lib.getAttrFromPath (lib.splitString "." path) options.frogix;
    in
    {
      inherit (option) value;
      # anything stronger than lib.mkDefault is a decision
      locked = option.highestPrio < (lib.mkDefault null).priority;
    };

  # desktop apps this configuration starts by itself
  startup =
    lib.optional cfg.vesktop.enable "vesktop.desktop"
    ++ lib.optional cfg.qutebrowser.enable "org.qutebrowser.qutebrowser.desktop"
    ++ lib.optional config.services.easyeffects.enable "com.github.wwmm.easyeffects.desktop";

  remapper =
    if nixosConfig != null && nixosConfig.services.input-remapper.enable then
      nixosConfig.services.input-remapper.package
    else
      null;

  manifest = pkgs.writeText "frogix-settings.json" (
    builtins.toJSON {
      inherit startup;
      inherit (cfg.settings) knobs;
      inherit (cfg.xdg) types;
      input = niri.input or { };
      outputs = niri.output or [ ];
      idle = cfg.idle.commands;
      updates = cfg.updateNotifier.enable && nixosConfig != null && nixosConfig.frogix.updater.enable;
      inherit (cfg.input) remaps;
      # its version, which goes into the files it reads
      remapper = if remapper == null then "" else remapper.version;
      layouts = "${pkgs.xkeyboard_config}/share/X11/xkb/rules/base.lst";
    }
  );

  frogix-settings = pkgs.writeShellApplication {
    name = "frogix-settings";
    text = ''
      export FROGIX_SETTINGS=${manifest}
      export PATH="$PATH:${
        lib.makeBinPath (
          [
            pkgs.hypridle
            pkgs.glib
            pkgs.systemd
          ]
          ++ lib.optional (remapper != null) remapper
        )
      }"
      exec ${lib.getExe (pkgs.python3.withPackages (p: [ p.evdev ]))} ${./settings}/settings.py "$@"
    '';
  };
in
{
  options.frogix.settings = {
    knobs = lib.mkOption {
      type = lib.types.attrsOf lib.types.anything;
      internal = true;
      readOnly = true;
      default = lib.genAttrs paths knob;
      description = "value of every option the Settings app shows, and whether the configuration decided it";
    };
    package = lib.mkOption {
      type = lib.types.package;
      internal = true;
      readOnly = true;
      default = frogix-settings;
      defaultText = lib.literalMD "generated `frogix-settings` script";
      description = "reads and applies what is chosen in the Settings app";
    };
  };

  config = lib.mkIf cfg.niri.enable {
    home.packages = [ frogix-settings ];

    wayland.windowManager.niri = {
      # the first entry for a screen counts, so this has to come before ours
      settings.include = lib.mkBefore [
        {
          _args = [ "~/.config/frogix/screens.kdl" ];
          _props.optional = true;
        }
      ];
      # and here the last one does
      extraConfig = ''
        include optional=true "~/.config/frogix/niri.kdl"
      '';
    };

    # a rebuild may have locked or released something
    home.activation.frogixSettings = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
      run ${lib.getExe frogix-settings} apply || true
    '';
  };
}
