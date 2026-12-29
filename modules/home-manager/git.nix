{
  config,
  lib,
  ...
}:
let
  cfg = config.frogix.git;
in
{
  options.frogix.git = {
    enable =
      lib.mkOption {
        type = lib.types.bool;
        default = config.frogix.enable;
        description = "git with frogix defaults";
      }
      // {
        ui = {
          displayName = "Git setup";
          summary = "frogix defaults";
          area = "Editor and Git";
          category = "Development";
        };
      };
    email =
      lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "git user.email (null = don't set)";
      }
      // {
        ui = {
          displayName = "Git email";
          summary = "Signed on your commits";
        };
      };
    name =
      lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "git user.name (null = don't set)";
      }
      // {
        ui = {
          displayName = "Git name";
          summary = "Signed on your commits";
        };
      };
  };

  config = lib.mkIf cfg.enable {
    programs.git = {
      enable = true;
      settings = {
        user =
          lib.optionalAttrs (cfg.email != null) { email = cfg.email; }
          // lib.optionalAttrs (cfg.name != null) { name = cfg.name; };
        # plain store helper, credentials live in ~/.git-credentials.
        # deliberately NOT included in frogix.impermanence user.files: the
        # store helper's maintain-lockfile atomic rename fails with EBUSY
        # through the /persist bind mount, so git cannot update it anyway —
        # and an unpersisted credential store dying with the tmpfs root is
        # the safer failure mode (reattach: git push once, re-enter login).
        credential.helper = "store";
      };
    };
  };
}
