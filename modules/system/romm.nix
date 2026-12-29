{
  pkgs,
  lib,
  config,
  ...
}:
let
  cfg = config.frogix.romm;
  bindMountTargets =
    lib.optional (cfg.libraryDir != null) "/var/lib/romm/library/roms"
    ++ lib.optional (cfg.biosDir != null) "/var/lib/romm/library/bios"
    ++ lib.optional (cfg.resourcesDir != null) "/var/lib/romm/resources";
in
{
  options.frogix.romm = {
    enable =
      lib.mkOption {
        type = lib.types.bool;
        default = config.frogix.enable;
        description = "RomM game library + nginx vhost, with its postgres/redis backing services";
      }
      // {
        ui = {
          displayName = "RomM";
          summary = "Game library in the browser";
          area = "ROM library";
          category = "Gaming";
        };
      };
    libraryDir =
      lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "host ROM collection bind-mounted into the container path";
      }
      // {
        ui = {
          displayName = "ROM folder";
          summary = "Your games";
          input = "dir";
        };
      };
    biosDir =
      lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "host BIOS collection bind-mounted into the container path";
      }
      // {
        ui = {
          displayName = "BIOS folder";
          summary = "Your console BIOS files";
          input = "dir";
        };
      };
    resourcesDir =
      lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "host path for scraped media (covers, screenshots); keeps multi-GB scraper output off the root fs";
      }
      // {
        ui = {
          displayName = "Artwork folder";
          summary = "Covers and screenshots";
          input = "dir";
        };
      };
    useTosec =
      lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "deploy the bundled config.yml mapping TOSEC-named library folders to RomM platform slugs";
      }
      // {
        ui = {
          displayName = "TOSEC folder names";
          summary = "Map TOSEC folders to platforms";
        };
      };
    listenAddress =
      lib.mkOption {
        type = lib.types.str;
        default = "0.0.0.0";
        description = "address the RomM API binds";
      }
      // {
        ui = {
          displayName = "Listen address";
          summary = "Where RomM accepts connections";
        };
      };
    port =
      lib.mkOption {
        type = lib.types.port;
        default = 8080;
        description = "port the RomM API listens on";
      }
      // {
        ui = {
          displayName = "Port";
          summary = "RomM API port";
        };
      };
    virtualHost =
      lib.mkOption {
        type = lib.types.str;
        default = "romm.localhost";
        description = "nginx vhost serving RomM";
      }
      // {
        ui = {
          displayName = "Web address";
          summary = "nginx host that serves RomM";
        };
      };
  };

  config = lib.mkIf cfg.enable {
    # romm reads its environment from the sops secret `romm_env`.
    assertions = [
      {
        assertion = config.frogix.sops.enable;
        message = "frogix.romm: romm takes its environment from the sops secret `romm_env`, so frogix.sops has to be on (services / romm / sops travel together).";
      }
    ];

    # Bind-mount existing ROM collection into RomM's library path.
    # /storage/Roms uses TOSEC naming; config.yml maps folders to slugs.
    # nofail omits Before=local-fs.target so spinning HDDs never block early
    # boot / display-manager startup; RomM units order after these via
    # RequiresMountsFor below.
    fileSystems = lib.mkMerge [
      (lib.mkIf (cfg.libraryDir != null) {
        "/var/lib/romm/library/roms" = {
          device = cfg.libraryDir;
          fsType = "none";
          options = [
            "bind"
            "nofail"
            "x-systemd.requires-mounts-for=${cfg.libraryDir}"
          ];
        };
      })
      (lib.mkIf (cfg.biosDir != null) {
        # Bind-mount curated console BIOS/firmware into RomM's firmware path.
        # /storage/Bios holds firmware organized by platform slug (bios/{slug}/),
        # sourced from the thor's EmuDeck bios stash. RomM's default firmware
        # template (bios/{platform}) scans it alongside ROMs on rescan.
        "/var/lib/romm/library/bios" = {
          device = cfg.biosDir;
          fsType = "none";
          options = [
            "bind"
            "nofail"
            "x-systemd.requires-mounts-for=${cfg.biosDir}"
          ];
        };
      })
      (lib.mkIf (cfg.resourcesDir != null) {
        # Bind-mount scraped media (covers, screenshots, fanart) onto the host
        # collection disk. RomM otherwise writes every scraped image to
        # /var/lib/romm/resources on the root fs; across a 507G library that is
        # tens of GB the root partition never asked for.
        "/var/lib/romm/resources" = {
          device = cfg.resourcesDir;
          fsType = "none";
          options = [
            "bind"
            "nofail"
            "x-systemd.requires-mounts-for=${cfg.resourcesDir}"
          ];
        };
      })
    ];

    # RomM reports its version from backend/__version__.py; source builds leave
    # "<version>" there and /api/heartbeat then answers "development", which
    # version-gating clients (Tender, EmuDeck RomM Sync) refuse. nixpkgs stamps
    # the real version in postPatch itself since the 2026-11 pin, so the local
    # override that used to do it was removed 2026-11-06 (both substitutions
    # together made --replace-fail abort the build).

    # RomM 5.4.x switched its http client from httpx to httpx2 and imports it at
    # module load, but nixpkgs' romm package list still ships only httpx, so
    # romm-migrate dies with "ModuleNotFoundError: No module named 'httpx2'" and
    # the unit start-loops (Result: start-limit-hit). Upstream fix is
    # NixOS/nixpkgs#580640 (still unmerged), which also adds apprise. Inject both
    # into romm's python env here; drop this overlay once the pinned nixpkgs
    # carries the fix.
    nixpkgs.overlays = [
      (final: prev: {
        romm = prev.romm.override {
          python3 = prev.python3 // {
            withPackages =
              f:
              prev.python3.withPackages (
                ps:
                f ps
                ++ [
                  ps.httpx2
                  ps.apprise
                ]
              );
          };
        };
      })
    ];

    services.romm = {
      enable = true;
      listenAddress = cfg.listenAddress;
      port = cfg.port;
      nginx.virtualHost = cfg.virtualHost;
      extraEnvironment = {
        # Single-user home library: 1 uvicorn worker instead of 2 saves ~180 MiB.
        WEB_SERVER_CONCURRENCY = "1";
        HASHEOUS_API_ENABLED = "true";
        LAUNCHBOX_API_ENABLED = "true";
        ENABLE_SCHEDULED_UPDATE_LAUNCHBOX_METADATA = "true";
        FLASHPOINT_API_ENABLED = "true";
        HLTB_API_ENABLED = "true";
        PLAYMATCH_API_ENABLED = "true";
      };
    }
    // lib.optionalAttrs config.frogix.sops.enable {
      environmentFile = config.sops.secrets.romm_env.path;
    };

    # Cap RomM's Redis cache so metadata/RQ history cannot grow to hundreds of
    # MiB of resident RAM; LRU evicts cold cache entries automatically.
    services.redis.servers.romm.settings = {
      maxmemory = lib.mkDefault "64mb";
      maxmemory-policy = lib.mkDefault "allkeys-lru";
    };

    services.nginx.virtualHosts.${cfg.virtualHost} = {
      default = true;
    };

    users.users.romm.extraGroups = [ "users" ];

    systemd.services =
      let
        # The nixos module gives every satellite unit Requires=romm.service. When
        # romm.service's first start attempt fails and systemd's own retry then
        # succeeds, the satellites' start jobs are cancelled with result 'dependency'
        # -- which Restart=on-failure never rescues. They stay dead while the web UI
        # looks fine, and every scan is refused with "No scan worker is listening".
        # Happened 2026-11-13: the switch restarted postgres in the same transaction
        # and romm's ExecStartPre ran against it cold. The workers/scheduler/watcher
        # only need redis and the database, not the API server (upstream runs them as
        # independent processes), so order them after romm.service without requiring
        # it, keep their database/redis Requires=, and give romm itself room for a
        # slow migrate.
        # (Upstream nixpkgs now ships dedicated romm-scan-worker and
        # romm-streaming-worker units, so romm-worker uses its default queue args.)
        rommSatellite = {
          after = [
            "postgresql.target"
            "redis-romm.service"
          ]
          ++ lib.optional (config.fileSystems ? "/storage") "storage.mount";
          requires = lib.mkForce (
            [
              "postgresql.target"
              "redis-romm.service"
            ]
            ++ lib.optional (config.fileSystems ? "/storage") "storage.mount"
          );
          wants = [ "romm.service" ];
          unitConfig.RequiresMountsFor = bindMountTargets;
          serviceConfig = {
            Nice = 10;
            IOSchedulingClass = "idle";
          };
        };
      in
      {
        romm = {
          after = lib.optional (config.fileSystems ? "/storage") "storage.mount";
          requires = lib.optional (config.fileSystems ? "/storage") "storage.mount";
          unitConfig.RequiresMountsFor = bindMountTargets;
          serviceConfig = {
            TimeoutStartSec = lib.mkForce "5m";
            Nice = 10;
            IOSchedulingClass = "idle";
          };
        };
        romm-init = {
          after = lib.optional (config.fileSystems ? "/storage") "storage.mount";
          requires = lib.optional (config.fileSystems ? "/storage") "storage.mount";
          unitConfig.RequiresMountsFor = bindMountTargets;
        };
        romm-worker = rommSatellite;
        romm-scan-worker = rommSatellite;
        romm-streaming-worker = rommSatellite;
        romm-scheduler = rommSatellite;
        romm-watcher = rommSatellite;
      };

    # Deploy config.yml (TOSEC folder -> RomM slug mappings) on rebuild.
    system.activationScripts.romm-config = lib.mkIf cfg.useTosec ''
      mkdir -p /var/lib/romm/config
      cp ${./romm-config.yml} /var/lib/romm/config/config.yml
      chown romm:romm /var/lib/romm/config/config.yml
      chmod 644 /var/lib/romm/config/config.yml
    '';
  };
}
