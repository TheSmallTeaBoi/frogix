{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.frogix."vitrina-agent";
  home = config.home-manager.users.${config.frogix.user};
in
{
  options.frogix."vitrina-agent".enable =
    lib.mkOption {
      type = lib.types.bool;
      default = config.frogix.enable;
      description = ''
        ask Bluetooth pairing questions, and Wi-Fi and VPN passwords, in vitrina.
        Without something to ask, devices that want a code do not pair and
        vitrina cannot join a secured network it has no password for. Turn it off
        to use other agents such as blueman or nm-applet. Needs vitrina.
      '';
    }
    // {
      ui = {
        displayName = "Pairing and Wi-Fi prompts";
        summary = "Ask in the desktop shell";
        area = "Desktop shell";
        category = "Desktop";
      };
    };

  config = lib.mkIf (cfg.enable && config.frogix.display.enable && home.frogix.vitrina.enable) {
    systemd.user.services.vitrina-agent = {
      description = "Bluetooth and network prompts (vitrina)";
      wantedBy = [ "graphical-session.target" ];
      partOf = [ "graphical-session.target" ];
      after = [ "graphical-session.target" ];
      path = [ pkgs.quickshell ];
      environment.GI_TYPELIB_PATH = lib.makeSearchPath "lib/girepository-1.0" [ pkgs.glib.out ];
      serviceConfig = {
        ExecStart = "${
          lib.getExe (pkgs.python3.withPackages (p: [ p.pygobject3 ]))
        } ${./vitrina-agent/agent.py}";
        Restart = "on-failure";
      };
    };
  };
}
