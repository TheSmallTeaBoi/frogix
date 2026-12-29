# Declarative state persistence for ephemeral (tmpfs / rollback) root
# filesystems via nix-community/impermanence.
#
# Opt-in (default = false): impermanence requires matching host disk/mount
# configuration (a persistent volume marked neededForBoot = true, plus an
# ephemeral root) and a declarative user password so /etc/shadow resets do
# not lock out login/sudo. Keep hardware/disk mounts strictly in hosts/<name>/.
{
  config,
  lib,
  ...
}:
let
  cfg = config.frogix.impermanence;
  user = config.frogix.user;
  userCfg = config.users.users.${user};
  hasDeclarativePassword =
    userCfg.hashedPasswordFile != null
    || userCfg.hashedPassword != null
    || userCfg.initialHashedPassword != null
    || userCfg.initialPassword != null;
  isTmpfsRoot = (config.fileSystems."/".fsType or null) == "tmpfs";

  # app caches that cost real work to regenerate. emacs is a home-manager area,
  # so its flag is read through the hm tree (`or false` keeps non-frogix/
  # standalone evals working); jerrito is a plain nixos program.
  doomEmacsEnabled = config.home-manager.users.${user}.frogix.emacs.enable or false;
  jerritoEnabled = config.programs.jerrito.enable or false;
  bailianCliEnabled = config.frogix."bailian-cli".enable or false;
in
{
  options.frogix.impermanence = {
    # deliberate break from the default-to-frogix.enable contract: enabling
    # impermanence requires a host-configured persistent mount (neededForBoot)
    # and a declarative user password; defaulting on would break non-impermanent
    # hosts and the VM.
    enable =
      lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = ''
          persist only declared system and user state under persistPath using
          nix-community/impermanence (NixOS bind mounts, not Home Manager
          symlinks). auto-persists state for enabled frogix/system services
          (including doom emacs's cache and jerrito's downloaded model store),
          redirects sops-nix's age key and sshd host keys into persistPath, and
          caps journald/coredump usage. host disk mounts (/, /persist, /nix) stay
          in hosts/<name>/
        '';
      }
      // {
        ui = {
          displayName = "Wipe on reboot";
          summary = "Keep only the files listed here";
          area = "Wipe on reboot";
          category = "System";
        };
      };

    persistPath =
      lib.mkOption {
        type = lib.types.str;
        default = "/persist";
        description = "mountpoint of the persistent filesystem (must have neededForBoot = true in the host's fileSystems)";
      }
      // {
        ui = {
          displayName = "Permanent disk";
          summary = "Mount point of the disk that survives";
          input = "dir";
        };
      };

    hideMounts =
      lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "pass x-gvfs-hide to bind mounts so file managers do not list every persisted path as a separate volume";
      }
      // {
        ui = {
          displayName = "Hide kept folders";
          summary = "Keep them out of file managers";
        };
      };

    persistLogs =
      lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "persist /var/log across reboots (journald is capped by journalMaxUse so logs cannot fill the persistent disk)";
      }
      // {
        ui = {
          displayName = "Keep logs";
          summary = "Logs survive a reboot";
        };
      };

    journalMaxUse =
      lib.mkOption {
        type = lib.types.str;
        default = "500M";
        description = "systemd-journald storage cap (SystemMaxUse when persistLogs is on, RuntimeMaxUse when off)";
      }
      // {
        ui = {
          displayName = "Log size limit";
          summary = "Disk space for system logs";
        };
      };

    coredumpMaxUse =
      lib.mkOption {
        type = lib.types.str;
        default = "500M";
        description = "systemd-coredump storage cap under /var/lib/systemd/coredump";
      }
      // {
        ui = {
          displayName = "Crash dump limit";
          summary = "Disk space for crash dumps";
        };
      };

    extraDirectories =
      lib.mkOption {
        type = lib.types.listOf (lib.types.either lib.types.str lib.types.attrs);
        default = [ ];
        description = "additional system directories to persist under persistPath (strings or impermanence directory attrsets)";
      }
      // {
        ui = {
          displayName = "Extra system folders";
          summary = "More system folders to keep";
          input = "dir";
        };
      };

    extraFiles =
      lib.mkOption {
        type = lib.types.listOf (lib.types.either lib.types.str lib.types.attrs);
        default = [ ];
        description = "additional system files to persist under persistPath (strings or impermanence file attrsets)";
      }
      // {
        ui = {
          displayName = "Extra system files";
          summary = "More system files to keep";
          input = "file";
        };
      };

    user = {
      directories =
        lib.mkOption {
          type = lib.types.listOf (lib.types.either lib.types.str lib.types.attrs);
          default = [ ];
          description = ''
            directories relative to frogix.user's home directory to persist via
            NixOS bind mounts (environment.persistence.<persistPath>.users.<user>)
            so apps doing atomic writes do not break
          '';
        }
        // {
          ui = {
            displayName = "Kept home folders";
            summary = "Folders in your home that survive";
          };
        };

      files =
        lib.mkOption {
          type = lib.types.listOf (lib.types.either lib.types.str lib.types.attrs);
          default = [ ];
          description = "files relative to frogix.user's home directory to persist via NixOS bind mounts";
        }
        // {
          ui = {
            displayName = "Kept home files";
            summary = "Files in your home that survive";
          };
        };
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = !isTmpfsRoot || !config.frogix.users.enable || hasDeclarativePassword;
        message = ''
          frogix.impermanence: root (/) is tmpfs, which wipes /etc/shadow on reboot,
          but ${user} has no declarative password configured. Set
          frogix.users.hashedPasswordSecret (or hashedPasswordFile) so login/sudo
          are not locked out after reboot.
        '';
      }
    ];

    # sops-nix runs during early activation before user bind mounts exist;
    # read the age key directly from persistent storage. priority 900 beats the
    # option default while still letting a host set an explicit path.
    frogix.sops.ageKeyFile = lib.mkIf config.frogix.sops.enable (
      lib.mkOverride 900 "${cfg.persistPath}/home/${user}/.config/sops/age/keys.txt"
    );

    # Point sshd host keys directly into persistPath instead of bind-mounting
    # /etc/ssh (which also holds NixOS-managed /etc/static/ssh/* symlinks) or
    # individual files (which would pre-create empty files before ssh-keygen).
    services.openssh.hostKeys = lib.mkIf config.services.openssh.enable (
      lib.mkDefault [
        {
          type = "rsa";
          bits = 4096;
          path = "${cfg.persistPath}/etc/ssh/ssh_host_rsa_key";
        }
        {
          type = "ed25519";
          path = "${cfg.persistPath}/etc/ssh/ssh_host_ed25519_key";
        }
        {
          type = "mldsa44-ed25519";
          path = "${cfg.persistPath}/etc/ssh/ssh_host_mldsa44_ed25519_key";
        }
      ]
    );

    # Cap journald and coredumps so neither /var/log nor /var/lib/systemd
    # (nor tmpfs RAM when persistLogs = false) grows without bound.
    services.journald.settings.Journal =
      if cfg.persistLogs then
        { SystemMaxUse = lib.mkDefault cfg.journalMaxUse; }
      else
        { RuntimeMaxUse = lib.mkDefault cfg.journalMaxUse; };

    systemd.coredump.settings.Coredump = {
      MaxUse = lib.mkDefault cfg.coredumpMaxUse;
    };

    environment.persistence.${cfg.persistPath} = {
      hideMounts = cfg.hideMounts;

      files = [
        "/etc/machine-id"
      ]
      # plocate's index lives in /var/cache, not /var/lib; without it vitrina's
      # launcher file search is dead until the first updatedb run past midnight.
      # NOTE: a FILE, not a directory — a directories entry here makes the
      # activation mkdir fail once updatedb has created the regular file.
      ++ lib.optional config.services.locate.enable "/var/cache/locatedb"
      ++ cfg.extraFiles;

      directories = [
        # Root's per-user nix fetcher cache. git-type flake inputs (e.g.
        # niri-nix on codeberg) are always fetched through ~/.cache/nix/gitv3,
        # never from the store — a tmpfs /root wipes it each reboot, forcing
        # `sudo nixos-rebuild` to refetch from the network and breaking
        # rebuilds entirely whenever an input forge is down. Users persist
        # their own via frogix.impermanence.user.directories (see ratholomew).
        "/root/.cache/nix"
        # NixOS UID/GID maps and declarative user tracking — critical so
        # dynamic system IDs never shift across reboots.
        "/var/lib/nixos"
        "/var/lib/systemd"
      ]
      ++ lib.optional cfg.persistLogs "/var/log"
      ++ lib.optional config.hardware.bluetooth.enable "/var/lib/bluetooth"
      ++ lib.optional config.networking.wireless.iwd.enable "/var/lib/iwd"
      ++ lib.optionals config.networking.networkmanager.enable [
        "/etc/NetworkManager/system-connections"
        "/var/lib/NetworkManager"
      ]
      ++ lib.optional config.services.tailscale.enable "/var/lib/tailscale"
      ++ lib.optional config.services.displayManager.sddm.enable "/var/lib/sddm"
      ++ lib.optional config.frogix.display.enable "/var/lib/frogix-login"
      ++ lib.optional config.frogix.splash.enable "/var/lib/frogix-splash"
      ++ lib.optional config.services.infract.enable "/var/lib/infract"
      ++ lib.optional config.services.mysql.enable "/var/lib/mysql"
      ++ lib.optional config.services.postgresql.enable "/var/lib/postgresql"
      ++ lib.optional config.services.navidrome.enable "/var/lib/navidrome"
      ++ lib.optionals config.services.romm.enable [
        "/var/lib/romm"
        "/var/lib/redis-romm"
      ]
      ++ lib.optional config.virtualisation.libvirtd.enable "/var/lib/libvirt"
      ++ lib.optional config.frogix."torbox-music-sync".enable "/var/lib/torbox-music-sync"
      ++ lib.optional (
        config.frogix.gaming.enable || config.services.logmein-hamachi.enable
      ) "/var/lib/logmein-hamachi"
      ++ cfg.extraDirectories;

      users.${user} = {
        directories =
          # doom's cache dir: emoji artwork (~7 MB re-downloaded on first use),
          # projectile's project list + frecency, recentf/savehist/saveplace and
          # undo-fu sessions. Regenerable, but not free, and a tmpfs root throws
          # it away every boot.
          lib.optional doomEmacsEnabled ".cache/doom"
          # Model Studio CLI OAuth session + config: losing this logs the
          # token-plan quota meter out of `bl` on every reboot.
          ++ lib.optional bailianCliEnabled ".bailian"
          # Perch CLI sign-in and session state.
          ++ lib.optional (config.frogix.perch.enable or false) ".perch"
          # jerrito downloads a 1.5 GB GGUF into <cache>/models; only the model
          # store is persisted. server.json/server.lock record a pid from the
          # previous boot, and a persisted lock makes the next start wait 240 s
          # for a server that can never come up (<15 min lock-age takeover).
          ++ lib.optional jerritoEnabled ".cache/jerrito/models"
          ++ cfg.user.directories;
        files = cfg.user.files;
      };
    };
  };
}
