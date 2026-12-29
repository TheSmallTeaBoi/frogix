{
  pkgs,
  lib,
  config,
  ...
}:
let
  cfg = config.frogix.services;
in
{
  options.frogix.services = {
    enable =
      lib.mkOption {
        type = lib.types.bool;
        default = config.frogix.enable;
        description = ''
          desktop service stack: navidrome, syncthing, pipewire, sunshine,
          tailscale, dbus, sshd, udev rules, gnome-keyring, fstrim,
          earlyoom, input-remapper, mysql
        '';
      }
      // {
        ui = {
          displayName = "Background services";
          summary = "Audio, sync, SSH, Tailscale and more";
          area = "Background services";
          category = "Network and services";
        };
      };
    navidrome = {
      musicFolder =
        lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          description = "navidrome library root (null = nixpkgs default)";
        }
        // {
          ui = {
            displayName = "Music server library";
            summary = "Folder Navidrome plays from";
            input = "dir";
          };
        };
      address =
        lib.mkOption {
          type = lib.types.str;
          default = "127.0.0.1";
          description = "navidrome listen address (0.0.0.0 exposes it to the network)";
        }
        // {
          ui = {
            displayName = "Music server address";
            summary = "0.0.0.0 shares it on the network";
          };
        };
    };
    syncthing = {
      dataDir =
        lib.mkOption {
          type = lib.types.str;
          default = "/home/${config.frogix.user}/Documents";
          description = "syncthing default sync dir";
        }
        // {
          ui = {
            displayName = "Syncthing default folder";
            summary = "Where new shares land";
            input = "dir";
          };
        };
      configDir =
        lib.mkOption {
          type = lib.types.str;
          default = "/home/${config.frogix.user}/.config/syncthing";
          description = "syncthing config dir";
        }
        // {
          ui = {
            displayName = "Syncthing settings folder";
            summary = "Where Syncthing keeps its config";
            input = "dir";
          };
        };
      devices =
        lib.mkOption {
          type = lib.types.attrsOf lib.types.str;
          default = { };
          description = "syncthing device name -> device id";
        }
        // {
          ui = {
            displayName = "Syncthing devices";
            summary = "name = device ID";
          };
        };
      folders =
        lib.mkOption {
          type = lib.types.attrsOf lib.types.str;
          default = { };
          description = "syncthing folder label -> path";
        }
        // {
          ui = {
            displayName = "Syncthing folders";
            summary = "name = path";
          };
        };
    };
  };

  config = lib.mkIf cfg.enable {
    # navidrome reads its environment from the sops secret `navidrome_env`.
    # without sops there is no secret file to point at, so say so instead of
    # dying on a missing option attribute.
    assertions = [
      {
        assertion = config.frogix.sops.enable;
        message = "frogix.services: navidrome takes its environment from the sops secret `navidrome_env`, so frogix.sops has to be on (services / romm / sops travel together).";
      }
    ];

    # rtkit is optional but recommended
    security.rtkit.enable = true;
    security.polkit.enablePkexecWrapper = true;
    systemd.services.navidrome = {
      # Otherwise it starts before the music library gets mounted
      after = lib.optional (config.fileSystems ? "/storage") "storage.mount";
      requires = lib.optional (config.fileSystems ? "/storage") "storage.mount";
      serviceConfig = {
        PrivateUsers = lib.mkForce false;
        RootDirectory = lib.mkForce "";
        ProtectHome = lib.mkForce "read-only";
      }
      // lib.optionalAttrs config.frogix.sops.enable {
        EnvironmentFile = config.sops.secrets.navidrome_env.path;
      };
    };

    systemd.oomd.enable = false;

    # Niri exposes zwlr_screencopy_manager_v1 natively; passing capture=wlr on
    # the CLI stops Sunshine's startup probe from hitting xdg-desktop-portal's
    # RemoteDesktop/ScreenCast backend and popping up a "Share Screen" dialog on
    # every login, while keeping ~/.config/sunshine/sunshine.conf writable for
    # the Web UI (unlike services.sunshine.settings, which passes a store conf).
    systemd.user.services.sunshine.serviceConfig.ExecStart =
      lib.mkIf
        (
          config.frogix.display.enable
          && config.services.sunshine.applications.apps == [ ]
          && builtins.length (builtins.attrNames config.services.sunshine.settings) <= 1
        )
        (
          lib.mkForce (
            let
              sunshineBin =
                if config.services.sunshine.capSysAdmin then
                  "${config.security.wrapperDir}/sunshine"
                else
                  lib.getExe config.services.sunshine.package;
            in
            ''"${sunshineBin}" capture=wlr''
          )
        );

    security.pam.services.sddm.enableGnomeKeyring = true;
    security.pam.services.login.enableGnomeKeyring = true;
    # unlocking hyprlock also unlocks the login keyring, in case it was locked
    # or the session started without a password
    security.pam.services.hyprlock = {
      enableGnomeKeyring = true;
    };

    services = {
      # whole-filesystem filename index (plocate), refreshed daily. The default
      # prunes already skip pseudo-filesystems, /nix/store, /tmp, /var/cache and
      # VCS/cache dirs; add common tool caches. `pruneFS` matches the mount type
      # exactly, so `fuse` does not catch /storage (fuse.mergerfs) — it is indexed.
      locate = {
        enable = true;
        interval = "daily";
        pruneNames = [
          ".bzr"
          ".cache"
          ".cargo"
          ".git"
          ".hg"
          ".npm"
          ".rustup"
          ".svn"
          "node_modules"
        ];
      };

      infract = {
        enable = true;
        environment = {
          INFRACT_CONVERTER = "SINPUT";
        };
      };

      udev.extraRules =
        # Udev
        ''
          # Allows Sunshine to access /dev/uinput and /dev/uhid
          KERNEL=="uinput", SUBSYSTEM=="misc", OPTIONS+="static_node=uinput", TAG+="uaccess"
          KERNEL=="uhid", TAG+="uaccess"

          # Joypads
          KERNEL=="hidraw*", ATTRS{name}=="Sunshine PS5 (virtual) pad", MODE="0660", TAG+="uaccess"
          SUBSYSTEMS=="input", ATTRS{name}=="Sunshine X-Box One (virtual) pad", MODE="0660", TAG+="uaccess"
          SUBSYSTEMS=="input", ATTRS{name}=="Sunshine gamepad (virtual) motion sensors", MODE="0660", TAG+="uaccess"
          SUBSYSTEMS=="input", ATTRS{name}=="Sunshine Nintendo (virtual) pad", MODE="0660", TAG+="uaccess"

          # Chirp (CH340 / PL2303 USB-serial adapters)
          SUBSYSTEM=="tty", ATTRS{idVendor}=="1a86", ATTRS{idProduct}=="7523", MODE="0660", TAG+="uaccess"
          SUBSYSTEM=="tty", ATTRS{idVendor}=="067b", ATTRS{idProduct}=="2303", MODE="0660", TAG+="uaccess"

          # Alpakka controller
          SUBSYSTEMS=="usb", ATTRS{idVendor}=="045e", MODE="0660", SYMLINK+="webusb", TAG+="uaccess"
          SUBSYSTEMS=="usb", ATTRS{idVendor}=="0170", MODE="0660", SYMLINK+="webusb", TAG+="uaccess"
        '';

      # Does anyone know how to only apply this to SSDs?
      fstrim.enable = true;

      mysql = {
        enable = true;
        package = pkgs.mariadb;
      };

      tailscale.enable = true;

      sunshine = {
        enable = true;
        # Start with the graphical session; it never gets socket-activated
        autoStart = true;
        package =
          if config.frogix.nvidia.enable then
            pkgs.sunshine.override { cudaSupport = true; }
          else
            pkgs.sunshine;
      };

      input-remapper.enable = true; # its app needs the pkexec above

      navidrome = {
        enable = true;
        settings = {
          Address = cfg.navidrome.address;
        }
        // lib.optionalAttrs (cfg.navidrome.musicFolder != null) {
          MusicFolder = cfg.navidrome.musicFolder;
        };
      };

      gnome.gnome-keyring.enable = true;

      dbus = {
        enable = true;
        implementation = "broker";
      };

      # Enable sound.
      pipewire = {
        enable = true;
        alsa.enable = true;
        alsa.support32Bit = true;
        pulse.enable = true;
        # jack.enable is deprecated (global LD_LIBRARY_PATH impurity); JACK apps
        # should run through the pw-jack wrapper from pipewire.jack instead.

        # Emotiva Little Ego+ (usb-20ee:0020): 44.1..384 kHz, S32_LE/DSD.
        # Quantum 64 measured stable 2026-11-13 (DAC hw period 32 @48k, 16 at
        # force-quantum 32, zero kernel usb-audio errors). Bump to 128/256 if
        # xruns crackle — this is the one latency knob.
        # Graph pinned at 96k (2026-11-13): vesktop holds a resident 48k output
        # stream that vetoes auto rate-switching while active, so the DAC sat at
        # 48k whenever discord ran. Pinned 96k = DAC always 24-bit/96k; 48k
        # sources resample at exact 2.0 ratio (quality 14). allowed-rates still
        # lets a 176.4/192k stream re-clock the graph when no 48k anchor is up.
        extraConfig = {
          pipewire."92-hires-clock" = {
            "context.properties" = {
              "default.clock.rate" = 96000;
              "default.clock.allowed-rates" = [
                44100
                48000
                88200
                96000
                176400
                192000
                352800
                384000
              ];
              "default.clock.quantum" = 64;
              "default.clock.max-quantum" = 2048;
              "default.clock.min-quantum" = 32;
              "resample.quality" = 14;
            };
          };
          pipewire-pulse."92-pulse-f32" = {
            "pulse.properties" = {
              "pulse.default.format" = "F32";
              "pulse.default.rate" = 48000;
            };
          };
        };

        wireplumber.extraConfig."92-emotiva-s32le" = {
          "monitor.alsa.rules" = [
            {
              matches = [
                { "node.name" = "~alsa_output\\.usb-Emotiva.*"; }
              ];
              actions.update-props = {
                "audio.format" = "S32_LE";
              };
            }
          ];
        };
      };

      # Enable the OpenSSH daemon.
      openssh.enable = true;

      earlyoom = {
        enable = true;
        extraArgs = [
          "--avoid"
          "^(niri|sshd|pipewire|dbus-broker|systemd)$"
        ];
      };

      # Syncthing
      syncthing = {
        enable = false;
        user = config.frogix.user;
        dataDir = cfg.syncthing.dataDir;
        configDir = cfg.syncthing.configDir;
        overrideDevices = false;
        overrideFolders = false;
        settings = {
          devices = builtins.mapAttrs (name: id: { inherit id; }) cfg.syncthing.devices;
          folders =
            lib.optionalAttrs (cfg.syncthing.folders ? "Obsidian") {
              "Obsidian" = {
                path = cfg.syncthing.folders."Obsidian";
                devices = [ "Phone" ];
                ignorePerms = false; # By default, Syncthing doesn't sync file permissions. This line enables it for this folder.
              };
            }
            // lib.optionalAttrs (cfg.syncthing.folders ? "Org") {
              "Org" = {
                path = cfg.syncthing.folders."Org";
                devices = [ "Phone" ];
                ignorePerms = false; # By default, Syncthing doesn't sync file permissions. This line enables it for this folder.
              };
            }
            // lib.optionalAttrs (cfg.syncthing.folders ? "z7ezp-ya3ym") {
              "z7ezp-ya3ym" = {
                path = cfg.syncthing.folders."z7ezp-ya3ym";
                devices = [ "JTB" ];
                ignorePerms = false; # By default, Syncthing doesn't sync file permissions. This line enables it for this folder.
              };
            }
            // lib.optionalAttrs (cfg.syncthing.folders ? "wargame-lore") {
              "wargame-lore" = {
                path = cfg.syncthing.folders."wargame-lore";
                devices = [ "Jin's Phone" ];
                ignorePerms = false; # By default, Syncthing doesn't sync file permissions. This line enables it for this folder.
              };
            };
        };
      };
    };
  };
}
