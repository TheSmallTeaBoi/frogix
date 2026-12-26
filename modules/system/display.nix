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
    Font="${config.home-manager.users.${config.frogix.user}.frogix.look.uiFont}"
    Picture="${../home-manager/wallpaper.png}"
  '';
in
{
  options.frogix.display.enable = lib.mkOption {
    type = lib.types.bool;
    default = config.frogix.enable;
    description = "sddm + the niri session, and the session plumbing its config hard-references";
  };
  options.frogix.display.autoLogin = lib.mkOption {
    type = lib.types.bool;
    default = false;
    description = "autologin the frogix user on the sddm niri session (off by default)";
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

    # lets Firefox load the wallpaper stylesheet pywal.nix links into its
    # profiles. does nothing on a host without Firefox.
    programs.firefox.preferences."toolkit.legacyUserProfileCustomizations.stylesheets" = true;

    services.displayManager = {
      sddm.enable = true;
      sddm.wayland.enable = true;
      sddm.theme = lib.mkDefault "frogix";
      defaultSession = "niri";
      autoLogin = {
        enable = cfg.autoLogin;
        user = config.frogix.user;
      };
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
