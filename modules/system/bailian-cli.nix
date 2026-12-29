# Official Alibaba Cloud Model Studio CLI (`bl`, npm package bailian-cli).
# Not in nixpkgs, so build it from the published npm tarball with a pinned
# lockfile. The herdr cli-usage meter calls `bl usage token-plan` for quota;
# install it from Nix rather than npm-global so tmpfs-root reboots and fresh
# machines reproduce the same binary. Bump by changing version, refreshing the
# src hash (`nix store prefetch-file <tarball url>`) and npmDepsHash, and
# regenerating bailian-cli/package-lock.json (`npm install --package-lock-only
# --ignore-scripts --omit=dev` after deleting devDependencies from the
# published package.json).
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.frogix."bailian-cli";
  version = "2.25.0";

  bailian-cli = pkgs.buildNpmPackage {
    pname = "bailian-cli";
    inherit version;

    src = pkgs.fetchurl {
      url = "https://registry.npmjs.org/bailian-cli/-/bailian-cli-${version}.tgz";
      hash = "sha256-I11+xkBJHnL9DsvPWnOrswBFmZrUnK4tEHh5syvKImw=";
    };

    # the published tarball's package.json lists workspace-only devDependencies
    # (e2e@0.0.0) that do not exist on npm; the CLI ships prebuilt dist/, so
    # production deps + a matching lockfile are all npm ci needs.
    postPatch = ''
      cp ${./bailian-cli/package-lock.json} package-lock.json
      ${pkgs.nodejs}/bin/node -e '
        const fs = require("fs");
        const p = JSON.parse(fs.readFileSync("package.json"));
        delete p.devDependencies;
        fs.writeFileSync("package.json", JSON.stringify(p, null, 2) + "\n");
      '
    '';

    npmDepsHash = "sha256-tcrnWWgcT4kSidFX2C+xwjZBgtpjWoQzibIUaqhpZ0Q=";
    npmRebuildFlags = [ "--ignore-scripts" ];
    dontNpmBuild = true;

    # Node 24's Happy Eyeballs attempt timeout defaults to 250ms; from here the
    # ap-southeast-1 OAuth/Model Studio hosts take ~375ms to connect, so fetch
    # fails with ETIMEDOUT before the TCP handshake finishes. Give each family
    # attempt enough time instead of disabling autoselection.
    makeWrapperArgs = [
      "--set-default"
      "NODE_OPTIONS"
      "--network-family-autoselection-attempt-timeout=3000"
    ];

    meta = {
      description = "Command-line interface for Alibaba Cloud Model Studio";
      homepage = "https://github.com/modelstudioai/cli";
      license = lib.licenses.asl20;
      mainProgram = "bl";
    };
  };
in
{
  options.frogix."bailian-cli" = {
    # deliberate break from the default-to-frogix.enable contract: the CLI is
    # only useful with a Model Studio account and is installed from an npm
    # tarball rather than nixpkgs; hosts opt in explicitly.
    enable =
      lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = ''
          install the official Alibaba Cloud Model Studio CLI (`bl`) from its
          published npm tarball (not in nixpkgs). used by the herdr token-plan
          quota meter (`bl usage token-plan`). impermanence persists ~/.bailian
          when enabled so the OAuth login survives reboots
        '';
      }
      // {
        ui = {
          displayName = "Model Studio CLI";
          summary = "Alibaba's bl command";
          area = "Agent tools";
          category = "AI tools";
        };
      };
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [ bailian-cli ];
  };
}
