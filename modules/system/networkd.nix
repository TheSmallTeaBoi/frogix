{
  config,
  lib,
  ...
}:
let
  cfg = config.frogix.networkd;
in
{
  options.frogix.networkd.enable =
    lib.mkOption {
      type = lib.types.bool;
      default = config.frogix.enable;
      description = "NetworkManager network stack";
    }
    // {
      ui = {
        displayName = "NetworkManager";
        summary = "Wired and wireless networking";
        area = "Network";
        category = "Network and services";
      };
    };
  options.frogix.networkd.firewall =
    lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "enable the NixOS firewall (defaults on; hosts that need open ports can disable it or open specific ports)";
    }
    // {
      ui = {
        displayName = "Firewall";
        summary = "Block unrequested connections";
      };
    };
  options.frogix.networkd.interfaces =
    lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "wired interfaces NetworkManager is allowed to manage (empty = all of them; wireless ones are always managed)";
    }
    // {
      ui = {
        displayName = "Wired interfaces";
        summary = "Empty means all of them";
      };
    };

  config = lib.mkIf cfg.enable {
    networking.firewall.enable = cfg.firewall;

    networking.networkmanager = {
      enable = true;
      unmanaged = lib.mkIf (cfg.interfaces != [ ]) (
        [
          "*"
          "except:type:wifi"
        ]
        ++ map (name: "except:interface-name:${name}") cfg.interfaces
      );
    };

    # join and change networks without the admin password
    users.users.${config.frogix.user}.extraGroups = [ "networkmanager" ];

    # booting does not wait for a network
    systemd.services.NetworkManager-wait-online.enable = lib.mkDefault false;
  };
}
