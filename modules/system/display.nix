{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.frogix.display;

  # where the user's theme leaves its colours and picture for the login screen,
  # which runs as another user and can't look into a home folder. rice-apply
  # (home-manager/pywal.nix) writes here; without it theme.conf applies.
  loginState = "/var/lib/frogix-login";
  loginTheme = pkgs.runCommand "sddm-theme-frogix" { } ''
    dir=$out/share/sddm/themes/frogix
    mkdir -p $dir
    cp ${./login/Main.qml} $dir/Main.qml
    cp ${./login/metadata.desktop} $dir/metadata.desktop
    cp ${loginDefaults} $dir/theme.conf
    ln -s ${loginState}/theme.conf $dir/theme.conf.user
  '';
  loginDefaults = pkgs.writeText "theme.conf" ''
    [General]
    Background="#0f1115"
    Foreground="#e3e6ec"
    Accent="#8aa7f0"
    AccentText="#10131a"
    Field="#1d2029"
    Error="#f08a94"
    Second="#bbca7f"
    Third="#5db199"
    Calm="${lib.boolToString config.home-manager.users.${config.frogix.user}.frogix.look.reduceMotion}"
    Idle="${
      let
        inherit (config.home-manager.users.${config.frogix.user}.frogix) look;
      in
      lib.boolToString (look.idleMotion && !look.reduceMotion)
    }"
    Font="${config.home-manager.users.${config.frogix.user}.frogix.look.uiFont}"
    BoldFont="${config.home-manager.users.${config.frogix.user}.frogix.look.boldFont}"
    Picture="${../home-manager/wallpaper.png}"
  '';
  mainScreen = config.home-manager.users.${config.frogix.user}.frogix.screens.main;
  xkb = config.services.xserver.xkb;
  westonConfig = pkgs.writeText "weston.ini" ''
    [keyboard]
    keymap_layout=${xkb.layout}
    keymap_model=${xkb.model}
    keymap_options=${xkb.options}
    keymap_variant=${xkb.variant}

    [libinput]
    enable-tap=${lib.boolToString config.services.libinput.touchpad.tapping}
    left-handed=${lib.boolToString config.services.libinput.mouse.leftHanded}

    # Place the greeter on the host's main monitor instead of whichever
    # connector DRM happens to enumerate first.
    [output]
    name=${mainScreen}
    app-ids=sddm-greeter-qt6,sddm-greeter,org.freedesktop.sddm.greeter
  '';
in
{
  options.frogix.display.enable =
    lib.mkOption {
      type = lib.types.bool;
      default = config.frogix.enable;
      description = "sddm + the niri session, and the session plumbing its config hard-references";
    }
    // {
      ui = {
        displayName = "Graphical login";
        summary = "Login screen and the niri session";
        area = "Desktop shell";
        category = "Desktop";
      };
    };

  config = lib.mkIf cfg.enable {
    # electron apps should run native wayland
    environment.variables.NIXOS_OZONE_WL = "1";

    # graphical apps (herdr, app launchers, systemctl --user units) inherit the
    # session PATH, which on this setup lacks /run/current-system/sw/bin — so
    # anything only on the system profile (pi, agy) is invisible to them even
    # though a shell resolves it fine. systemd --user merges this into every
    # session process's environment (environment.d is read by systemd --user at
    # login, and niri-session runs in that scope).
    environment.sessionVariables.PATH = lib.mkForce ([
      "/run/wrappers/bin"
      "$HOME/.nix-profile/bin"
      "/nix/profile/bin"
      "$HOME/.local/state/nix/profile/bin"
      "/etc/profiles/per-user/$USER/bin"
      "/nix/var/nix/profiles/default/bin"
      "/run/current-system/sw/bin"
    ]);

    programs.niri.enable = true;

    # the lock screen checks passwords against this
    security.pam.services.hyprlock = { };

    # 2026-12-26: Quickshell 0.3.2's WlrScreencopyContext::OutputTransformQuery
    # inherits QtWayland::wl_output, so its secondary wl_output proxy shares
    # QtWayland::wl_output::m_wl_output_listener with Qt's QWaylandScreen.
    # When niri delivers wl_surface.enter for that proxy during ScreencopyView
    # (ThemeWave), Qt's QWaylandScreen::fromWlOutput() misidentifies
    # OutputTransformQuery as a QWaylandScreen, shifts the pointer by -0x10
    # into a null vptr, poisons QWaylandSurface::m_screens, and segfaults in
    # QWaylandSurface::surface_enter. Patch it to bind wl_output with a private
    # C wl_output_listener; drop once upstream quickshell fixes OutputTransformQuery.
    nixpkgs.overlays = [
      (_final: prev: {
        quickshell = prev.quickshell.overrideAttrs (old: {
          patches = (old.patches or [ ]) ++ [ ./quickshell-wlr-screencopy-wl-output.patch ];
        });
      })
    ];

    # lets Firefox load the wallpaper stylesheet pywal.nix links into its
    # profiles. does nothing on a host without Firefox.
    programs.firefox.preferences."toolkit.legacyUserProfileCustomizations.stylesheets" = true;

    services.displayManager = {
      sddm.enable = true;
      sddm.wayland.enable = true;
      sddm.wayland.compositorCommand = "${lib.getExe pkgs.weston} --shell=kiosk -c ${westonConfig}";
      sddm.theme = lib.mkDefault "frogix";
      defaultSession = "niri";
    };

    # session plumbing the niri config hard-references — always present with
    # the display stack, independent of frogix.packages:
    #   nemo               Mod+E bind + xdg default for directories
    #   loupe, file-roller xdg defaults for images and archives
    #   feh                quick look at an image from the terminal
    #   xwayland-satellite X11 apps under niri
    #   grimblast          screenshots
    systemd.tmpfiles.settings.frogix-login.${loginState}.d = {
      user = config.frogix.user;
      mode = "0755";
    };

    environment.systemPackages = with pkgs; [
      loginTheme
      nemo
      feh
      loupe
      file-roller
      xwayland-satellite
      grimblast
    ];

    # battery level for vitrina. does nothing on a desktop computer
    services.upower.enable = lib.mkDefault true;
    # vitrina is the password prompt that answers these
    security.polkit.enable = true;

    # Drive mounting in the session's file browser (nemo's sidebar, removable
    # media). gvfs pulls in udisks2 itself; keep it with the display stack so a
    # host that has no sops (and therefore frogix.services off) still gets it.
    services.gvfs = {
      enable = true;
      package = pkgs.gvfs;
    };
  };
}
