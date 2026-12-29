# The system half of the option list behind the Configuration page of the
# Settings app; home-manager/config-editor.nix adds its own half and the program.
{ lib, options, ... }:
{
  options.frogix.configSchema = lib.mkOption {
    type = lib.types.listOf lib.types.anything;
    internal = true;
    readOnly = true;
    default = import ../option-schema.nix lib {
      scope = "system";
      options = options.frogix;
    };
    defaultText = lib.literalMD "every `frogix.*` system option";
    description = "the system options the Settings app can write into the host's configuration";
  };
}
