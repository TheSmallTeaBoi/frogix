# The boot and shutdown animation, in the colours of the last theme.
#
# The theme changes while the system runs, but what boots is fixed by the last
# rebuild. So the pictures live outside of it: rice-apply (home-manager/
# pywal.nix) leaves the colours in /var/lib/frogix-login, a service here turns
# them into pictures, and early boot copies those off the disk as soon as it is
# there. Nothing is written to the boot partition.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.frogix.splash;
  python = pkgs.python3.withPackages (p: [ p.pillow ]);
  plymouth = lib.getExe' config.boot.plymouth.package "plymouth";
  colours = "/var/lib/frogix-login/theme.conf";
  state = "/var/lib/frogix-splash";
  # early boot has the real disk, but not yet the bind mounts of impermanence
  early =
    "/sysroot"
    + lib.optionalString config.frogix.impermanence.enable config.frogix.impermanence.persistPath
    + state;

  shapes =
    pkgs.runCommand "frogix-splash-shapes"
      {
        nativeBuildInputs = [
          (pkgs.python3.withPackages (p: [
            p.pillow
            p.numpy
          ]))
        ];
      }
      ''
        python3 ${./splash/splash.py} shapes $out
      '';

  theme =
    pkgs.runCommand "plymouth-theme-frogix"
      {
        nativeBuildInputs = [ python ];
      }
      ''
        dir=$out/share/plymouth/themes/frogix
        python3 ${./splash/splash.py} colour ${shapes} /dev/null $dir
        cp ${./splash/frogix.script} $dir/frogix.script
        substitute ${./splash/frogix.plymouth} $dir/frogix.plymouth --subst-var out
      '';
in
{
  options.frogix.splash.enable =
    lib.mkOption {
      type = lib.types.bool;
      # without a login screen it would only cover up the console
      default = config.frogix.display.enable;
      defaultText = lib.literalExpression "config.frogix.display.enable";
      description = ''
        an animation while the computer starts and shuts down, in the colours of
        the last wallpaper theme. Press Escape during it to see what is going on
      '';
    }
    // {
      ui = {
        displayName = "Boot animation";
        summary = "Shown at start and shutdown";
        area = "Theme and wallpaper";
        category = "Appearance";
      };
    };

  config = lib.mkIf cfg.enable {
    boot = {
      plymouth = {
        enable = true;
        theme = lib.mkDefault "frogix";
        themePackages = [ theme ];
        # draw on the picture the firmware left right away. waiting for the real
        # graphics driver can take longer than the whole boot
        extraConfig = "UseSimpledrm=1";
      };
      # text would show for a moment before and after the animation. errors still do
      consoleLogLevel = lib.mkDefault 3;
      kernelParams = [
        "udev.log_level=3"
        "systemd.show_status=auto"
        "vt.global_cursor_default=0"
      ];

      initrd.systemd.services.frogix-splash = {
        description = "Colours of the last theme for the boot animation";
        wantedBy = [ "initrd.target" ];
        before = [
          "initrd-cleanup.service"
          "initrd-switch-root.target"
        ];
        unitConfig = {
          DefaultDependencies = false;
          RequiresMountsFor = early;
        };
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
        };
        # moved into place in one go, plymouth is already looking for it. never
        # fails: this is not worth stopping a boot for
        script = ''
          if [ -d ${early}/v1 ]; then
            mkdir -p /run/frogix-splash &&
              cp -r ${early}/v1 /run/frogix-splash/.new &&
              mv /run/frogix-splash/.new /run/frogix-splash/v1 || true
          else
            # no theme yet, on the very first start
            mkdir -p /run/frogix-splash &&
              ln -s /etc/plymouth/themes/frogix /run/frogix-splash/v1 || true
          fi
        '';
      };
    };

    systemd = {
      services = {
        # plymouth's picture vanishes with it, and the login screen takes a
        # second to appear. so let the shape fade, stop drawing, and only quit
        # once something else is on screen
        plymouth-quit.serviceConfig.ExecStart = lib.mkIf config.frogix.display.enable [
          ""
          "-${plymouth} display-message --text=frogix-leave"
          "-${lib.getExe' pkgs.coreutils "sleep"} 0.3"
          "-${plymouth} deactivate"
        ];
        frogix-splash-end = lib.mkIf config.frogix.display.enable {
          description = "End of the boot animation";
          wantedBy = [ "multi-user.target" ];
          after = [
            "plymouth-quit.service"
            "display-manager.service"
          ];
          before = [ "plymouth-quit-wait.service" ];
          restartIfChanged = false;
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            ExecStart = [
              "${lib.getExe' pkgs.coreutils "sleep"} 4"
              "-${plymouth} quit --retain-splash"
            ];
          };
        };

        frogix-splash = {
          description = "Boot animation in the colours of the current theme";
          serviceConfig = {
            Type = "oneshot";
            Nice = 19;
            TimeoutStartSec = 60;
            StateDirectory = "frogix-splash";
            RuntimeDirectory = "frogix-splash";
            RuntimeDirectoryPreserve = true;
            # it reads a file that a normal user writes
            ProtectSystem = "strict";
            ProtectHome = true;
            PrivateNetwork = true;
            PrivateDevices = true;
            NoNewPrivileges = true;
            CapabilityBoundingSet = "";
            SystemCallFilter = "@system-service";
          };
          path = [ python ];
          # the copy in /run is the one for shutting down
          script = ''
            for dir in ${state} /run/frogix-splash; do
              rm -rf $dir/.new
              python3 ${./splash/splash.py} colour ${shapes} ${colours} $dir/.new
              rm -rf $dir/v1
              mv $dir/.new $dir/v1
            done
          '';
        };
      };
      paths.frogix-splash = {
        wantedBy = [ "multi-user.target" ];
        pathConfig.PathChanged = colours;
      };
    };
  };
}
