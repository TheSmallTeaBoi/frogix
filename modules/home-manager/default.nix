{ inputs, lib, ... }:
{
  imports = [
    ./frogix.nix
    inputs.niri-nix.homeModules.default
    inputs.hermes-agent.homeManagerModules.default

    # ./plover.nix
    ./audio.nix
    ./beets.nix
    ./bottom.nix
    ./daylight.nix
    ./desktop.nix
    ./emacs.nix
    ./qutebrowser.nix
    ./git.nix
    ./gtk.nix
    ./hermes.nix
    ./home.nix
    # ./hyprland.nix
    ./iamb.nix
    ./input.nix
    ./kitty.nix
    ./look.nix
    ./niri.nix
    ./settings.nix
    ./config-editor.nix
    ./config-editor.nix
    ./shell.nix
    ./pywal.nix
    ./sunshine.nix
    ./tmux.nix
    ./update-notifier.nix
    ./vesktop.nix
    ./vitrina.nix
    ./xdg.nix
    (lib.mkRemovedOptionModule [ "frogix" "rofi" ] ''
      rofi is gone, the Vitrina launcher replaces it. Delete your frogix.rofi
      settings.
    '')
  ];
  programs.home-manager.enable = true;
}
