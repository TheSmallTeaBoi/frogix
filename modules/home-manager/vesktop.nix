{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.frogix.vesktop;

  # Vencord has no runtime loading of third-party plugins: they have to be in
  # src/userplugins when it is built. Consequence: Vencord then comes from
  # nixpkgs and updates with the flake, not by itself.
  vencord = pkgs.vencord.overrideAttrs (old: {
    postPatch = (old.postPatch or "") + ''
      mkdir -p src/userplugins
      cp -r ${./vesktop-switcher} src/userplugins/frogixSwitcher
      chmod -R u+w src/userplugins
    '';
    # The build strips types without checking them, so an API change in a
    # Vencord bump would otherwise only show up as a broken Ctrl+K.
    preBuild = (old.preBuild or "") + ''
      pnpm test:ts
    '';
  });
in
{
  options.frogix."vesktop" = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = config.frogix.enable;
      description = "vesktop with hw accel and arRPC";
    };

    switcher.enable = lib.mkOption {
      type = lib.types.bool;
      default = config.frogix.enable;
      description = ''
        Replace Discord's Ctrl+K with the frogix switcher: unread channels
        grouped by server, your most visited channels, and Tab to browse a server's
        channels by category. It also fills Discord's home page in place of
        the friends list (still one click away), with a home button at the
        left of every channel header. It is a Vencord plugin, so enabling it builds
        Vencord from source and pins it to the nixpkgs version instead of
        letting Vesktop download updates.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    programs.vesktop = {
      enable = true;
      package = lib.mkIf cfg.switcher.enable (pkgs.vesktop.override { inherit vencord; });
      vencord.useSystem = cfg.switcher.enable;
      settings = {
        discordBranch = "stable";
        tray = false;
        minimizeToTray = false;
        hardwareVideoAcceleration = true;
        disableMinSize = true;
        arRPC = true;
        enabledThemes = [ "custom.css" ];
      };
    };
  };
}
