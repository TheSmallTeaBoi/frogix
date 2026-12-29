{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.frogix.shell;
in
{
  options.frogix.shell = {
    enable =
      lib.mkOption {
        type = lib.types.bool;
        default = config.frogix.enable;
        description = "fish shell, direnv and the core session environment";
      }
      // {
        ui = {
          displayName = "Shell setup";
          summary = "fish, direnv and environment";
          area = "Terminal";
          category = "Development";
        };
      };
    editor =
      lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "EDITOR/VISUAL in the session environment (null = unset; the editor is an opt-out area, so the module does not presume one)";
      }
      // {
        ui = {
          displayName = "Default editor command";
          summary = "The EDITOR and VISUAL variables";
        };
      };
    browser =
      lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "BROWSER in the session environment (null = unset, xdg-open/MIME decides; the browser is an opt-out area, so the module does not presume one)";
      }
      // {
        ui = {
          displayName = "Default browser command";
          summary = "The BROWSER variable";
        };
      };
  };

  config = lib.mkIf cfg.enable {
    # /run/wrappers/bin must come FIRST, not merely exist somewhere in PATH.
    #
    # It holds the setuid/capability wrappers (sudo, su, passwd, mount, umount,
    # chsh, newgrp, pkexec, fusermount3, ...) as ~70KB setuid stubs. NixOS also
    # puts the real, non-setuid binaries on PATH via environment.systemPackages
    # (nixos/modules/security/sudo.nix does `environment.systemPackages =
    # [ cfg.package ]`, shadow, polkit and util-linux do the same), under
    # /run/current-system/sw/bin. Whichever entry wins decides whether the
    # syscall reaches the wrapper or a binary that cannot elevate:
    #   $ sudo
    #   sudo: /run/current-system/sw/bin/sudo must be owned by uid 0 and have
    #         the setuid bit set
    # That is a PATH-ordering bug, not a permissions problem — /etc/shadow and
    # wheel membership are fine, and the wrappers work when named explicitly.
    #
    # NixOS sets the right order in /etc/set-environment, but anything that
    # assembles a fresh PATH and prepends its own bin dir (agent runtimes,
    # editors, long-lived daemons that snapshot PATH into their own units and
    # hand it to every later pane) can end up with sw/bin in front, and then
    # sudo is dead for that whole process tree. Re-assert the order in the
    # login shell and in every interactive bash/fish instead of relying on
    # something upstream getting it right: drop every wrappers entry, then put
    # exactly one back at the front. Idempotent, so nested shells are no-ops.
    # Guarded on the dir already being present so a PATH that never had it
    # (WSL, chroot, a nix-shell trimming PATH) is left alone rather than
    # invented.
    environment.etc."frogix/wrappers-path.bash".text = ''
      case ":$PATH:" in
        *:/run/wrappers/bin:*)
          __frogix_keep=
          __frogix_ifs=$IFS
          IFS=:
          for __frogix_dir in $PATH; do
            [ "$__frogix_dir" = /run/wrappers/bin ] ||
              __frogix_keep="$__frogix_keep''${__frogix_keep:+:}$__frogix_dir"
          done
          IFS=$__frogix_ifs
          PATH="/run/wrappers/bin''${__frogix_keep:+:$__frogix_keep}"
          export PATH
          unset __frogix_keep __frogix_ifs __frogix_dir
          ;;
      esac
    '';
    # fish has no `.`/`source`-compatible file (its syntax differs entirely), so
    # the same normalisation is expressed in fish. `fish_user_paths` is prepended
    # after `$PATH`, and path variables are always exported.
    environment.etc."frogix/wrappers-path.fish".text = ''
      if contains -- /run/wrappers/bin $PATH
          set -l __frogix_keep
          for __frogix_dir in $PATH
              if test "$__frogix_dir" != /run/wrappers/bin
                  set -a __frogix_keep $__frogix_dir
              end
          end
          set -gx PATH /run/wrappers/bin $__frogix_keep
      end
    '';

    # bash: the wrapper above is sourced from *both* login and interactive
    # init, because a login shell alone leaves `bash -i` in an agent pane on
    # whatever PATH it inherited.
    programs.bash = {
      enable = true;
      loginShellInit = ''
        if [ -r /etc/frogix/wrappers-path.bash ]; then
          . /etc/frogix/wrappers-path.bash
        fi
      '';
      interactiveShellInit = ''
        if [ -r /etc/frogix/wrappers-path.bash ]; then
          . /etc/frogix/wrappers-path.bash
        fi
      '';
    };

    programs.fish = {
      enable = true;
      promptInit = ''
        nix-your-shell fish | source
      '';
      # interactiveShellInit runs for interactive fish only; fish_login_init
      # covers `fish -l`. Both are needed for the same reason as bash above.
      interactiveShellInit = ''
        if test -r /etc/frogix/wrappers-path.fish
            source /etc/frogix/wrappers-path.fish
        end
      '';
      loginShellInit = ''
        if test -r /etc/frogix/wrappers-path.fish
            source /etc/frogix/wrappers-path.fish
        end
      '';
    };

    programs.direnv.enable = true;

    programs.ssh.askPassword = ""; # I have absolutely no idea why this isn't default.
    users.users.${config.frogix.user}.shell = lib.mkOverride 900 pkgs.fish;
    environment = {
      # eza backs the ls-family aliases in the home shell config — they must
      # exist even when frogix.packages is off (VM, minimal hosts)
      systemPackages = [
        pkgs.nix-your-shell
        pkgs.eza
      ];
      variables = {
        XDG_DATA_HOME = "$HOME/.local/share";
        XDG_CONFIG_HOME = "$HOME/.config";
        XDG_STATE_HOME = "$HOME/.local/state";
        XDG_CACHE_HOME = "$HOME/.cache";
        SDL_VIDEO_MINIMIZE_ON_FOCUS_LOSS = "0";
      }
      // lib.optionalAttrs (cfg.editor != null) {
        EDITOR = cfg.editor;
        VISUAL = cfg.editor;
      }
      // lib.optionalAttrs (cfg.browser != null) {
        BROWSER = cfg.browser;
      };
    };
  };
}
