# Lets the Settings app install an update. The new system is built as the user;
# this small program does the one thing that needs an administrator, after
# polkit asked for the password.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.frogix.updater;

  frogix-activate = pkgs.writeShellApplication {
    name = "frogix-activate";
    runtimeInputs = [
      config.nix.package
      pkgs.coreutils
      config.systemd.package
    ];
    # what nixos-rebuild does after building. a unit of its own, so that nothing
    # the switch restarts can take it down halfway
    text = ''
      new="''${1:-}"
      if ! [[ "$new" =~ ^/nix/store/[a-z0-9]{32}-nixos-system-[A-Za-z0-9._+-]+$ ]] || [ ! -x "$new/bin/switch-to-configuration" ]; then
        echo "not a system: $new" >&2
        exit 2
      fi
      nix-env -p /nix/var/nix/profiles/system --set "$new"
      exec systemd-run --collect --no-ask-password --pipe --quiet --wait \
        --service-type=exec --unit=frogix-activate \
        --setenv=LOCALE_ARCHIVE --setenv=NIXOS_INSTALL_BOOTLOADER=0 \
        "$new/bin/switch-to-configuration" switch
    '';
  };

  policy = pkgs.writeTextDir "share/polkit-1/actions/org.frogix.activate.policy" ''
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE policyconfig PUBLIC "-//freedesktop//DTD PolicyKit Policy Configuration 1.0//EN"
      "http://www.freedesktop.org/standards/PolicyKit/1/policyconfig.dtd">
    <policyconfig>
      <action id="org.frogix.activate">
        <description>Change the installed version of the system</description>
        <message>Settings wants to change the installed version of the system</message>
        <defaults>
          <allow_any>auth_admin</allow_any>
          <allow_inactive>auth_admin</allow_inactive>
          <allow_active>auth_admin</allow_active>
        </defaults>
        <annotate key="org.freedesktop.policykit.exec.path">${lib.getExe frogix-activate}</annotate>
      </action>
    </policyconfig>
  '';
in
{
  options.frogix.updater = {
    enable =
      lib.mkOption {
        type = lib.types.bool;
        # needs a password prompt, which comes with the desktop
        default = config.frogix.display.enable;
        defaultText = lib.literalExpression "config.frogix.display.enable";
        description = "install updates and go back to earlier versions from the Settings app, after asking for the password";
      }
      // {
        ui = {
          displayName = "Updates from Settings";
          summary = "Install and roll back in this app";
          area = "Updates";
          category = "System";
        };
      };
    host = lib.mkOption {
      type = lib.types.str;
      internal = true;
      default = config.networking.hostName;
      defaultText = lib.literalExpression "config.networking.hostName";
      description = "name of this machine's folder in hosts/, set by the flake";
    };
    package = lib.mkOption {
      type = lib.types.package;
      internal = true;
      readOnly = true;
      default = frogix-activate;
      defaultText = lib.literalMD "generated `frogix-activate` script";
      description = "switches to a finished system; runs as root";
    };
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [ policy ];
    # nixos leaves this out by default since 27.05. the prompt can say what it is
    # for this way, which run0 cannot
    security.polkit.enablePkexecWrapper = true;
    environment.pathsToLink = [ "/share/polkit-1" ];
  };
}
