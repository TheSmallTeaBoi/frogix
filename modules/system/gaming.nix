{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:
let
  cfg = config.frogix.gaming;
in
{
  options.frogix.gaming.enable =
    lib.mkOption {
      type = lib.types.bool;
      default = config.frogix.enable;
      description = "gamemode, gpu-screen-recorder and the game package rack";
    }
    // {
      ui = {
        displayName = "Gaming tools";
        summary = "GameMode, screen recorder and games";
        area = "Games and launchers";
        category = "Gaming";
      };
    };

  config = lib.mkIf cfg.enable {
    programs.gpu-screen-recorder.enable = true;
    programs.gamemode.enable = true;

    # lsfg-vk ships a GLOBAL Vulkan implicit layer. Putting the package in
    # environment.systemPackages publishes its manifest to the system-wide
    # Vulkan search path, so EVERY Vulkan app loads it: herdr, browsers,
    # editors. Frame generation holds presents waiting to pair them (pacing
    # "vsync", override_present_mode true), which stalls sparse-present apps
    # while they sit idle. Drop the manifest and let each game opt in with
    # DISABLE_LSFGVK=0 plus LSFGVK_PROFILE in its launch options.
    environment.variables.DISABLE_LSFGVK = "1";

    environment.systemPackages = with pkgs; [
      heroic-unwrapped

      # The bin/, lib/ and completions stay; only the layer manifest below is
      # removed, so lsfg-vk still runs for the games that ask for it.
      (inputs.lsfg-vk-nix.packages.${pkgs.stdenv.hostPlatform.system}.lsfg-vk.overrideAttrs (old: {
        postInstall = (old.postInstall or "") + ''
          rm -f "$out"/share/vulkan/implicit_layer.d/VkLayer_LSFGVK_frame_generation.json
        '';
      }))
      inputs.lsfg-vk-nix.packages.${pkgs.stdenv.hostPlatform.system}.lsfg-vk-ui
      steamtinkerlaunch
      gpu-screen-recorder-gtk

      (prismlauncher.override {
        jdks = with pkgs; [
          jdk21
        ];
      })

      beammp-launcher

      # Emulation {
      # retroarch-full
      pcsx2
      # torzu # I will not forget you.
      # }

      (tic-80.override { withPro = true; }) # :3

      logmein-hamachi # my beloved
      parsec-bin # actual black magic.
      protontricks
      mangohud
    ];
  };
}
