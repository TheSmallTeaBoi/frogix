{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.frogix."vitrina-portal";
  home = config.home-manager.users.${config.frogix.user};

  name = "org.freedesktop.impl.portal.desktop.vitrina";
  backend = pkgs.writeShellApplication {
    name = "xdg-desktop-portal-vitrina";
    runtimeInputs = [ pkgs.quickshell ];
    text = ''
      export GI_TYPELIB_PATH=${lib.makeSearchPath "lib/girepository-1.0" [ pkgs.glib.out ]}
      exec ${lib.getExe (pkgs.python3.withPackages (p: [ p.pygobject3 ]))} ${./vitrina-portal/portal.py}
    '';
  };

  portal = pkgs.symlinkJoin {
    name = "xdg-desktop-portal-vitrina";
    paths = [
      (pkgs.writeTextDir "share/xdg-desktop-portal/portals/vitrina.portal" ''
        [portal]
        DBusName=${name}
        Interfaces=org.freedesktop.impl.portal.Access;org.freedesktop.impl.portal.AppChooser
        UseIn=niri
      '')
      (pkgs.writeTextDir "share/dbus-1/services/${name}.service" ''
        [D-BUS Service]
        Name=${name}
        Exec=${lib.getExe backend}
        SystemdService=xdg-desktop-portal-vitrina.service
      '')
      (pkgs.writeTextDir "lib/systemd/user/xdg-desktop-portal-vitrina.service" ''
        [Unit]
        Description=Portal dialogs (vitrina)
        PartOf=graphical-session.target
        After=graphical-session.target

        [Service]
        Type=dbus
        BusName=${name}
        ExecStart=${lib.getExe backend}
      '')
    ];
  };
in
{
  options.frogix."vitrina-portal".enable =
    lib.mkOption {
      type = lib.types.bool;
      default = config.frogix.enable;
      description = ''
        draw the "Open with" window and the permission questions (camera,
        microphone, running in the background and so on) that apps put to the
        desktop portal in vitrina instead of GNOME's and GTK's dialogs. Needs the
        niri session and vitrina. Apps with dialogs of their own keep them.
      '';
    }
    // {
      ui = {
        displayName = "App permission dialogs";
        summary = "Open with, camera and microphone";
        area = "Desktop shell";
        category = "Desktop";
      };
    };

  config = lib.mkIf (cfg.enable && config.frogix.display.enable && home.frogix.vitrina.enable) {
    xdg.portal = {
      extraPortals = [ portal ];
      # this file replaces niri's own niri-portals.conf, so it repeats it
      config.niri = {
        default = [
          "gnome"
          "gtk"
        ];
        "org.freedesktop.impl.portal.Access" = [ "vitrina" ];
        "org.freedesktop.impl.portal.AppChooser" = [ "vitrina" ];
        "org.freedesktop.impl.portal.Notification" = [ "gtk" ];
        "org.freedesktop.impl.portal.Secret" = [ "gnome-keyring" ];
      };
    };
  };
}
