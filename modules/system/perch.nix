# Perch AI's terminal agent (`perch`, npm package perchai-cli, proprietary).
# Not in nixpkgs, so build it from the published npm tarball with a pinned
# lockfile, which tmpfs-root reboots and fresh machines can reproduce. Bump by
# changing version, refreshing the src hash
# (`nix store prefetch-file <tarball url>`) and npmDepsHash, and regenerating
# perch/package-lock.json (`npm install --package-lock-only --ignore-scripts`
# on the published package.json). Delete once nixpkgs packages it.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.frogix.perch;
  version = "2.4.156";

  perch = pkgs.buildNpmPackage {
    pname = "perchai-cli";
    inherit version;

    src = pkgs.fetchurl {
      url = "https://registry.npmjs.org/perchai-cli/-/perchai-cli-${version}.tgz";
      hash = "sha256-wBGM/HZRWvzMj5nt0M1gxgKmxKDlq2k2mHAlUc1XKfI=";
    };

    postPatch = ''
      cp ${./perch/package-lock.json} package-lock.json
    '';

    npmDepsHash = "sha256-9IPs9gUA5SFVT/f8ZUiIPJlAqVwnbBecQQnZTBmgcM8=";
    npmRebuildFlags = [ "--ignore-scripts" ];
    dontNpmBuild = true;

    meta = {
      description = "Perch AI command-line interface";
      homepage = "https://www.perchai.app/cli";
      license = lib.licenses.unfree;
      mainProgram = "perch";
    };
  };
in
{
  options.frogix.perch = {
    # deliberate break from the default-to-frogix.enable contract: proprietary,
    # needs a Perch account, and is not in nixpkgs; hosts opt in explicitly.
    enable =
      lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = ''
          install the Perch AI terminal agent (`perch`) from its published npm
          tarball (not in nixpkgs, proprietary). sign in with `perch login`.
          impermanence persists ~/.perch when enabled so the login survives
          reboots
        '';
      }
      // {
        ui = {
          displayName = "Perch";
          summary = "Perch AI's perch command";
          area = "Agent tools";
          category = "AI tools";
        };
      };
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [ perch ];
  };
}
