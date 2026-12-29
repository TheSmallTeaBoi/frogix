{ lib, ... }:
{
  imports = [
    ./vitrina-agent.nix
    ./vitrina-portal.nix
    ./config-schema.nix
    ./core.nix
    ./bailian-cli.nix
    ./computer-use-linux.nix
    ./gaming.nix
    ./nix-settings.nix
    ./updater.nix
    ./user.nix
    ./frogix.nix
    ./nvidia.nix
    ./display.nix
    ./impermanence.nix
    ./input.nix
    ./boot.nix
    ./emeet-linux.nix
    ./music-making.nix
    ./networkd.nix
    ./packages.nix
    ./perch.nix
    ./pi.nix
    ./romm.nix
    ./services.nix
    ./shell.nix
    ./sops.nix
    ./splash.nix
    ./steam.nix
    ./torbox.nix
    ./torbox-music-sync.nix
    ./vial.nix
    ./wine.nix
    ./xodus-nexus.nix
    (lib.mkRemovedOptionModule [ "frogix" "display" "autoLogin" ] ''
      The desktop no longer locks itself after logging in, so this would leave
      it open to anyone who turns the computer on. Delete the line and log in on
      the login screen, or set services.displayManager.autoLogin yourself.
    '')
  ];
}
