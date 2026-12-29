{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.frogix.tmux;
  # Nerd Font Powerline half-circle caps, used to round the active-window
  # pill. Kept as JSON escapes so the source stays ASCII.
  pillLeft = builtins.fromJSON "\"\\uE0B6\"";
  pillRight = builtins.fromJSON "\"\\uE0B4\"";
in
{
  options.frogix."tmux".enable =
    lib.mkOption {
      type = lib.types.bool;
      default = config.frogix.enable;
      description = "tmux with the pywal status theme";
    }
    // {
      ui = {
        displayName = "tmux";
        summary = "With matching colours";
        area = "Terminal";
        category = "Development";
      };
    };

  config = lib.mkIf cfg.enable {
    programs.tmux = {
      enable = true;
      # Wheel scroll enters copy-mode instead of being forwarded to the
      # application as arrow keys.
      mouse = true;

      extraConfig =
        #tmux
        ''
          set -s escape-time 0

          # Let kitty graphics escape sequences through.
          # allow-passthrough is a window/pane option, so it must be set
          # globally; `set -s` has no current window during startup and
          # prints "no current window" on the first terminal after a reboot.
          set -g allow-passthrough on
          set -g prefix M-a
          set -g status-position bottom

          # Set titles correctly
          set -g set-titles on
          set -g set-titles-string "#T"

          # 0-Index makes sense for offsets, not this.
          set -g base-index 1
          setw -g pane-base-index 1

          # Me when this piece of software is still stuck in 1996
          set-option -g default-terminal "tmux-256color"
          set-option -g extended-keys on
          set-option -g extended-keys-format csi-u

          set -g status on
          set -g status-justify left
          set -g status-interval 0
          set -g status-left-length 40
          set -g status-right-length 40
          set -g status-left ""
          set -g status-right ""
          set -g window-status-separator ""
          # tmux underlines the current window by default; keep it flat.
          set -g window-status-current-style "nounderscore"

          # Status bar uses bg=default so it blends seamlessly with Kitty's
          # live terminal background and window_padding_width (no mismatched
          # stripe at the bottom), and uses Kitty's reserved 256-color OSC 4
          # role slots (250=accent, 251=on_accent, 252=second, 254=subtle,
          # 255=border) so status pills and borders recolour simultaneously
          # with Kitty on every theme switch.
          set -g status-style "bg=default,fg=default"
          set -g status-left ""
          set -g status-right "#[fg=colour254,bg=default,nobold,nounderscore]  alt + space  for menu "
          set -g window-status-format "#[fg=colour254,bg=default,nounderscore] #I  #W "
          set -g window-status-current-format "#[fg=colour250,bg=default,nobold,nounderscore]${pillLeft}#[fg=colour251,bg=colour250,bold,nounderscore] #I  #W #[fg=colour250,bg=default,nobold,nounderscore]${pillRight}"
          set -g window-status-activity-style "fg=colour252,bg=default,nounderscore"
          set -g pane-border-style "fg=colour255"
          set -g pane-active-border-style "fg=colour250"
          set -g mode-style "bg=colour250,fg=colour251"
          set -g clock-mode-colour "colour250"
          set -g display-panes-colour "colour254"
          set -g display-panes-active-colour "colour250"
          set -g menu-border-lines rounded
          set -g popup-border-lines rounded

          # Overlay/popup/bell surfaces use exact hex roles from pywal; re-run
          # synchronously when rice-apply sources this file.
          run-shell 'if [ -r ~/.cache/wal/roles.sh ]; then
            . ~/.cache/wal/colors.sh
            . ~/.cache/wal/roles.sh
            tmux \
              set -g window-status-bell-style "fg=$on_warning,bg=$warning,bold,nounderscore" \; \
              set -g message-style "bg=$overlay,fg=$foreground" \; \
              set -g menu-style "bg=$overlay,fg=$foreground" \; \
              set -g menu-selected-style "bg=$accent,fg=$on_accent,bold" \; \
              set -g menu-border-style "bg=$overlay,fg=$overlay" \; \
              set -g popup-style "bg=$overlay,fg=$foreground" \; \
              set -g popup-border-style "bg=$overlay,fg=$overlay"
          fi'

          # Reorder windows when one gets deleted.
          set -g renumber-windows on

          # Don't display status line if only 1 window
          if -F "#{==:#{session_windows},1}" "set -g status off" "set -g status on"
          set-hook -g window-linked 'if -F "#{==:#{session_windows},1}" "set -g status off" "set -g status on"'
          set-hook -g window-unlinked 'if -F "#{==:#{session_windows},1}" "set -g status off" "set -g status on"'

          # It's 2025, ffs
          set-option -g history-limit 250000

          # M-Space brings out the menu
          bind-key -n M-Space display-menu\
              "New Session"                        S "command-prompt -p \"New Session:\" \"new-session -A -s '%%'\"" \
              "Kill Session"                       x "kill-session" \
              "Kill Other Session(s)"              X "kill-session -a" \
              "" \
              "New Window"                          new-window \
              "With directory"                      "new-window -c '#{pane_current_path}'" \
              "Kill Window"                        󰆴 "killw"  \
              "Choose Window"                      󰒅 choose-window \
              "Previous Window"                     previous-window \
              "Next Window"                         next-window \
              "Swap Window Left"                    "swap-window -t -1" \
              "Swap Window Right"                   "swap-window -t +1" \
              "Horizontal Split"                    "split-window -h" \
              "Vertical Split"                      "split-window -v"  \
              "" \
              "Layout Horizontal"                   "select-layout even-horizontal"  \
              "Layout Vertical"                     "select-layout even-vertical"  \
              "" \
              "Swap Pane Up"                       < "swap-pane -U" \
              "Swap Pane Down"                     > "swap-pane -D" \
              "Break Pane"                         t break-pane \
              "Join Pane"                          j "choose-window 'join-pane -h -s \"%%\"'" \
              "#{?window_zoomed_flag,Unzoom,Zoom}" z "resize-pane -Z" \
              ""\
              "Lazygit"                             "new-window -n Lazygit -c '#{pane_current_path}' 'lazygit'" \
              "Bottom"                              "new-window -n Bottom 'btm'"



          bind                                     h split-window -h
          bind                                     v split-window -v
          bind -n                              M-Tab last-window
          bind -n                                M-n select-pane -t :.+
          bind -n                                M-p select-pane -t :.-

          # Go to window with Alt+1-9
          bind -n                                M-1 selectw -t 1
          bind -n                                M-2 selectw -t 2
          bind -n                                M-3 selectw -t 3
          bind -n                                M-4 selectw -t 4
          bind -n                                M-5 selectw -t 5
          bind -n                                M-6 selectw -t 6
          bind -n                                M-7 selectw -t 7
          bind -n                                M-8 selectw -t 8
          bind -n                                M-9 selectw -t 9


          # Unbind
          unbind                                '"'
          unbind                                %
        '';
    };
  };
}
