{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:
let
  cfg = config.frogix.packages;

  # a pack follows the master switch unless it is toggled itself
  pack =
    description:
    lib.mkOption {
      type = lib.types.bool;
      default = cfg.enable;
      inherit description;
    };
in
{
  options.frogix.packages = {
    enable =
      lib.mkOption {
        type = lib.types.bool;
        default = config.frogix.enable;
        description = "the frogix package sets (packs below follow this master switch)";
      }
      // {
        ui = {
          displayName = "App bundles";
          summary = "Master switch for the bundles";
          area = "App bundles";
          category = "Apps";
        };
      };

    terminal = pack "core CLI tools (fetch, browse, clipboard, av wrangling, compression)" // {
      ui = {
        displayName = "Terminal tools";
        summary = "Fetch, browse, clipboard, compression";
      };
    };
    rice = pack "ricing CLI (pywal)" // {
      ui = {
        displayName = "Theming tools";
        summary = "pywal on the command line";
      };
    };
    coding = pack "dev tooling (nix-alien, devenv, claude code, codex, secret/keyring CLIs)" // {
      ui = {
        displayName = "Developer tools";
        summary = "Coding agents, devenv, keyring tools";
      };
    };
    keyboard = pack "QMK firmware tooling (the Vial GUI lives in frogix.vial)" // {
      ui = {
        displayName = "Keyboard firmware";
        summary = "QMK tooling";
      };
    };
    gui = pack "personal GUI apps (obsidian, calibre, warpinator, obs, pandoc)" // {
      ui = {
        displayName = "Desktop apps";
        summary = "Obsidian, Calibre, OBS and more";
      };
    };
    music = pack "music listening/library tools (production plugins live in frogix.musicMaking)" // {
      ui = {
        displayName = "Music apps";
        summary = "Player and library tools";
      };
    };
    musicPlayer = lib.mkOption {
      type = lib.types.submodule {
        options = {
          package =
            lib.mkOption {
              type = lib.types.package;
              default = pkgs.feishin;
              defaultText = lib.literalExpression "pkgs.feishin";
              description = "the player package the music pack installs";
            }
            // {
              ui = {
                displayName = "Player package";
                summary = "The music player to install";
              };
            };
          command =
            lib.mkOption {
              type = lib.types.str;
              default = "feishin";
              description = "executable niri spawns on Mod+L (a bare name resolves against the installed package)";
            }
            // {
              ui = {
                displayName = "Player command";
                summary = "What Mod+L starts";
              };
            };
          appId =
            lib.mkOption {
              type = lib.types.str;
              default = "feishin";
              description = "Wayland app-id niri matches to float the player window";
            }
            // {
              ui = {
                displayName = "Player window id";
                summary = "Used to float the player window";
              };
            };
        };
      };
      default = { };
      description = ''
        which music player the music pack installs and niri launches on
        Mod+L; switch it per host (package, launch command, and window app-id)
      '';
    };
    piracy = pack "aria2 + stremio :)" // {
      ui = {
        displayName = "Downloading tools";
        summary = "aria2 and Stremio";
      };
    };
  };

  config = lib.mkMerge [
    (lib.mkIf cfg.enable {
      nixpkgs.config.allowUnfree = true;
    })

    (lib.mkIf cfg.terminal {
      environment.systemPackages = with pkgs; [
        clipse
        wl-clipboard
        wtype
        fzf
        ripgrep
        # neofetch # They deprecated my boy
        fastfetch
        wget
        git
        pulsemixer
        bottom
        eza
        micro
        file
        ranger # Mostly for qutebrowser to be honest.
        yt-dlp
        rclone
        ffmpeg
        brightnessctl
        playerctl
        picotts
        bubblewrap
        mp3val
        flac
        gh

        # compressed stuff
        unar
        p7zip

        # Misc
        btrfs-progs # btrfs my beloved
      ];
    })

    (lib.mkIf cfg.rice {
      environment.systemPackages = with pkgs; [
        pywal16
        psmisc
      ];
    })

    (lib.mkIf cfg.coding {
      environment.systemPackages = with pkgs; [
        inputs.nix-alien.packages.${pkgs.stdenv.hostPlatform.system}.nix-alien

        devenv
        # from llm-agents.nix: nixpkgs lags new Claude Code releases (and the
        # models they unlock) by days to weeks
        inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.claude-code
        # same reason: llm-agents.nix tracks codex releases daily
        inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.codex
        gnome-keyring
        sops
      ];
      # prebuilt llm-agents.nix outputs (claude-code above)
      nix.settings.extra-substituters = [ "https://cache.numtide.com" ];
      nix.settings.extra-trusted-public-keys = [
        "niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g="
      ];
    })

    (lib.mkIf cfg.keyboard {
      environment.systemPackages = with pkgs; [
        qmk
      ];
      services.udev.packages = [ pkgs.qmk-udev-rules ];
    })

    (lib.mkIf cfg.gui {
      environment.systemPackages = with pkgs; [
        obsidian # Moving to org, keeping it for older notes, just for some time.
        pandoc
        warpinator
        appimage-run
        calibre

        # Art?
        obs-studio
      ];
    })

    (lib.mkIf cfg.music {
      environment.systemPackages = with pkgs; [
        nicotine-plus
        picard
        mpv
        beets
        cfg.musicPlayer.package
      ];
    })

    (lib.mkIf cfg.piracy {
      environment.systemPackages = with pkgs; [
        # Piracy stuff :)
        aria2
        stremio-linux-shell

      ];
    })
  ];
}
