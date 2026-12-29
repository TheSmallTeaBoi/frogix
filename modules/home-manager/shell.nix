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
  options.frogix."shell".enable =
    lib.mkOption {
      type = lib.types.bool;
      default = config.frogix.enable;
      description = "fish + starship + tmux autostart shell stack";
    }
    // {
      ui = {
        displayName = "Terminal shell stack";
        summary = "fish, starship and tmux";
      };
    };

  config = lib.mkIf cfg.enable {
    # herdr spawns panes from $SHELL = fish, whose interactive init execs into
    # tmux — nesting tmux inside herdr. pin plain bash for both surfaces:
    # - herdr TUI wants a bare executable in default_shell
    # - herdr-core (which serves the desktop app's panes) ignores the TUI's
    #   config entirely and wants its own "shell" key as a command list
    xdg.configFile."herdr/config.toml".source = ./shell.d/herdr-config.toml;
    xdg.configFile."herdr-core/config.toml".text = ''
      shell = ["/run/current-system/sw/bin/bash"]
    '';

    # ...but that only covers bare terminals. Starting an agent passes argv,
    # which herdr-app wraps as `fish -ic 'command <argv>; exec <argv> -i'` —
    # the person's login shell, so the tmux autostart in config.fish runs and
    # execs tmux before the agent ever starts ("start an agent" dumped you in
    # a plain tmux shell). The autostart guards on HERDR_ENV, which only the
    # herdr TUI exports; herdr-core exports HC_TERMINAL_ID instead. conf.d is
    # sourced before config.fish, so deriving the marker here lands in time
    # for the guard and leaves the TUI path (HERDR_ENV already set) a no-op.
    xdg.configFile."fish/conf.d/herdr-core.fish".text = ''
      if set -q HC_TERMINAL_ID; and not set -q HERDR_ENV
          set -gx HERDR_ENV 1
      end
    '';

    programs.fish = {
      enable = true;
      functions = {
        fish_greeting = "";

        # Kill tmux sessions nothing is attached to anymore
        tmux-clean = {
          description = "Kill tmux sessions with no attached clients";
          body = ''
            tmux list-sessions -F '#{session_name} #{session_attached}' \
              | awk '$2 == 0 {print $1}' \
              | xargs -r -n1 tmux kill-session -t
          '';
        };
      };
      plugins = [
      ];

      shellAliases = {
        det = "tmux detach";
        dev = "nix develop --command fish"; # This shit sucks
        e = "emacs";
        l = "eza -lh --icons --";
        la = "eza -a --icons --";
        ll = "eza -i --icons --";
        ls = "eza --icons --";
        nixb = "sudo nixos-rebuild switch --flake ~/frogix/";
        nsearch = "nix search nixpkgs";
        tree = "eza --tree --icons --";
      };
      # fix starship prompt to only have newlines after the first command
      # https://github.com/starship/starship/issues/560#issuecomment-1465630645
      shellInit =
        # Fish
        ''
          function postexec_newline --on-event fish_postexec
            echo ""
          end
        '';
      # add transient prompt for fish via transient.fish plugin in fish.nix
      # the starship transience module doesn't handle empty commands properly
      # https://github.com/starship/starship/issues/4929
      # exec tmux BEFORE starship/prompt init so terminals don't pay fish+starship
      # startup twice; grouped sessions set destroy-unattached so closing a
      # terminal cleans up its t-<pid> session without touching base.
      interactiveShellInit = lib.mkMerge [
        (lib.mkBefore (
          lib.optionalString config.frogix.tmux.enable
            # HERDR_ENV is set in herdr's panes: herdr IS the multiplexer there,
            # so exec'ing into tmux would nest it and hide agents behind tmux
            ''
              if not set -q TMUX
                  and not set -q HERDR_ENV
                  and not set -q INSIDE_EMACS
                  and not set -q VIM
                  and not set -q NVIM

              # Every terminal shares the same windows through grouped sessions,
              # but each gets its own current-window pointer.
              if tmux has-session -t base 2>/dev/null
                  exec tmux new-session -s "t-$fish_pid" -t base \; set-option destroy-unattached on
              else
                  exec tmux new-session -A -s base
              end
              end
            ''
        ))
        (lib.mkAfter ''
          # ANSI-indexed syntax and pager colours so Fish tracks live Kitty/pywal
          # palette and dark<->light switches automatically without hex drift.
          set -g fish_color_normal normal
          set -g fish_color_command blue
          set -g fish_color_keyword magenta
          set -g fish_color_quote green
          set -g fish_color_redirection cyan
          set -g fish_color_end cyan
          set -g fish_color_error red
          set -g fish_color_param normal
          set -g fish_color_option yellow
          set -g fish_color_comment brblack
          set -g fish_color_selection --reverse
          set -g fish_color_search_match --reverse
          set -g fish_color_operator cyan
          set -g fish_color_escape magenta
          set -g fish_color_autosuggestion brblack
          set -g fish_color_valid_path --underline
          set -g fish_pager_color_progress brblack
          set -g fish_pager_color_prefix normal --bold
          set -g fish_pager_color_completion normal
          set -g fish_pager_color_description brblack
          set -g fish_pager_color_selected_background --reverse
          set -g fish_pager_color_selected_prefix --bold
          set -g fish_pager_color_selected_completion normal
          set -g fish_pager_color_selected_description normal

          function transient_prompt_func
            starship module character
          end
        '')
      ];
    };

    # fish plugins, home-manager's programs.fish.plugins has a weird format
    home.packages = with pkgs.fishPlugins; [
      # used as starship's transient prompt does not handle empty commands
      transient-fish
    ];

    programs.starship = {
      enable = true;
      enableBashIntegration = true;
      enableFishIntegration = true;
      settings =
        let
          chip = bg: text: "[](fg:${bg})${text}[](fg:${bg})";
          accent_style = "bg:chip fg:subtle";
        in
        {
          add_newline = false;
          # colours by role. pywal.nix swaps in the wallpaper's palette; this one
          # is for shells without it
          palette = "ansi";
          palettes.ansi = {
            accent = "blue";
            chip = "bright-black";
            on_accent = "black";
            text = "white";
            subtle = "white";
            error = "red";
          };
          format = lib.concatStrings [
            "$username"
            "$hostname"
            (chip "accent" "$directory")
            "$fill"
            # parentheses: no chip when there is nothing to put in it
            "(${chip "chip" "$git_branch$git_state$git_status$nix_shell"})"
            "$line_break"
            "$character"
          ];

          # modules
          character = {
            error_symbol = "[ ](error)";
            success_symbol = "[](accent)";
            vimcmd_symbol = "[](accent)";
          };
          username = {
            style_root = "subtle";
            style_user = "subtle";
            format = "[ $user in ]($style)";
          };
          hostname = {
            style = "subtle";
          };
          directory = {
            format = "[ $path ]($style)";
            style = "bold bg:accent fg:on_accent";
          };
          git_branch = {
            symbol = "";
            format = "[ $symbol $branch]($style)";
            style = accent_style;
          };
          git_state = {
            format = "([ $state( $progress_current/$progress_total)]($style)) ";
            style = accent_style;
          };
          git_status = {
            conflicted = "​";
            deleted = "​";
            format = "[[ (*$conflicted$untracked$modified$staged$renamed$deleted)]($style)($ahead_behind$stashed)]($style)";
            modified = "​";
            renamed = "​";
            staged = "​";
            stashed = "≡";
            style = accent_style;
            untracked = "​";
          };
          nix_shell = {
            format = "[ $symbol]($style)";
            symbol = "";
            style = accent_style;
          };
          fill = {
            symbol = " ";
          };
          line_break = {
            disabled = false;
          };
          time = {
            format = "[ $time]($style)";
            disabled = false;
            time_format = "%H:%M";
            style = accent_style;
          };
        };
    };
  };
}
