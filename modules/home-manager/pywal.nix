{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.frogix.pywal;
  walCache = "${config.home.homeDirectory}/.cache/wal";

  pywal16-full = pkgs.pywal16.override {
    withColorthief = true;
    withColorz = true;
    withFastColorthief = true;
    withHaishoku = true;
    withModernColorthief = true;
  };

  # niri exits on a missing `include` — this lands in ${walCache}/niri-colors.kdl
  # whenever wal could not render (headless/foreign-terminal activation) so the
  # first niri session always starts. the first successful set-wal overwrites it.
  niriColorsFallback = pkgs.writeText "niri-colors-fallback.kdl" ''
    layout {
        background-color "#10121a"
        gaps 9
        focus-ring {
            active-color "#39424e"
            inactive-color "#00000000"
            urgent-color "#c75d5d"
            width 3
        }
        border {
            width 0
        }
        shadow {
            color "#00000050"
        }
    }
  '';

  # One file decides the rice's mode. Every consumer reads it:
  #   set-wal        -> pywal palette (light = `wal -l` + a contrast fix)
  #   qutebrowser    -> config.py at startup, ricelive.py when set-wal stamps
  #   vitrina/kitty  -> through the pywal cache (colors.json / colors-kitty.conf)
  #   GTK/Qt         -> through rice-sync (dconf keys + rendered settings files)
  # It only ever holds light or dark. The user's choice, which can also be
  # auto, is ricePreferenceFile; rice-mode resolves it into riceModeFile.
  riceModeFile = "${config.home.homeDirectory}/.config/rice/mode";
  ricePreferenceFile = "${config.home.homeDirectory}/.config/rice/preference";
  # Persists the active wallpaper path under ~/.config (which survives re-login
  # and impermanent reboots) so disabling shuffle in vitrina keeps the chosen
  # wallpaper across login, unlock, and DPMS resume.
  riceWallpaperFile = "${config.home.homeDirectory}/.config/rice/wallpaper";

  # pywal's -l palette gets the background/foreground right but keeps the
  # wallpaper's original accent hues, which were picked to sit on a dark
  # background. On a near-white bg the pale ones drop to ~1.3:1 (measured on
  # random /storage/Walls picks) — invisible focus rings, tab indicators and
  # terminal ANSI colors. Two repairs, then `wal -R` re-exports every template:
  #   color8        -> muted/secondary TEXT slot, floor 4.5:1
  #   color1-6,9-14 -> accent slots, floor 3.5:1 (blend toward black: keeps hue)
  # Foreground lands at ~9.9:1 on its own; nothing else is touched.
  modeFix = pkgs.writeText "wal-light-contrast.py" ''
    import json
    import sys

    path = sys.argv[1]
    with open(path) as f:
        data = json.load(f)

    bg = data["special"]["background"]
    fg = data["special"]["foreground"]
    slot = data["colors"]["color8"]


    def rgb(h):
        h = h.lstrip("#")
        return tuple(int(h[i:i + 2], 16) / 255 for i in (0, 2, 4))


    def lum(h):
        def chan(c):
            return c / 12.92 if c <= 0.03928 else ((c + 0.055) / 1.055) ** 2.4

        r, g, b = rgb(h)
        return 0.2126 * chan(r) + 0.7152 * chan(g) + 0.0722 * chan(b)


    def contrast(a, b):
        la, lb = lum(a), lum(b)
        hi, lo = max(la, lb), min(la, lb)
        return (hi + 0.05) / (lo + 0.05)


    def blend(a, b, t):
        ca, cb = rgb(a), rgb(b)
        return "#%02x%02x%02x" % tuple(
            round((ca[i] + (cb[i] - ca[i]) * t) * 255) for i in range(3))


    def raise_to(col, target, towards):
        fixed = col
        t = 0.0
        while contrast(bg, fixed) < target and t < 1.0:
            t += 0.05
            fixed = blend(col, towards, t)
        return fixed

    data["colors"]["color8"] = raise_to(slot, 4.5, fg)

    accents = ["color%d" % i for i in range(1, 7)] + \
              ["color%d" % i for i in range(9, 15)]
    for name in accents:
        data["colors"][name] = raise_to(data["colors"][name], 3.5, "#000000")

    with open(path, "w") as f:
        json.dump(data, f, indent=4)
  '';

  # Settings files that name a theme or icon variant. They are written for dark
  # mode; rice-sync renders them into the wal cache for the current mode and the
  # real config paths symlink there.
  modeFiles = {
    "qt5ct.conf" = qtctConf "qt5ct";
    "qt6ct.conf" = qtctConf "qt6ct";
  }
  // lib.optionalAttrs config.frogix.gtk.enable {
    "gtk3-settings.ini" = config.xdg.configFile."gtk-3.0/settings.ini".text;
    "gtk4-settings.ini" = config.xdg.configFile."gtk-4.0/settings.ini".text;
  };

  # point both qt config tools at fusion + the pywal scheme.
  qtctConf = name: ''
    [Appearance]
    style=fusion
    icon_theme=Papirus-Dark
    custom_palette=true
    color_scheme_path=${config.home.homeDirectory}/.config/${name}/colors/pywal.conf
    [Fonts]
    general="Maple Mono NF,10,-1,5,50,0,0,0,0,0"
    fixed="Maple Mono NF,10,-1,5,50,0,0,0,0,0"
  '';

  # rice-sync: make GTK and Qt match the mode file. Runs from set-wal and from
  # activation (the wal cache is wiped on impermanent hosts).
  rice-sync = pkgs.writeShellApplication {
    name = "rice-sync";
    runtimeInputs = with pkgs; [
      coreutils
      dconf
      gnused
    ];
    text = ''
      mode="dark"
      if [ -r "${riceModeFile}" ]; then
        mode="$(tr -d '[:space:]' < "${riceModeFile}")"
      fi
      if [ "$mode" = "light" ]; then
        gtk_theme="adw-gtk3" icons="Papirus-Light" prefer_dark=0
      else
        mode="dark"
        gtk_theme="adw-gtk3-dark" icons="Papirus-Dark" prefer_dark=1
      fi

      mkdir -p "${walCache}"
      render() {
        sed -e "s/adw-gtk3-dark/$gtk_theme/" -e "s/Papirus-Dark/$icons/" \
          -e "s/^\(gtk-application-prefer-dark-theme\)=.*/\1=$prefer_dark/" \
          "$1" > "${walCache}/$2"
      }
      ${lib.concatStrings (
        lib.mapAttrsToList (name: text: ''
          render ${pkgs.writeText name text} ${name}
        '') modeFiles
      )}
      # qt5ct/qt6ct watch their config directory, not the symlink targets, so
      # an entry appearing there is what makes running Qt apps re-read it.
      for dir in "${config.xdg.configHome}/qt5ct" "${config.xdg.configHome}/qt6ct"; do
        if [ -d "$dir" ]; then
          touch "$dir/.rice-sync" && rm -f "$dir/.rice-sync"
        fi
      done

      # activation can run without a session bus address; dconf needs one to
      # notify running apps.
      if [ -z "''${DBUS_SESSION_BUS_ADDRESS:-}" ]; then
        bus="''${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/bus"
        [ -S "$bus" ] || exit 0
        export DBUS_SESSION_BUS_ADDRESS="unix:path=$bus"
      fi
      # color-scheme is what the portal reports to libadwaita, chromium,
      # electron and firefox; running GTK3 apps follow gtk-theme. dconf
      # directly: gsettings without a schema dir silently does nothing.
      key=/org/gnome/desktop/interface
      dconf write $key/color-scheme "'prefer-$mode'" || true
      dconf write $key/gtk-theme "'$gtk_theme'" || true
      dconf write $key/icon-theme "'$icons'" || true
    '';
  };

  set-wal = (
    pkgs.writeShellApplication {
      name = "set-wal";
      runtimeInputs =
        with pkgs;
        [
          pywal16-full
          awww
          procps
          pywalfox-native
          glib # gsettings/glib runtime (kept for the pywalfox path)
          rice-sync
          python3
          coreutils
          gnused
        ]
        ++ lib.optionals config.frogix.niri.enable [ niri ]
        ++ lib.optionals config.frogix.tmux.enable [ tmux ]
        ++ lib.optionals config.frogix.emacs.enable [ config.programs.doom-emacs.emacs ];
      text = ''
        set -euo pipefail

        if [ "$#" -lt 1 ]; then
          echo "usage: set-wal <image-or-pywal-args...>" >&2
          exit 2
        fi

        if [ -f "$1" ]; then
          wall_file="${riceWallpaperFile}"
          mkdir -p "$(dirname "$wall_file")"
          printf '%s\n' "$1" > "$wall_file"
        fi

        mode_file="${riceModeFile}"
        mode="dark"
        if [ -r "$mode_file" ]; then
          mode="$(tr -d '[:space:]' < "$mode_file")"
        fi
        if [ "$mode" != "light" ]; then
          mode="dark"
        fi

        # dark palettes come from the k-means backend (frogix.pywal.darkBackend);
        # wal's background darkening muddies bright wallpapers. light mode always
        # uses wal — its derived background behaves there and modeFix expects it.
        if [ "$mode" = "light" ]; then
          wal_args=(--backend wal -l -n)
        else
          wal_args=(--backend ${cfg.darkBackend} -n)
        fi
        wal "''${wal_args[@]}" -i "$@" || true

        if [ "$mode" = "light" ]; then
          python3 ${modeFix} "$HOME/.cache/wal/colors.json" || true
          # -R re-exports every template (kitty, niri, gtk, qt, emacs, ...) from
          # the contrast-patched palette; -n leaves the wallpaper alone.
          wal -R -n -q || true
        fi

        # Fire independent consumer reloads in parallel so wallpaper / mode
        # switches feel immediate instead of serializing on qutebrowser IPC.
        pids=()
        (rice-sync || true) &
        pids+=($!)

        (awww img "$1" --transition-type any --transition-duration 2 --transition-fps 180 || true) &
        pids+=($!)

        ${lib.optionalString config.frogix.qutebrowser.enable ''
          # a running qutebrowser watches this file and applies just the changed
          # colours (qute-rice/ricelive.py); :config-source froze it for that.
          date +%s%N > "${walCache}/rice-stamp"
        ''}

        ${lib.optionalString config.frogix.niri.enable ''
          # niri only auto-reloads on config.kdl edits, not on this include.
          (
            niri_sock="''${NIRI_SOCKET:-}"
            if [ -z "$niri_sock" ]; then
              niri_dir="''${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
              for s in "$niri_dir"/niri.*.sock; do
                if [ -S "$s" ]; then
                  niri_sock="$s"
                  break
                fi
              done
            fi
            if [ -n "$niri_sock" ]; then
              NIRI_SOCKET="$niri_sock" niri msg action reload-config >/dev/null 2>&1 || true
            fi
          ) &
          pids+=($!)
        ''}

        # pywalfox only has a target when firefox exists; never abort set-wal
        # over it (set -e is on).
        (pywalfox update || true) &
        pids+=($!)

        ${lib.optionalString config.frogix.vesktop.enable ''
          # Vencord watches ~/.config/vesktop/themes/ with fs.watch (inotify),
          # which does not follow symlinks into ~/.cache/wal/. Bumping the
          # symlink mtime with touch -h emits an inotify event so a running
          # Vesktop hot-reloads the theme without clobbering HM's symlink.
          (
            theme="${config.xdg.configHome}/vesktop/themes/custom.css"
            if [ -L "$theme" ]; then
              touch -h "$theme" || true
            else
              mkdir -p "${config.xdg.configHome}/vesktop/themes"
              ln -sf "${walCache}/vesktop.css" "$theme" || true
            fi
          ) &
          pids+=($!)
        ''}

        (
          if command -v emacsclient >/dev/null 2>&1; then
            emacsclient --eval '(load-file "~/.config/emacs/pywal.el")' >/dev/null 2>&1 || true
          fi
        ) &
        pids+=($!)

        ${lib.optionalString config.frogix.tmux.enable ''
          # reload tmux's config so its run-shell re-sources the colors.sh wal
          # just regenerated; the status line, borders and modes then follow the
          # new wallpaper without restarting the server. re-sourcing the config
          # keeps the palette definition in one place (tmux.nix) instead of
          # duplicating it here. no server running is a silent no-op.
          (
            if command -v tmux >/dev/null 2>&1; then
              tmux source-file ${config.xdg.configHome}/tmux/tmux.conf >/dev/null 2>&1 || true
            fi
          ) &
          pids+=($!)
        ''}

        for pid in "''${pids[@]}"; do
          wait "$pid" || true
        done
      '';
    }
  );

  # rice-mode [light|dark|auto|toggle] — no argument prints the current mode.
  # Flips the marker and re-derives the palette from the wallpaper on screen.
  # auto follows frogix.daylight; toggle picks light or dark, leaving auto.
  # sync (the rice-auto timer) re-applies auto when day/night changed; resolve
  # (login) does the same without repainting, as set-wal runs right after.
  rice-mode = pkgs.writeShellApplication {
    name = "rice-mode";
    runtimeInputs = with pkgs; [
      coreutils
      findutils
      gnused
      set-wal
      config.frogix.daylight.package
    ];
    text = ''
      set -euo pipefail

      mode_file="${riceModeFile}"
      pref_file="${ricePreferenceFile}"
      current="dark"
      if [ -r "$mode_file" ]; then
        current="$(tr -d '[:space:]' < "$mode_file")"
      fi

      want="''${1:-}"
      case "$want" in
        "") echo "$current"; exit 0 ;;
        light|dark|auto) ;;
        sync|resolve)
          if [ ! -r "$pref_file" ] || [ "$(tr -d '[:space:]' < "$pref_file")" != "auto" ]; then
            exit 0
          fi
          ;;
        toggle)
          if [ "$current" = "light" ]; then
            want="dark"
          else
            want="light"
          fi
          ;;
        *)
          echo "usage: rice-mode [light|dark|auto|toggle|sync|resolve]" >&2
          exit 2
          ;;
      esac

      mkdir -p "$(dirname "$mode_file")"
      action="$want"
      case "$action" in
        light|dark|auto) printf '%s\n' "$want" > "$pref_file" ;;
      esac
      case "$action" in
        auto|sync|resolve)
          if [ "$(frogix-daylight)" = "day" ]; then want="light"; else want="dark"; fi
          [ "$want" != "$current" ] || exit 0
          ;;
      esac
      printf '%s\n' "$want" > "$mode_file"
      [ "$action" != "resolve" ] || exit 0

      wall=""
      if [ -r "${riceWallpaperFile}" ]; then
        wall="$(head -n1 "${riceWallpaperFile}")"
      fi
      if [ -z "$wall" ] || [ ! -f "$wall" ]; then
        wall="$(sed -n 's/.*"wallpaper": *"\(.*\)",*$/\1/p' "$HOME/.cache/wal/colors.json" 2>/dev/null | head -n1)"
      fi
      if [ -z "$wall" ] || [ ! -f "$wall" ]; then
        wall="$(find ${lib.escapeShellArg (toString config.frogix.wallpapersDir)} -type f | shuf -n 1)"
      fi
      set-wal "$wall"

      echo "rice mode: $want"
    '';
  };

  # wal-restore [login|unlock|repaint]
  # Reloads the wallpaper after login, unlock, or DPMS resume (awww-daemon drops
  # images on powered-off outputs). Respects the vitrina shuffle toggle and
  # frogix.pywal.cycleInterval:
  #   - login:   shuffle if enabled, else re-apply saved wallpaper via set-wal
  #   - unlock:  shuffle if enabled, else repaint saved wallpaper via awww img
  #   - repaint: always repaint saved wallpaper via awww img (never shuffles)
  wal-restore = pkgs.writeShellApplication {
    name = "wal-restore";
    runtimeInputs = with pkgs; [
      awww
      coreutils
      findutils
      gnugrep
      gnused
      rice-mode
      set-wal
    ];
    text = ''
      set -euo pipefail

      mode="''${1:-login}"

      shuffle_enabled() {
        # Static Nix knob: 0 disables periodic shuffle completely.
        local default_cycle="${toString cfg.cycleInterval}"
        if [ "$default_cycle" -le 0 ]; then
          return 1
        fi
        # Vitrina's runtime override drop-in (persisted in ~/.config, race-free
        # at login before systemd finishes activating timers.target).
        dropin="''${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user/wal-cycle.timer.d/override.conf"
        if [ -r "$dropin" ]; then
          grep -Eq '^OnUnitActiveSec=.+' "$dropin"
          return $?
        fi
        mins_file="''${XDG_STATE_HOME:-$HOME/.local/state}/vitrina-walcycle-mins"
        if [ -r "$mins_file" ]; then
          mins="$(tr -d '[:space:]' < "$mins_file")"
          [ -n "$mins" ] && [ "$mins" -gt 0 ] 2>/dev/null
          return $?
        fi
        return 0
      }

      saved_wallpaper() {
        local wall=""
        if [ -r "${riceWallpaperFile}" ]; then
          wall="$(head -n1 "${riceWallpaperFile}")"
        fi
        if [ -z "$wall" ] || [ ! -f "$wall" ]; then
          wall="$(sed -n 's/.*"wallpaper": *"\(.*\)",*$/\1/p' "$HOME/.cache/wal/colors.json" 2>/dev/null | head -n1)"
        fi
        if [ -n "$wall" ] && [ -f "$wall" ]; then
          printf '%s\n' "$wall"
          return 0
        fi
        return 1
      }

      random_wallpaper() {
        find ${lib.escapeShellArg (toString config.frogix.wallpapersDir)} -type f | shuf -n 1
      }

      case "$mode" in
        login)
          # auto mode: the saved mode may be from before the last sunrise/sunset
          rice-mode resolve || true
          if shuffle_enabled; then
            wall="$(random_wallpaper)"
          else
            wall="$(saved_wallpaper || random_wallpaper)"
          fi
          [ -n "$wall" ] && exec set-wal "$wall"
          ;;
        unlock)
          if shuffle_enabled; then
            wall="$(random_wallpaper)"
            [ -n "$wall" ] && exec set-wal "$wall"
          else
            wall="$(saved_wallpaper || random_wallpaper)"
            [ -n "$wall" ] || exit 0
            if [ -f "$HOME/.cache/wal/colors.json" ]; then
              exec awww img "$wall" --transition-type none
            else
              exec set-wal "$wall"
            fi
          fi
          ;;
        repaint)
          wall="$(saved_wallpaper || true)"
          [ -n "$wall" ] || exit 0
          exec awww img "$wall" --transition-type none
          ;;
        *)
          echo "usage: wal-restore [login|unlock|repaint]" >&2
          exit 2
          ;;
      esac
    '';
  };
in
{
  options.frogix.pywal.enable = lib.mkOption {
    type = lib.types.bool;
    default = config.frogix.enable;
    description = "pywal16 rice engine: set-wal, light mode and every consumer template";
  };

  options.frogix.pywal.darkBackend = lib.mkOption {
    type = lib.types.str;
    default = "colorz";
    description = ''
      Backend pywal uses to extract dark-mode palettes. Light mode always uses wal.

      wal derives the background by darkening the darkest quantized colour, which
      on bright or pastel wallpapers lands on murky desaturated tones (measured
      `#1f2921` on the bundled wallpaper, 2026-11-17). The k-means backends keep the
      background anchored near-black with bolder accents, so dark mode defaults to
      colorz. Must name a backend pywal16-full ships: wal, colorthief,
      fast_colorthief, modern_colorthief, haishoku or colorz.
    '';
  };

  options.frogix.pywal.cycleInterval = lib.mkOption {
    type = lib.types.int;
    default = 15;
    description = "minutes between wallpaper shuffles (0 = pick one at login and stay on it)";
  };

  config = lib.mkIf cfg.enable {

    # the knob must name a backend this module's pywal16-full actually provides;
    # anything else would fail silently inside set-wal's `|| true` and leave a
    # stale palette behind
    assertions = [
      {
        assertion = builtins.elem cfg.darkBackend [
          "wal"
          "colorthief"
          "fast_colorthief"
          "modern_colorthief"
          "haishoku"
          "colorz"
        ];
        message = "frogix.pywal.darkBackend: '${cfg.darkBackend}' is not a backend pywal16-full ships (wal, colorthief, fast_colorthief, modern_colorthief, haishoku, colorz)";
      }
    ];

    home.packages = [
      set-wal
      rice-mode
      wal-restore
    ];

    # auto appearance: a no-op unless the preference is auto and day/night
    # changed. Polling instead of a timer per sunrise keeps it right across
    # suspend and clock changes.
    systemd.user.services.rice-auto = {
      Unit.Description = "Follow daylight in the auto appearance mode";
      Service = {
        Type = "oneshot";
        ExecStart = "${lib.getExe rice-mode} sync";
      };
    };
    systemd.user.timers.rice-auto = {
      Unit.Description = "Check daylight for the auto appearance mode";
      Timer.OnCalendar = "*:0/5";
      Install.WantedBy = [ "timers.target" ];
    };

    # periodic wallpaper shuffle — the knob is the interval; 0 means the
    # timer (and service) are never installed and the login shuffle is it
    systemd.user.services.wal-cycle = lib.mkIf (cfg.cycleInterval > 0) {
      Service = {
        Type = "oneshot";
        # extracting a palette takes seconds of CPU; nobody is waiting for a
        # timed shuffle, so it only gets what other programs leave over
        Nice = 19;
        CPUWeight = "idle";
        IOSchedulingClass = "idle";
        ExecStart = lib.getExe (
          pkgs.writeShellApplication {
            name = "wal-cycle";
            runtimeInputs = [
              pkgs.coreutils
              pkgs.findutils
              set-wal
            ];
            text = ''
              wall="$(find ${lib.escapeShellArg (toString config.frogix.wallpapersDir)} -type f | shuf -n 1)"
              [ -n "$wall" ] || exit 0
              exec set-wal "$wall"
            '';
          }
        );
      };
    };

    systemd.user.timers.wal-cycle = lib.mkIf (cfg.cycleInterval > 0) {
      Timer = {
        OnBootSec = "${toString cfg.cycleInterval}min";
        OnUnitActiveSec = "${toString cfg.cycleInterval}min";
        Persistent = false;
      };
      Install = {
        WantedBy = [ "timers.target" ];
      };
    };

    # GTK recolor via home-manager's own extraCss slots — NOT manual
    # xdg.configFile gtk.css definitions. HM composes gtk-4.0/gtk.css as
    # (theme @import + extraCss), so the pywal override is guaranteed to load
    # AFTER the adw-gtk3-dark theme in cascade order. A competing manual
    # xdg.configFile."gtk-4.0/gtk.css" definition concatenates BEFORE the theme
    # import, which buries pywal (that was the bug) — never do that.
    # GTK3 layers ~/.config/gtk-3.0/gtk.css over the theme automatically.
    # rice-sync owns the gtk-theme and icon-theme dconf keys, which HM derives
    # from these two and would rewrite to dark on every activation. The names
    # stay in settings.ini through extraConfig, and gtk4/gtk2 still install
    # the packages.
    gtk.gtk3.theme = lib.mkIf config.frogix.gtk.enable null;
    gtk.gtk3.iconTheme = lib.mkIf config.frogix.gtk.enable null;
    gtk.gtk3.extraConfig = lib.mkIf config.frogix.gtk.enable {
      gtk-theme-name = config.gtk.theme.name;
      gtk-icon-theme-name = config.gtk.iconTheme.name;
    };
    gtk.gtk3.extraCss = ''
      @import url("file://${walCache}/gtk-colors.css");
    '';
    gtk.gtk4.extraCss = ''
      @import url("file://${walCache}/gtk-colors.css");
    '';

    xdg.configFile = {
      "gtk-3.0/settings.ini" = lib.mkIf config.frogix.gtk.enable {
        source = lib.mkForce (config.lib.file.mkOutOfStoreSymlink "${walCache}/gtk3-settings.ini");
      };
      "gtk-4.0/settings.ini" = lib.mkIf config.frogix.gtk.enable {
        source = lib.mkForce (config.lib.file.mkOutOfStoreSymlink "${walCache}/gtk4-settings.ini");
      };

      # Real GTK recolor: maps pywal palette onto the GTK named colors that
      # adw-gtk3 actually uses (theme_bg_color etc.) plus the libadwaita/
      # adwaita vars (window_bg_color, accent_bg_color...). plain colors.css only
      # defines --colorN vars nothing references, which is why "gtk not following
      # pywal". Exported by wal to ~/.cache/wal/gtk-colors.css on every set-wal.
      "wal/templates/gtk-colors.css".text = ''
        /* Generated by pywal — GTK/adwaita named colors. Loads AFTER the theme. */
        @define-color theme_bg_color {background};
        @define-color theme_fg_color {foreground};
        @define-color theme_base_color {background};
        @define-color theme_text_color {foreground};
        @define-color theme_selected_bg_color {color1};
        @define-color theme_selected_fg_color {foreground};
        @define-color insensitive_bg_color {color0};
        @define-color insensitive_fg_color {color8};
        @define-color insensitive_base_color {color0};
        @define-color theme_unfocused_bg_color {background};
        @define-color theme_unfocused_fg_color {color8};
        @define-color theme_unfocused_base_color {color0};
        @define-color theme_unfocused_selected_bg_color {color8};
        @define-color borders {color8};
        @define-color unfocused_borders {color0};
        @define-color warning_color {color3};
        @define-color error_color {color1};
        @define-color success_color {color2};

        /* libadwaita / adw-gtk3 vars */
        @define-color accent_bg_color {color1};
        @define-color accent_fg_color {background};
        @define-color accent_color {color1};
        @define-color window_bg_color {background};
        @define-color window_fg_color {foreground};
        @define-color view_bg_color {background};
        @define-color view_fg_color {foreground};
        @define-color headerbar_bg_color {background};
        @define-color headerbar_fg_color {foreground};
        @define-color headerbar_border_color {color8};
        @define-color card_bg_color {color0};
        @define-color card_fg_color {foreground};
        @define-color popover_bg_color {color0};
        @define-color popover_fg_color {foreground};
        @define-color dialog_bg_color {background};
        @define-color dialog_fg_color {foreground};
        @define-color sidebar_bg_color {color0};
        @define-color sidebar_fg_color {foreground};

        /* vitrina polish — match the quickshell island */
        headerbar, .titlebar {
            box-shadow: none;
            border-bottom: 1px solid alpha(@accent_color, 0.22);
        }

        button, entry, spinbutton, dropdown, menubutton > button, .card {
            border-radius: 10px;
        }

        popover > contents, popover.background {
            border-radius: 12px;
            border: 1px solid alpha(@accent_color, 0.22);
        }

        *:selected, *:selected:focus {
            background-color: alpha(@accent_color, 0.30);
            color: @theme_fg_color;
        }

        tooltip, tooltip.background {
            border-radius: 8px;
            border: 1px solid alpha(@accent_color, 0.22);
        }
      '';

      # rofi palette for the "vitrina" rofi theme (modules/home-manager/rofi-vitrina.rasi).
      # rasi has no alpha() function, so the soft variants are hex + 2-digit alpha,
      # which rofi parses as #RRGGBBAA.
      "wal/templates/rofi-colors.rasi".text = ''
        /* Generated by pywal — rofi palette for the vitrina theme */
        * {
            vt-bg: {background};
            vt-bg0: {color0};
            vt-fg: {foreground};
            vt-accent: {color1};
            vt-accent2: {color2};
            vt-muted: {color8};
            vt-accent-3d: {color1}3d;
            vt-accent-45: {color1}45;
            vt-accent-26: {color1}26;
            vt-accent-14: {color1}14;
            vt-fg-0a: {foreground}0a;
            vt-fg-14: {foreground}14;
        }
      '';

      # vitrina lock screen (hyprlock). the whole config is templated because
      # hyprlock has no colour-only include: niri.nix symlinks
      # ~/.config/hypr/hyprlock.conf at ${walCache}/hyprlock.conf.
      "wal/templates/hyprlock.conf".text = ''
        # vitrina lock screen — generated by pywal
        $vt_bg = rgba({background.strip}f2)
        $vt_scrim = rgba({background.strip}9e)
        $vt_fg = rgba({foreground.strip}ff)
        $vt_muted = rgba({color8.strip}ff)
        $vt_accent = rgba({color1.strip}ff)
        $vt_accent_soft = rgba({color1.strip}45)
        $vt_font = Maple Mono NF

        general {
            hide_cursor = true
            ignore_empty_input = true
        }

        animations {
            enabled = true
            bezier = easeOutQuint, 0.23, 1, 0.32, 1
            animation = fadeIn, 1, 4, easeOutQuint
            animation = fadeOut, 1, 4, easeOutQuint
            animation = inputFieldDots, 1, 2, easeOutQuint
        }

        # side screens: plain black
        background {
            monitor =
            color = rgba(000000ff)
        }

        # main screen: the current wallpaper, untouched
        background {
            monitor = ${config.frogix.screens.main}
            path = {wallpaper}
            blur_passes = 0
        }

        # slight dim so the card separates from the wallpaper
        shape {
            monitor = ${config.frogix.screens.main}
            size = 100%, 100%
            color = $vt_scrim
            rounding = 0
            position = 0, 0
        }

        shape {
            monitor = ${config.frogix.screens.main}
            size = 470, 300
            color = $vt_bg
            rounding = 22
            border_size = 1
            border_color = rgba({color1.strip}66)
            position = 0, 0
        }

        label {
            monitor = ${config.frogix.screens.main}
            text = cmd[update:1000] date +"%H:%M"
            font_family = $vt_font
            font_size = 56
            color = $vt_fg
            position = 0, 62
        }

        label {
            monitor = ${config.frogix.screens.main}
            text = cmd[update:60000] date +"%A %-d %B"
            font_family = $vt_font
            font_size = 13
            color = rgba({foreground.strip}b3)
            position = 0, -6
        }

        input-field {
            monitor = ${config.frogix.screens.main}
            size = 340, 50
            position = 0, -84
            rounding = 12
            outline_thickness = 1
            inner_color = rgba({foreground.strip}0a)
            outer_color = $vt_accent_soft
            check_color = $vt_accent
            fail_color = rgba({color2.strip}ff)
            font_color = $vt_fg
            font_family = $vt_font
            placeholder_text = Password
            fade_on_empty = false
        }
      '';

      "wal/templates/niri-colors.kdl".text = ''
        layout {
          background-color "{background}"
          gaps 9
          focus-ring {
              active-color "{color1}"
              inactive-color "#00000000"
              urgent-color "{color7}"
              width 3
          }
          border {
              width 0
          }
          shadow {
              color "{background}80"
          }
        }
      '';

      "wal/templates/colors-kitty.conf".text = ''
        foreground         {foreground}
        background         {background}
        cursor             {cursor}

        active_tab_foreground     {background}
        active_tab_background     {foreground}
        inactive_tab_foreground   {foreground}
        inactive_tab_background   {background}

        active_border_color   {foreground}
        inactive_border_color {background}
        bell_border_color     {color1}

        color0       {color0}
        color8       {color8}
        color1       {color1}
        color9       {color9}
        color2       {color2}
        color10      {color10}
        color3       {color3}
        color11      {color11}
        color4       {color4}
        color12      {color12}
        color5       {color5}
        color13      {color13}
        color6       {color6}
        color14      {color14}
        color7       {color7}
        color15      {color15}
      '';

      # Vitrina Discord theme — standalone pywal template with automatic
      # horizontal/vertical layout switching (modules/home-manager/vesktop-vitrina.css).
      "wal/templates/vesktop.css".source = ./vesktop-vitrina.css;
      # qt5ct / qt6ct palette (fusion style + custom colors).
      # exported by wal to ~/.cache/wal/qt-colors.conf on every set-wal run,
      # then symlinked into both qt5ct/colors/ and qt6ct/colors/ below.
      # 21 entries = qpalette roles: windowtext, button, light, midlight,
      # dark, mid, text, brighttext, buttontext, base, window, shadow,
      # highlight, highlightedtext, link, linkvisited, alternatebase,
      # norole, tooltipbase, tooltiptext, placeholdertext.
      "wal/templates/qt-colors.conf".text = ''
        [ColorScheme]
        active_colors={foreground}, {color0}, {color8}, {color8}, {color0}, {color8}, {foreground}, {color15}, {foreground}, {background}, {background}, {color0}, {color1}, {background}, {color6}, {color5}, {color0}, {background}, {color0}, {foreground}, {color8}
        disabled_colors={color8}, {color0}, {color8}, {color8}, {color0}, {color8}, {color8}, {color15}, {color8}, {background}, {background}, {color0}, {color8}, {color8}, {color8}, {color8}, {color0}, {background}, {color0}, {color8}, {color8}
        inactive_colors={foreground}, {color0}, {color8}, {color8}, {color0}, {color8}, {foreground}, {color15}, {foreground}, {background}, {background}, {color0}, {color1}, {background}, {color6}, {color5}, {color0}, {background}, {color0}, {foreground}, {color8}
      '';

      "wal/templates/emacs.el".text =
        #elisp
        ''
          (setq doom-font (font-spec :family "Maple Mono NF" :size 14))
          (setq doom-variable-pitch-font (font-spec :family "Noto Sans" :size 14))
          (setq nerd-icons-font-family "Maple Mono NF")
          (setq doom-symbol-font (font-spec :family "Maple Mono NF"))

          (set-face-attribute 'font-lock-comment-face nil :slant 'italic)
          (set-face-attribute 'font-lock-function-name-face nil :slant 'italic)
          (set-face-attribute 'font-lock-variable-name-face nil :slant 'italic)

          (defun frogix/apply-pywal-theme ()
            (custom-set-faces!
              `(default                              :background "{background}" :foreground "{foreground}")
              `(region                               :background "{color8}")
              `(hl-line                              :background "{color0}")
              `(solaire-default-face                 :background "{background}")
              `(solaire-hl-line-face                 :background "{color0}")
              `(solaire-mode-line-face               :background "{color0}")
              `(solaire-mode-line-inactive-face      :background "{background}")
              `(mode-line                            :background "{color0}"   :foreground "{foreground}")
              `(mode-line-inactive                   :background "{background}" :foreground "{color8}")
              '(doom-modeline-buffer-file            :background unspecified)
              '(doom-modeline-buffer-path            :background unspecified)
              '(doom-modeline-buffer-modified        :background unspecified)
              '(doom-modeline-project-dir            :background unspecified)
              '(doom-modeline-info                   :background unspecified)
              '(doom-modeline-warning                :background unspecified)
              `(minibuffer-prompt                    :foreground "{color4}")
              `(font-lock-keyword-face               :foreground "{color5}")
              `(font-lock-type-face                  :foreground "{color3}")
              `(font-lock-constant-face              :foreground "{color9}")
              `(font-lock-string-face                :foreground "{color2}")
              `(font-lock-comment-face               :foreground "{color8}")
              `(font-lock-variable-name-face         :foreground "{color1}")
              `(font-lock-function-name-face         :foreground "{color4}")))

          (defvar frogix/font-reloaded nil)

          (defun frogix/apply-pywal-theme-to-frame (frame)
            (with-selected-frame frame
              (unless frogix/font-reloaded
                (setq frogix/font-reloaded t)
                (doom/reload-font))
              (frogix/apply-pywal-theme)))
          (add-hook 'after-make-frame-functions #'frogix/apply-pywal-theme-to-frame)
          (add-hook 'doom-load-theme-hook #'frogix/apply-pywal-theme)

          ;; doom-one is a dark theme: faces the palette above does not
          ;; cover stay unreadable on a light background, so swap the base too.
          (let* ((bg "{background}")
                 (light (> (+ (string-to-number (substring bg 1 3) 16)
                              (string-to-number (substring bg 3 5) 16)
                              (string-to-number (substring bg 5 7) 16))
                           382))
                 (want (if light 'doom-one-light 'doom-one)))
            (when (and (memq doom-theme '(doom-one doom-one-light))
                       (not (eq doom-theme want)))
              (setq doom-theme want)
              ;; at startup doom loads doom-theme itself
              (when custom-enabled-themes
                (mapc #'disable-theme custom-enabled-themes)
                (load-theme want t))))

          (when doom-theme
            (run-hooks 'doom-load-theme-hook))

        '';

      "emacs/pywal.el".source = config.lib.file.mkOutOfStoreSymlink "${walCache}/emacs.el";
      "vesktop/themes/custom.css" = lib.mkIf config.frogix.vesktop.enable {
        source = config.lib.file.mkOutOfStoreSymlink "${walCache}/vesktop.css";
      };
      "hypr/hyprlock.conf".source = config.lib.file.mkOutOfStoreSymlink "${walCache}/hyprlock.conf";

      # symlink the wal output straight in; rice-sync tells running apps.
      "qt5ct/colors/pywal.conf".source = config.lib.file.mkOutOfStoreSymlink "${walCache}/qt-colors.conf";
      "qt6ct/colors/pywal.conf".source = config.lib.file.mkOutOfStoreSymlink "${walCache}/qt-colors.conf";

      "qt5ct/qt5ct.conf".source = config.lib.file.mkOutOfStoreSymlink "${walCache}/qt5ct.conf";
      "qt6ct/qt6ct.conf".source = config.lib.file.mkOutOfStoreSymlink "${walCache}/qt6ct.conf";
    };

    home.activation.seedPywal = lib.hm.dag.entryAfter [ "linkGeneration" "dconfSettings" ] ''
      run mkdir -p "${walCache}"
      if [ ! -e "${walCache}/colors.sh" ]; then
        # the seed is mode-aware so a dark-mode host never boots with a wal
        # palette: light seeds with wal -l, dark seeds with darkBackend (the
        # first set-wal regenerates both from the real wallpaper anyway).
        verboseEcho "Seeding pywal cache from the bundled wallpaper"
        seed_mode="dark"
        if [ -r "${riceModeFile}" ]; then
          seed_mode="$(tr -d '[:space:]' < "${riceModeFile}")"
        fi
        if [ "$seed_mode" = "light" ]; then
          run env -i HOME="$HOME" TERM=xterm-256color ${pywal16-full}/bin/wal --backend wal -l -i ${./wallpaper.png} -n -q || true
        else
          run env -i HOME="$HOME" TERM=xterm-256color ${pywal16-full}/bin/wal --backend ${cfg.darkBackend} -i ${./wallpaper.png} -n -q || true
        fi
      else
        verboseEcho "Refreshing pywal templates from the existing cache"
        run env -i HOME="$HOME" TERM=xterm-256color ${pywal16-full}/bin/wal -R -n -q || true
      fi
      run ${lib.getExe rice-sync} || true
      # niri refuses to start if its included file is missing — wal can fail
      # here (rebuild from a foreign terminal, headless switch), so land a
      # neutral fallback before the first session ever runs.
      if [ ! -e "${walCache}/niri-colors.kdl" ]; then
        verboseEcho "Writing neutral niri colors fallback"
        run cp ${niriColorsFallback} "${walCache}/niri-colors.kdl"
      fi
    '';

    # an empty wallpapers dir means set-wal has nothing to pick and vitrina
    # waits on colors.json forever. copy the bundled wallpaper in while the
    # dir holds no files — hosts with a real collection (ratholomew's
    # /storage/Walls) or a deliberately deleted wallpaper.png stay untouched.
    home.activation.seedWallpaper = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      run mkdir -p "${config.frogix.wallpapersDir}"
      if [ -z "$(find "${config.frogix.wallpapersDir}" -type f -print -quit)" ]; then
        verboseEcho "Seeding wallpapers dir with the bundled wallpaper"
        run cp "${./wallpaper.png}" "${config.frogix.wallpapersDir}/wallpaper.png"
      fi
    '';

  };
}
