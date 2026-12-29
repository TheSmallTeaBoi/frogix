{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.frogix.core;
in
{
  options.frogix.core = {
    enable =
      lib.mkOption {
        type = lib.types.bool;
        default = config.frogix.enable;
        description = ''
          desktop machine defaults: timezone, zram, fonts, qt, peripheral
          hardware (uinput/bluetooth/opentabletdriver), and the hm-backup-sweep
          that clears stale home-manager .back files before activation so
          app-rewritten configs can't wedge the switch
        '';
      }
      // {
        ui = {
          displayName = "Desktop basics";
          summary = "Time zone, fonts, zram and hardware support";
          area = "Basics";
          category = "System";
        };
      };
    timeZone =
      lib.mkOption {
        type = lib.types.str;
        default = "UTC";
        description = "system timezone";
      }
      // {
        ui = {
          displayName = "Time zone";
          summary = "For example Europe/Madrid";
          input = "timezone";
        };
      };
    zram = {
      memoryPercent =
        lib.mkOption {
          type = lib.types.int;
          default = 50;
          description = "zram swap size as percent of RAM";
        }
        // {
          ui = {
            displayName = "Compressed swap size";
            summary = "Percent of RAM";
            unit = "%";
          };
        };
      algorithm =
        lib.mkOption {
          type = lib.types.str;
          default = "zstd";
          description = "zram compression algorithm";
        }
        // {
          ui = {
            displayName = "Compression method";
            summary = "How compressed swap packs memory";
          };
        };
    };
    fonts =
      lib.mkOption {
        type = lib.types.listOf lib.types.package;
        default = with pkgs; [
          noto-fonts
          noto-fonts-color-emoji
        ];
        description = "extra system font packages (the rice's Maple Mono NF ships regardless — kitty/vitrina/emacs/qt hard-code it)";
      }
      // {
        ui = {
          displayName = "Extra fonts";
          summary = "Font packages for the whole system";
        };
      };
    iconPackages =
      lib.mkOption {
        type = lib.types.listOf lib.types.package;
        default = [ ];
        description = "icon theme packages installed system-wide";
      }
      // {
        ui = {
          displayName = "Icon themes";
          summary = "Icon theme packages to install";
        };
      };
    java.enable =
      lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "programs.java for the desktop";
      }
      // {
        ui = {
          displayName = "Java";
          summary = "Install Java for desktop programs";
        };
      };
  };

  config = lib.mkIf cfg.enable {
    time.timeZone = lib.mkDefault cfg.timeZone;

    # I love zram.
    zramSwap = {
      enable = true;
      memoryPercent = cfg.zram.memoryPercent;
      algorithm = cfg.zram.algorithm;
    };

    programs.java.enable = cfg.java.enable;

    fonts.packages = cfg.fonts ++ [
      # the rice font — every consumer (kitty, vitrina, emacs/doom, hyprlock,
      # qt5/6ct) hard-codes "Maple Mono NF", so it must exist on every host
      pkgs.maple-mono.NF
      # and frogix.look's interface font, for the same reason
      (pkgs.google-fonts.override { fonts = [ "Nunito" ]; })
    ];

    qt.enable = true;

    environment.systemPackages = cfg.iconPackages;

    hardware.uinput.enable = true;
    hardware.bluetooth.enable = true;
    hardware.opentabletdriver.enable = true;

    # home-manager refuses to activate when a *.backupFileExtension backup from
    # a previous activation already exists and an app has rewritten the live
    # file since (vesktop settings, qutebrowser quickmarks, mimeapps, ...).
    # sweep the stale backups right before the HM unit runs so activation can
    # always take a fresh one. apps keep rewriting; HM keeps deploying; nobody
    # wedges.
    systemd.services."hm-backup-sweep" = {
      description = "clear stale home-manager *.back files before activation";
      before = [ "home-manager-${config.frogix.user}.service" ];
      wantedBy = [ "home-manager-${config.frogix.user}.service" ];
      serviceConfig = {
        Type = "oneshot";
        User = config.frogix.user;
        ExecStart = lib.getExe (
          pkgs.writeShellApplication {
            name = "hm-backup-sweep";
            runtimeInputs = with pkgs; [ findutils ];
            text = ''
              [ -d "$HOME/.config" ] || exit 0
              find "$HOME/.config" -maxdepth 3 -name '*.back' -type f -delete
            '';
          }
        );
        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectKernelTunables = true;
        RestrictNamespaces = true;
        LockPersonality = true;
      };
    };
  };
}
