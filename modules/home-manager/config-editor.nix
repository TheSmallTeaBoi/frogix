# The program behind the Configuration page of the Settings app: it rewrites the
# frogix.* lines of hosts/<host>/configuration.nix. settings.nix is the other
# half of the app, for what changes without a rebuild.
{
  config,
  lib,
  options,
  pkgs,
  inputs,
  nixosConfig ? null,
  ...
}:
let
  cfg = config.frogix;
  host = nixosConfig.frogix.updater.host;

  # to tell whether the file still is what this system was built from
  built =
    let
      dir = "${inputs.self}/hosts/${host}";
      file = lib.findFirst builtins.pathExists null [
        "${dir}/configuration.nix"
        "${dir}/default.nix"
      ];
    in
    if inputs ? self && file != null then builtins.hashFile "sha256" file else null;

  schema = pkgs.writeText "frogix-config-schema.json" (
    builtins.unsafeDiscardStringContext (
      builtins.toJSON {
        inherit host built;
        inherit (cfg) user;
        repo = "${config.home.homeDirectory}/frogix";
        options =
          nixosConfig.frogix.configSchema
          ++ import ../option-schema.nix lib {
            scope = "home";
            options = options.frogix;
          };
      }
    )
  );

  frogix-config = pkgs.writeShellApplication {
    name = "frogix-config";
    runtimeInputs = [ nixosConfig.nix.package ];
    text = ''
      export FROGIX_SCHEMA=${schema}
      export FROGIX_GRAMMAR=${pkgs.tree-sitter-grammars.tree-sitter-nix}/parser
      exec ${
        lib.getExe (pkgs.python3.withPackages (p: [ p.tree-sitter ]))
      } ${./settings/nixconfig.py} "$@"
    '';
  };
in
{
  config = lib.mkIf (cfg.vitrina.enable && nixosConfig != null) {
    home.packages = [ frogix-config ];
  };
}
