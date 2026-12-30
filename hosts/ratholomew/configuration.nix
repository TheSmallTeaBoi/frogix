{
  inputs,
  lib,
  pkgs,
  ...
}:
{
  imports = [
    # Include the results of the hardware scan.
    ./hardware-configuration.nix
  ];

  # Full shell access. Approvals come to me: the automatic reviewer is a second
  # model whose requests likely draw on the same Codex plan limits.
  environment.etc."codex/config.toml".text = ''
    sandbox_mode = "danger-full-access"
    approval_policy = "on-request"
    approvals_reviewer = "user"
  '';

  nixpkgs.hostPlatform = "x86_64-linux";
  networking.hostName = "ratholomew"; # Define your hostname.
  system.stateVersion = "23.11"; # Did you read the comment?

  # Impermanent tmpfs root on top of the existing ext4 SSD partition.
  # /dev/disk/by-label/nixos already has /nix, /var/lib, /etc and /home/theo
  # at its top level, so mounting it at /persist and bind-mounting /persist/nix
  # to /nix needs no file migration and lets earlier systemd-boot generations
  # roll back cleanly to the old non-impermanent ext4 root.
  fileSystems."/" = lib.mkForce {
    device = "none";
    fsType = "tmpfs";
    options = [
      "defaults"
      "size=8G"
      "mode=755"
    ];
  };

  fileSystems."/persist" = {
    device = "/dev/disk/by-label/nixos";
    fsType = "ext4";
    neededForBoot = true;
    options = [ "noatime" ];
  };

  fileSystems."/nix" = {
    device = "/persist/nix";
    fsType = "none";
    neededForBoot = true;
    depends = [ "/persist" ];
    options = [ "bind" ];
  };

  # Mount /boot on demand so FAT32 fsck/mount never blocks local-fs.target,
  # and unmount when idle so power loss cannot dirty the EFI partition.
  fileSystems."/boot".options = lib.mkAfter [
    "noauto"
    "x-systemd.automount"
    "x-systemd.idle-timeout=60"
  ];

  # Cache directory listings and statfs across the three spinning HDDs.
  fileSystems."/storage".options = lib.mkAfter [
    "cache.readdir=true"
    "cache.statfs=60"
  ];

  # RTX 2060's unused USB-C Type-C controller times out on I2C (-110) every
  # boot, stalling device probing; blacklist its drivers.
  boot.blacklistedKernelModules = [
    "ucsi_ccg"
    "i2c_nvidia_gpu"
  ];

  # On amd-pstate-epp (Ryzen 5 5600G), "powersave" does not throttle clocks —
  # it lets the SMU scale frequency dynamically,
  # dropping idle power/heat while boosting to full turbo under load.
  # mkForce beats musnix's modules/base.nix default ("performance").
  powerManagement.cpuFreqGovernor = lib.mkForce "powersave";

  programs.firefox.enable = true;

  # the frogix module suite. module defaults are universal; this block is
  # where ratholomew differs from them.
  frogix = {
    enable = true;
    user = "theo";

    core = {
      timeZone = "America/Buenos_Aires";
      fonts = with pkgs; [
        # maple-mono.NF ships with core (rice font) — only extra fonts go here

        noto-fonts
        noto-fonts-lgc-plus
        google-fonts
      ];
      iconPackages = with pkgs; [
        numix-icon-theme-circle
        colloid-icon-theme
      ];
      java.enable = true;
    };

    nix = {
      caches."https://cache.nixos-cuda.org" =
        "cache.nixos-cuda.org:74DUi4Ye579gUqzH4ziL9IyiJBlDpMRn9MBN8oNan9M=";
      permittedInsecurePackages = [
        "qutebrowser-3.7.0"
      ];
      # was false (docs slow generations) — jerrito needs man pages + `man -k` (mandb)
      documentation = true;
    };

    networkd = {
      interfaces = [ "enp38s0" ];
      firewall = false;
    };

    # the editor/browser env vars are machine choices (the module leaves them
    # unset by default): this host runs emacs + qutebrowser
    shell = {
      editor = "emacsclient -c";
      browser = "qutebrowser";
    };

    pi.enable = true;
    "bailian-cli".enable = true;
    perch.enable = true;
    "computer-use-linux".enable = true;

    services = {
      navidrome.musicFolder = "/storage/Music/";
      navidrome.address = "0.0.0.0";
      syncthing.devices = {
        Phone = "WCFUTSH-VU6QZOM-SJEHLLF-OFRDX3T-PWPHBX6-XNRV3VZ-AQZWC6X-36A5OAV";
        JTB = "MHKUJWR-YK2YZ2X-2C6AJRB-HEG6YBJ-FTL6PEA-ZGDLMOF-NL43P2P-6RDXKAY";
        "Jin's Phone" = "JHQQYZL-7WPU4G4-2XAPPAP-273XKST-DFG463C-4IWV6WH-BN6Y7VO-2XJ7VAW";
        Manage = "LK5X5SY-RRTT6BP-MSDUACH-YX24N6H-4QRXMZC-WWTB7TF-7VPISRE-AY45UAH";
      };
      syncthing.folders = {
        Obsidian = "/storage/Personal/obsidian";
        Org = "/storage/Personal/Org";
        "z7ezp-ya3ym" = "/storage/musik/02 Projects/collab/";
        "wargame-lore" = "/storage/Personal/wargame/";
      };
    };

    romm = {
      libraryDir = "/storage/Roms";
      biosDir = "/storage/Bios";
      resourcesDir = "/storage/RommResources/resources";
      useTosec = true;
    };

    torbox.enable = true;
    "torbox-music-sync".enable = true;
    "torbox-music-sync".musicDir = "/storage/Music";

    # Populate /etc/shadow declaratively from sops so tmpfs root reboots never
    # lock out login/sudo (key: user_password_hash in modules/system/secrets/secrets.yaml).
    users.hashedPasswordSecret = "user_password_hash";

    impermanence = {
      enable = true;
      persistLogs = true;

      user = {
        directories = [
          ".barony"
          ".browser"
          # Nix's per-user fetcher/evaluation caches (flake input metadata,
          # locked-input lookups and eval results). /nix itself is already
          # persistent, so this keeps the metadata cache warm across tmpfs-root
          # reboots without persisting the whole home cache.
          ".cache/nix"
          # HTTP cache: on the tmpfs root it used RAM and every reboot started
          # cold. Size is capped by content.cache.size below.
          ".cache/qutebrowser"
          ".claude"
          # Claude Code's data directory: auth credentials, per-project
          # history/sessions, settings, todos. Wiping it on reboot logs you
          # out of claude and loses session state; the onboarding config in
          # ~/.claude.json is persisted separately in user.files.
          ".codex" # Codex CLI login, sessions, history and memories
          ".config"
          ".gemini"
          {
            directory = ".gnupg";
            mode = "0700";
          }
          ".herdr" # herdr's worktree checkouts (~/.herdr/worktrees, the default
          # worktree directory) and CLI self-update state; uncommitted agent work
          # lives there, so a tmpfs root would destroy it on every reboot
          ".local/share/7DaysToDie"
          ".local/share/Beam Eye Tracker"
          ".local/share/BeamNG"
          ".local/share/Cemu"
          ".local/share/LookPilot"
          ".local/share/PrismLauncher"
          ".local/share/Steam"
          ".local/share/Valve Corporation"
          ".local/share/aspyr-media"
          ".local/share/automodpack"
          ".local/share/azahar-emu"
          ".local/share/binding of isaac rebirth"
          ".local/share/com.nesbox.tic"
          ".local/share/direnv"
          ".local/share/dolphin-emu"
          ".local/share/easyeffects"
          ".local/share/eden"
          ".local/share/fish"
          {
            directory = ".local/share/keyrings";
            mode = "0700";
          }
          ".local/share/net.lutris.Lutris"
          ".local/share/nicotine"
          ".local/share/qutebrowser"
          ".local/share/reshade"
          ".local/share/umu"
          ".local/share/xodus-nexus"
          ".local/share/yuzu"
          ".local/share/zoxide"
          ".local/state/Beyond All Reason"
          ".local/state/beammp"
          ".local/state/herdr-core" # herdr daemon state (the app config is
          # under the persisted .config/herdr-app)
          ".local/state/lazygit"
          ".local/state/theotown"
          ".local/state/wireplumber"
          ".parsec"
          ".parsec-persistent"
          ".pi"
          {
            directory = ".ssh";
            mode = "0700";
          }
          ".steam"
          ".wine"
          "Flashpoint"
          "frogix"
        ];

        files = [
          ".claude.json"
          # .git-credentials deliberately NOT persisted: the credential helper's
          # file locking fails with EBUSY through the /persist bind mount, so
          # git cannot write through it anyway. If a push re-asks for a
          # password after a reboot, re-enter it once for this boot.
        ];
      };
    };
  };

  # host service choices — plain NixOS options, deliberately NOT frogix.*
  # toggles (services with no frogix-specific value are enabled directly;
  # see docs/architecture.md "module contract")
  # host service choices — plain NixOS options, deliberately NOT frogix.*
  # toggles (services with no frogix-specific value are enabled directly;
  # see docs/architecture.md "module contract")
  programs.droidcam.enable = true;
  programs.dconf.enable = true;
  programs.virt-manager.enable = true;
  users.groups.libvirtd.members = [ "theo" ];
  virtualisation.libvirtd = {
    enable = true;
    # x86_64 VMs only — drops ~600 MiB of non-x86 QEMU target emulators
    qemu.package = pkgs.qemu_kvm;
  };
  virtualisation.spiceUSBRedirection.enable = true;

  programs.nano.enable = false;

  programs.jerrito.enable = true;

  # herdr desktop GUI + its core daemon backend (nixpkgs), and the
  # Antigravity CLI from llm-agents.nix, which tracks releases daily
  environment.systemPackages = [
    pkgs.herdr-desktop
    pkgs.herdr
    pkgs.herdr-core
    inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.antigravity-cli
  ];
  environment.sessionVariables.AGY_CLI_AUTO_COMPACT_OVERRIDE = "300k";

  home-manager.users.theo = {
    frogix.home.stateVersion = "23.11";

    # freebuff CLI (FHS-wrapped; upstream freebuff is not in nixpkgs)
    home.packages = [ inputs.freebuff.packages.${pkgs.stdenv.hostPlatform.system}.default ];
    # cordoba: drives the auto appearance and night light schedules
    frogix.daylight = {
      latitude = -31.42;
      longitude = -64.18;
    };
    frogix.screens = {
      main = "DP-4";
      left = "HDMI-A-1";
      right = "HDMI-A-3";

      # logical (post-transform) widths; niri.nix computes the x offsets in
      # left -> main -> right order
      autoLayout.widths = {
        left = 768; # 1366x768 rotated 270
        main = 1920; # 1920x1080
        right = 1366; # 1366x768
      };

      outputs = [
        {
          _args = [ "DP-4" ];
          mode = "1920x1080@180";
          scale = 1.0;
          focus-at-startup = { };
          # variable-refresh-rate = { };
        }
        {
          _args = [ "HDMI-A-1" ];
          mode = "1366x768@59.79";
          scale = 1.0;
          position._props.y = -50; # taller than main: poke above the top edge
          transform = "270";

          # Niri works like shit with vertical screens 🥀
          layout = {
            default-column-width.proportion = 1.0;
            preset-column-widths.proportion = 1.0;
            always-center-single-column = { };
          };
        }
        {
          _args = [ "HDMI-A-3" ];
          mode = "1366x768@59.79";
          scale = 1.0;
          position._props.y = 312; # ride the bottom edge
        }
      ];
    };

    # HDMI-A-3 cannot be DPMS-blanked (it comes back in the wrong mode), so
    # leave it powered on; hyprlock's black background covers it at idle.
    frogix.niri.keepOnOutputs = [ "HDMI-A-3" ];

    frogix.wallpapersDir = "/storage/Walls";
    # frogix comes from here, so nobody else updates flake.lock
    frogix.updateNotifier.updatePackages = true;
    frogix.pywal = {
      darkBackend = "frogix";
      lightBackend = "frogix";
    };
    frogix.audio.mixerElement = "Emotiva Little Ego";
    frogix.beets.libraryDir = "/storage/Music/";
    frogix.beets.convertDest = "/storage/music-lossier/";
    # host service choices, hm side (not frogix.* toggles):
    services.easyeffects = {
      enable = true;
      preset = "Voice Moondrop";
    };
    programs.lazygit.enable = true;
    programs.zoxide = {
      enable = true;
      options = [ "--cmd cd" ];
    };
    frogix.git.email = "theoiturri@tutanota.com";
    frogix.git.name = "TheSmallTeaBoi";
    frogix.iamb.matrixId = "@thesmallteaboi:matrix.org";
    frogix.sunshine.output = "DP-3";
    frogix.emacs.orgDirectory = "/storage/Personal/Org/";

    frogix.qutebrowser.scrollFactor = 2.0;
    frogix.qutebrowser.hardwareVideo = {
      enable = true;
      blockAv1 = true; # the RTX 2060 has no AV1 decoder
    };
    programs.qutebrowser.settings.content.cache.size = 1024 * 1024 * 1024; # 1 GiB, on the SSD

    programs.qutebrowser.quickmarks = {
      # Social
      whatsapp = "https://web.whatsapp.com/";
      element = "https://app.element.io";
      telegram = "https://web.telegram.org";
      reddit = "https://reddit.com";

      # Entertainment
      youtube = "https://youtube.com";
      ytm = "https://music.youtube.com";
      twitch = "https://twitch.tv";
      netflix = "https://netflix.com";

      # Piracy & media
      torbox = "https://torbox.app";
      archive = "https://archive.org";
      annas = "https://shadowlibraries.github.io/DirectDownloads/AnnasArchive";
      fmhy = "https://fmhy.net";
      bunkr = "https://balbums.st";

      # Development
      github = "https://github.com";
      gitlab = "https://gitlab.com";

      # AI
      aistudio = "https://aistudio.google.com";
      claude = "https://claude.ai";
      chatgpt = "https://chatgpt.com";
      deepseek = "https://chat.deepseek.com";

      # Productivity
      gmail = "https://mail.google.com";
      drive = "https://drive.google.com";
      translate = "https://translate.google.com";
      linguee = "https://www.linguee.com";

      # Others
      marketplace = "https://www.facebook.com/marketplace";
    };
    frogix.vitrina.workspaceIcons = [
      {
        icon = "";
        apps = [
          "steam_app_*"
          "gamescope"
          "*.exe"
        ];
      }
      {
        icon = "";
        apps = [
          "emacs"
          "code"
          "codium"
          "dev.zed.Zed"
          "jetbrains-*"
          "title:nvim"
          "herdr-app"
        ];
      }
      {
        icon = "";
        apps = [
          "vesktop"
          "discord"
          "org.telegram.desktop"
          "signal"
          "Element"
          "title:iamb"
        ];
      }
      {
        icon = "";
        apps = [
          "mpv"
          "vlc"
          "com.stremio.stremio"
        ];
      }
      {
        icon = "";
        apps = [
          "feishin"
          "spotify"
        ];
      }
      {
        icon = "";
        apps = [
          "thunderbird"
          "org.gnome.Geary"
        ];
      }
      {
        icon = "";
        apps = [
          "obsidian"
          "org.pwmt.zathura"
          "org.gnome.Evince"
          "libreoffice-*"
          "calibre-*"
        ];
      }
      {
        icon = "";
        apps = [
          "org.gnome.Loupe"
          "gimp"
          "org.kde.krita"
          "org.inkscape.Inkscape"
        ];
      }
      {
        icon = "󰖟";
        apps = [
          "org.qutebrowser.qutebrowser"
          "qute"
          "firefox"
          "chromium*"
          "google-chrome"
          "librewolf"
          "zen*"
        ];
      }
      {
        icon = "";
        apps = [
          "kitty"
          "foot"
          "Alacritty"
          "com.mitchellh.ghostty"
          "org.wezfurlong.wezterm"
        ];
      }
      {
        icon = "";
        apps = [
          "nemo"
          "org.gnome.Nautilus"
          "thunar"
        ];
      }
    ];
    frogix.look.density = "compact";
  };
}
