{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.frogix.pywal;
  look = config.frogix.look;
  px = toString;
  apps = import ./pywal-apps.nix { inherit config lib pkgs; };
  walCache = "${config.home.homeDirectory}/.cache/wal";
  # where set-wal prepares a palette before anything can see it
  walNext = "${walCache}-next";

  # frogix's own backend, see the header of pywal-frogix.py. pywal only loads
  # backends from inside its package and has no plugin path, hence the patch.
  # It also caches palettes per backend name, so the cache version carries the
  # file's hash: otherwise an edited engine keeps serving its old palettes.
  frogixBackend = ./pywal-frogix.py;

  # Colours with one job each, on top of pywal's 16; pywal-frogix.py documents
  # them. Every backend gets them, and any template can use them by name.
  roles = [
    "sunken"
    "line"
    "raised"
    "overlay"
    "border"
    "selection"
    "on_selection"
    "subtle"
    "faint"
    "accent"
    "on_accent"
    "accent_soft"
    "second"
    "on_second"
    "second_bg"
    "on_second_bg"
    "third"
    "error"
    "on_error"
    "warning"
    "on_warning"
    "success"
    "on_success"
    "info"
    "on_info"
  ];
  rolesJson = lib.concatMapStrings (name: ",\n        \"${name}\": \"{${name}}\"") roles;

  pywal16-full =
    (pkgs.pywal16.override {
      withColorthief = true;
      withColorz = true;
      withFastColorthief = true;
      withHaishoku = true;
      withModernColorthief = true;
    }).overrideAttrs
      (old: {
        postPatch = (old.postPatch or "") + ''
          cp ${frogixBackend} pywal/backends/frogix.py
          substituteInPlace pywal/settings.py --replace-fail \
            '__cache_version__ = "' \
            '__cache_version__ = "${builtins.substring 0 8 (builtins.hashFile "sha256" frogixBackend)}-'
          # keep the roles a backend returns ...
          substituteInPlace pywal/colors.py --replace-fail \
            '        colors = colors_to_dict(colors, img)' \
            '        roles = getattr(colors, "roles", {})
                  colors = colors_to_dict(colors, img)
                  colors["special"].update(roles)'
          # ... derive them for backends that return none ...
          substituteInPlace pywal/export.py --replace-fail \
            '    all_colors = {' \
            '    from .backends.frogix import with_roles
              colors = with_roles(colors)
              all_colors = {'
          # ... and save them where wal -R and vitrina read the palette
          substituteInPlace pywal/templates/colors.json --replace-fail \
            '"cursor": "{cursor}"' ${lib.escapeShellArg ''"cursor": "{cursor}"${rolesJson}''}
        '';
        propagatedBuildInputs = (old.propagatedBuildInputs or [ ]) ++ [
          pkgs.python3.pkgs.numpy
          pkgs.python3.pkgs.pillow
        ];
      });

  backends = [
    "wal"
    "colorthief"
    "fast_colorthief"
    "modern_colorthief"
    "haishoku"
    "colorz"
    "frogix"
  ];
  backendAssertion = name: {
    assertion = builtins.elem cfg.${name} backends;
    message = "frogix.pywal.${name}: '${cfg.${name}}' is not a backend pywal16-full ships (${lib.concatStringsSep ", " backends})";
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

  # For every light backend but frogix, which sets its own contrast.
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

    # the roles came from the unfixed colours; wal -R derives them again
    keep = ("background", "foreground", "cursor")
    data["special"] = {k: data["special"][k] for k in keep}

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
    general="${look.uiFont},11,-1,5,57,0,0,0,0,0"
    fixed="${look.monoFont},10,-1,5,50,0,0,0,0,0"
  '';

  # rice-sync: make GTK and Qt match the mode file. Runs from set-wal and from
  # activation (the wal cache is wiped on impermanent hosts).
  # see the header of wallpaper/pick.py
  wal-pick = pkgs.writeShellApplication {
    name = "wal-pick";
    text = ''
      export FROGIX_WALLPAPERS="''${FROGIX_WALLPAPERS_DIR:-${toString config.frogix.wallpapersDir}}"
      export FROGIX_MATCH_MODE=${if cfg.matchMode then "1" else "0"}
      exec ${pkgs.python3.withPackages (ps: [ ps.pillow ])}/bin/python3 ${./wallpaper/pick.py} "$@"
    '';
  };

  rice-sync = pkgs.writeShellApplication {
    name = "rice-sync";
    runtimeInputs = with pkgs; [
      coreutils
      dconf
      findutils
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

      # folder icons in the accent. toolkits only re-read an icon theme when its
      # name changes, so two names take turns; the same palette keeps its theme.
      if [ -r "${walCache}/roles.sh" ]; then
        # shellcheck disable=SC1091
        . "${walCache}/roles.sh"
        current="" stamp=""
        if [ -r "${walCache}/icons/current" ]; then
          read -r current stamp < "${walCache}/icons/current" || true
        fi
        # shellcheck disable=SC2154
        want="$accent$on_accent$icons-${builtins.baseNameOf apps.folderIcons}"
        if [ "$want" != "$stamp" ] || [ ! -d "${walCache}/icons/$current" ]; then
          if [ "$current" = "frogix-a" ]; then current="frogix-b"; else current="frogix-a"; fi
          dir="${walCache}/icons/$current"
          rm -rf "''${dir:?}"
          mkdir -p "$dir"
          cp -r --no-preserve=mode ${apps.folderIcons}/. "$dir"
          back="$(printf '#%02x%02x%02x' $((16#''${accent:1:2} * 76 / 100)) $((16#''${accent:3:2} * 76 / 100)) $((16#''${accent:5:2} * 76 / 100)))"
          find "$dir" -type f -exec sed -i -e "s/@front@/$accent/g" -e "s/@back@/$back/g" \
            -e "s/@glyph@/$on_accent/g" -e "s/@paper@/#e4e4e4/g" \
            -e "s/@name@/$current/" -e "s/@base@/$icons/" {} +
          printf '%s %s\n' "$current" "$want" > "${walCache}/icons/current"
        fi
        icons="$current"
      fi

      # same trick for GTK: running apps read a theme again when its name changes,
      # but never their own gtk.css. so the colours are part of the theme.
      if [ -r "${walCache}/gtk-colors.css" ]; then
        current="" stamp=""
        if [ -r "${walCache}/themes/current" ]; then
          read -r current stamp < "${walCache}/themes/current" || true
        fi
        want="$(md5sum < "${walCache}/gtk-colors.css" | cut -c1-32)-$gtk_theme"
        if [ "$want" != "$stamp" ] || [ ! -d "${walCache}/themes/$current" ]; then
          if [ "$current" = "frogix-a" ]; then current="frogix-b"; else current="frogix-a"; fi
          dir="${walCache}/themes/$current"
          mkdir -p "$dir/gtk-3.0" "$dir/gtk-4.0"
          printf '[Desktop Entry]\nType=X-GNOME-Metatheme\nName=%s\n' "$current" > "$dir/index.theme"
          for v in 3.0 4.0; do
            cp "${walCache}/gtk-colors.css" "$dir/gtk-$v/colors.css"
            # GTK asks for gtk-dark.css when an app prefers dark
            for css in gtk.css gtk-dark.css; do
              printf '@import url("file://%s/gtk-%s/gtk.css");\n@import url("colors.css");\n' \
                "${pkgs.adw-gtk3}/share/themes/$gtk_theme" "$v" > "$dir/gtk-$v/$css"
            done
          done
          printf '%s %s\n' "$current" "$want" > "${walCache}/themes/current"
        fi
        gtk_theme="$current"
      fi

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

      # these two only load themes from their own folder, and watch it, so they
      # get a copy instead of a link. pick "frogix" once in the app's settings.
      if [ -d "${config.xdg.configHome}/herdr-app" ] && [ -r "${walCache}/herdr.json" ]; then
        mkdir -p "${config.xdg.configHome}/herdr-app/themes"
        cat "${walCache}/herdr.json" > "${config.xdg.configHome}/herdr-app/themes/frogix.json"
      fi
      if [ -d "${config.xdg.configHome}/feishin" ] && [ -r "${walCache}/feishin.json" ]; then
        mkdir -p "${config.xdg.configHome}/feishin/Themes"
        sed "s/@mode@/$mode/" "${walCache}/feishin.json" > "${config.xdg.configHome}/feishin/Themes/frogix.json"
      fi

      # Firefox names its profile folders itself, so the links can't be
      # home.file entries. a stylesheet someone wrote by hand is left alone.
      for prefs in "$HOME"/.mozilla/firefox/*/prefs.js "${config.xdg.configHome}"/mozilla/firefox/*/prefs.js; do
        [ -e "$prefs" ] || continue
        chrome="$(dirname "$prefs")/chrome"
        mkdir -p "$chrome"
        for part in Chrome Content; do
          css="$chrome/user$part.css"
          if [ ! -e "$css" ] && [ ! -L "$css" ]; then
            ln -s "${walCache}/firefox-''${part,,}.css" "$css"
          fi
        done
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

  # finds niri for scripts that run outside its session (timers, activation)
  niriSocket = ''
    if [ -z "''${NIRI_SOCKET:-}" ]; then
      for s in "''${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"/niri.*.sock; do
        if [ -S "$s" ]; then
          export NIRI_SOCKET="$s"
          break
        fi
      done
    fi
  '';

  # rice-apply: move the palette set-wal prepared into place and tell every
  # running app. Visible the moment it starts, so it is short and does nothing
  # that can be done beforehand; vitrina hides it behind a picture of the screen.
  rice-apply = pkgs.writeShellApplication {
    name = "rice-apply";
    runtimeInputs =
      with pkgs;
      [
        awww
        coreutils
        findutils
        procps
        pywalfox-native
        rice-sync
        util-linux
      ]
      ++ lib.optionals config.frogix.niri.enable [ niri ]
      ++ lib.optionals config.frogix.tmux.enable [ tmux ]
      ++ lib.optionals config.frogix.emacs.enable [ config.programs.doom-emacs.emacs ];
    text = ''
      [ -r "${walNext}/colors.json" ] || exit 1
      mkdir -p "${walCache}"

      # wait for a palette that is still being written
      exec 9> "${walNext}/lock"
      flock -w 2 9 || true
      find "${walNext}" -maxdepth 1 -type f ! -name lock -exec cp -t "${walCache}" {} +
      flock -u 9

      pids=()
      # each app gets a moment, but none can hold up the rest
      tell() {
        (timeout 1.5 "$@" > /dev/null 2>&1 || true) &
        pids+=($!)
      }

      tell rice-sync
      # the wave or the fade over the screen is the transition
      if [ -s "${walCache}/wal" ]; then
        (awww img "$(head -n1 "${walCache}/wal")" --transition-type none || true) &
        pids+=($!)
      fi
      # the login screen wears the last theme (modules/system/display.nix). it
      # can't read a home folder, so it gets copies
      login="/var/lib/frogix-login"
      if [ -w "$login" ] && [ -r "${walCache}/login.conf" ]; then
        (
          cp "$(head -n1 "${walCache}/wal")" "$login/.picture" && chmod 644 "$login/.picture" && mv "$login/.picture" "$login/picture"
          install -m 644 "${walCache}/login.conf" "$login/.theme.conf" && mv "$login/.theme.conf" "$login/theme.conf"
        ) > /dev/null 2>&1 &
        pids+=($!)
      fi
      # open terminals, kitty and X resources, the way pywal does it itself
      tell ${pkgs.python3.interpreter} ${pkgs.writeText "wal-reload.py" ''
        import sys

        sys.path.insert(0, "${pywal16-full}/${pkgs.python3.sitePackages}")
        from pywal import reload, sequences, theme
        from pywal.settings import CACHE_DIR

        sequences.send(theme.file(CACHE_DIR + "/colors.json"))
        reload.env(tty_reload=False)
      ''}

        ${lib.optionalString config.frogix.qutebrowser.enable ''
          # a running qutebrowser watches this file and applies just the changed
          # colours (qute-rice/ricelive.py); :config-source froze it for that.
          date +%s%N > "${walCache}/rice-stamp"
        ''}

        ${lib.optionalString config.frogix.niri.enable ''
          # niri only auto-reloads on config.kdl edits, not on this include.
          ${niriSocket}
          tell niri msg action reload-config
        ''}

        # only has a target when Firefox runs with the pywalfox extension
        tell pywalfox update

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

        if command -v emacsclient > /dev/null 2>&1; then
          tell emacsclient --eval '(load-file "~/.config/emacs/pywal.el")'
        fi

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
  };

  # set-wal <image>: works out the palette on the side, then changes the whole
  # desktop in one go. RICE_STYLE=fade is for changes nobody asked for.
  set-wal = pkgs.writeShellApplication {
    name = "set-wal";
    runtimeInputs =
      with pkgs;
      [
        coreutils
        python3
        pywal16-full
        rice-apply
        util-linux
      ]
      ++ lib.optionals config.frogix.niri.enable [ niri ]
      ++ lib.optionals config.frogix.vitrina.enable [ quickshell ];
    text = ''
      if [ "$#" -lt 1 ]; then
        echo "usage: set-wal <image-or-pywal-args...>" >&2
        exit 2
      fi

      if [ -f "$1" ]; then
        wall_file="${riceWallpaperFile}"
        mkdir -p "$(dirname "$wall_file")"
        printf '%s\n' "$1" > "$wall_file"
      fi

      mode="dark"
      if [ -r "${riceModeFile}" ]; then
        mode="$(tr -d '[:space:]' < "${riceModeFile}")"
      fi

      # frogix.pywal.darkBackend / lightBackend. -s -t -e: rice-apply does the
      # telling, once everything is ready.
      if [ "$mode" = "light" ]; then
        wal_args=(--backend ${cfg.lightBackend} -l)
      else
        mode="dark"
        wal_args=(--backend ${cfg.darkBackend})
      fi

      # palettes already worked out are shared with plain `wal`
      mkdir -p "${walNext}" "${walCache}/schemes"
      ln -sfn "${walCache}/schemes" "${walNext}/schemes"
      export PYWAL_CACHE_DIR="${walNext}"

      exec 9> "${walNext}/lock"
      flock 9
      if ! wal "''${wal_args[@]}" -n -s -t -e -q -i "$@"; then
        echo "set-wal: no palette for $1, keeping the current colours" >&2
        # still show the picture that was asked for
        if [ -f "$1" ]; then printf '%s' "$1" > "${walNext}/wal"; fi
      ${lib.optionalString (cfg.lightBackend != "frogix") ''
        elif [ "$mode" = "light" ]; then
          # the second run renders every template from the repaired palette
          python3 ${modeFix} "${walNext}/colors.json" && wal -R -n -s -t -e -q || true
      ''}
      fi
      flock -u 9
      exec 9>&-
      unset PYWAL_CACHE_DIR

      ${lib.optionalString config.frogix.vitrina.enable ''
        # see vitrina/ThemeWave.qml. it runs rice-apply when the screen is covered
        if [ "$(timeout 2 quickshell ipc --any-display -p "${config.xdg.configHome}/vitrina" call vitrina retheme \
          "''${RICE_STYLE:-wave}" "$(command -v rice-apply)" 2> /dev/null)" = "ok" ]; then
          exit 0
        fi
      ''}
      ${lib.optionalString config.frogix.niri.enable ''
        # no shell running: niri can at least hold the screen and cross-fade
        ${niriSocket}
        niri msg action do-screen-transition --delay-ms 400 > /dev/null 2>&1 || true
      ''}
      rice-apply
    '';
  };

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
        wall="$(wal-pick || true)"
      fi
      # sunrise and sunset are not something you clicked
      if [ "$action" = "sync" ]; then export RICE_STYLE=fade; fi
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
      wal-pick
    ];
    text = ''
      set -euo pipefail

      mode="''${1:-login}"
      export RICE_STYLE=fade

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
        wal-pick || true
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
    default = "frogix";
    description = ''
      Backend pywal uses to extract dark-mode palettes.

      frogix is this repo's own engine. It takes only the hues from the wallpaper
      and sets lightness itself: the background is equally dark for every
      wallpaper, everything is readable, and the terminal gets 12 different
      colours that match their names, so red is always a red.

      The others follow the wallpaper more literally. The k-means ones, such as
      colorz, keep the background near black; wal can turn murky on bright or
      pastel wallpapers.

      Must name a backend pywal16-full ships: wal, colorthief, fast_colorthief,
      modern_colorthief, haishoku, colorz or frogix.
    '';
  };

  options.frogix.pywal.lightBackend = lib.mkOption {
    type = lib.types.str;
    default = "frogix";
    description = ''
      Backend pywal uses to extract light-mode palettes. Takes the same names as
      `frogix.pywal.darkBackend`. Accents from every backend but frogix are
      darkened afterwards until they are readable on the light background.
    '';
  };

  options.frogix.pywal.matchMode = lib.mkOption {
    type = lib.types.bool;
    default = true;
    description = ''
      shuffle to wallpapers that suit the current mode: darker pictures in dark
      mode, brighter ones in light mode. Wallpapers you pick yourself are never
      affected
    '';
  };

  options.frogix.pywal.cycleInterval = lib.mkOption {
    type = lib.types.int;
    default = 15;
    description = "minutes between wallpaper shuffles (0 = pick one at login and stay on it)";
  };

  config = lib.mkIf cfg.enable {

    # the knobs must name a backend this module's pywal16-full actually provides;
    # anything else would fail silently inside set-wal's `|| true` and leave a
    # stale palette behind
    assertions = [
      (backendAssertion "darkBackend")
      (backendAssertion "lightBackend")
    ];

    home.packages = [
      # shadows the plain pywal16 from frogix.packages, which knows neither the
      # frogix backend nor the roles the templates below use
      pywal16-full
      set-wal
      rice-mode
      wal-pick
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
              set-wal
              wal-pick
            ];
            text = ''
              wall="$(wal-pick || true)"
              [ -n "$wall" ] || exit 0
              RICE_STYLE=fade exec set-wal "$wall"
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
    gtk.gtk4.extraCss = ''
      @import url("file://${walCache}/gtk-colors.css");
    '';

    xdg.configFile = apps.templates // {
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
        @define-color theme_selected_bg_color {accent};
        @define-color theme_selected_fg_color {on_accent};
        @define-color insensitive_bg_color {line};
        @define-color insensitive_fg_color {faint};
        @define-color insensitive_base_color {line};
        @define-color theme_unfocused_bg_color {background};
        @define-color theme_unfocused_fg_color {subtle};
        @define-color theme_unfocused_base_color {background};
        @define-color theme_unfocused_selected_bg_color {selection};
        @define-color theme_unfocused_selected_fg_color {on_selection};
        @define-color borders {border};
        @define-color unfocused_borders {border};

        /* libadwaita / adw-gtk3 vars */
        @define-color accent_bg_color {accent};
        @define-color accent_fg_color {on_accent};
        @define-color accent_color {accent};
        @define-color error_bg_color {error};
        @define-color error_fg_color {on_error};
        @define-color error_color {error};
        @define-color destructive_bg_color {error};
        @define-color destructive_fg_color {on_error};
        @define-color destructive_color {error};
        @define-color warning_bg_color {warning};
        @define-color warning_fg_color {on_warning};
        @define-color warning_color {warning};
        @define-color success_bg_color {success};
        @define-color success_fg_color {on_success};
        @define-color success_color {success};
        @define-color window_bg_color {background};
        @define-color window_fg_color {foreground};
        @define-color view_bg_color {background};
        @define-color view_fg_color {foreground};
        @define-color headerbar_bg_color {raised};
        @define-color headerbar_fg_color {foreground};
        @define-color headerbar_backdrop_color {background};
        @define-color headerbar_border_color {border};
        @define-color card_bg_color {raised};
        @define-color card_fg_color {foreground};
        @define-color popover_bg_color {overlay};
        @define-color popover_fg_color {foreground};
        @define-color dialog_bg_color {overlay};
        @define-color dialog_fg_color {foreground};
        @define-color sidebar_bg_color {sunken};
        @define-color sidebar_fg_color {foreground};
        @define-color sidebar_backdrop_color {sunken};

        /* shape, from frogix.look */
        headerbar, .titlebar {
            box-shadow: none;
            border-bottom: none;
        }

        button, entry, spinbutton, dropdown > button, combobox button {
            border-radius: ${px look.radius.control}px;
            transition: background-color 140ms ease, box-shadow 140ms ease;
        }

        .card, list.boxed-list, frame > border {
            border-radius: ${px look.radius.card}px;
            box-shadow: none;
        }

        popover > contents, popover.background, menu, .menu {
            border-radius: ${px look.radius.card}px;
            border: none;
        }

        menuitem, modelbutton, row, .navigation-sidebar > row {
            border-radius: ${px look.radius.control}px;
        }

        row:selected, treeview.view:selected, .navigation-sidebar > row:selected,
        .sidebar .view:selected, menuitem:hover {
            background-color: {accent};
            color: {on_accent};
        }

        paned > separator {
            background-color: transparent;
        }

        tooltip, tooltip.background {
            border-radius: ${px look.radius.control}px;
            border: none;
        }
      '';

      # vitrina lock screen (hyprlock). the whole config is templated because
      # hyprlock has no colour-only include: niri.nix symlinks
      # ~/.config/hypr/hyprlock.conf at ${walCache}/hyprlock.conf.
      "wal/templates/login.conf".text = ''
        [General]
        Background="{background}"
        Foreground="{foreground}"
        Accent="{accent}"
        AccentText="{on_accent}"
        Field="{raised}"
        Error="{error}"
        Picture="/var/lib/frogix-login/picture"
      '';
      "wal/templates/hyprlock.conf".text = ''
        # vitrina lock screen — generated by pywal
        $vt_scrim = rgba({background.strip}8c)
        $vt_fg = rgba({foreground.strip}ff)
        $vt_accent = rgba({accent.strip}ff)
        $vt_font = ${look.uiFont}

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

        label {
            monitor = ${config.frogix.screens.main}
            text = cmd[update:1000] date +"%H:%M"
            font_family = $vt_font ExtraBold
            font_size = 130
            color = $vt_fg
            position = 0, 150
            shadow_passes = 0
        }

        label {
            monitor = ${config.frogix.screens.main}
            text = cmd[update:60000] date +"%A %-d %B"
            font_family = $vt_font
            font_size = 22
            color = $vt_fg
            position = 0, 40
        }

        input-field {
            monitor = ${config.frogix.screens.main}
            size = 320, 58
            position = 0, -70
            rounding = -1
            outline_thickness = 3
            inner_color = rgba({raised.strip}ff)
            outer_color = rgba({raised.strip}ff)
            check_color = $vt_accent
            fail_color = rgba({error.strip}ff)
            font_color = $vt_fg
            font_family = $vt_font
            placeholder_text = Password
            fade_on_empty = false
        }
      '';

      "wal/templates/niri-colors.kdl".text = ''
        layout {
          background-color "{background}"
          gaps ${px look.gap}
          focus-ring {
              active-color "{accent}"
              inactive-color "#00000000"
              urgent-color "{error}"
              width 3
          }
          border {
              width 0
          }
          shadow {
              on
              softness 36
              spread 2
              offset x=0 y=8
              color "#00000066"
          }
        }
      '';

      "wal/templates/colors-kitty.conf".text = ''
        foreground         {foreground}
        background         {background}
        cursor             {cursor}

        cursor_text_color  {background}
        url_color          {accent}

        selection_foreground {on_selection}
        selection_background {selection}

        tab_bar_background        {sunken}
        active_tab_foreground     {on_accent}
        active_tab_background     {accent}
        inactive_tab_foreground   {subtle}
        inactive_tab_background   {sunken}

        active_border_color   {accent}
        inactive_border_color {border}
        bell_border_color     {warning}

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

      # the roles as shell variables, for tmux.nix
      "wal/templates/roles.sh".text = lib.concatMapStrings (name: "${name}='{${name}}'\n") roles;

      # Vitrina Discord theme — standalone pywal template with automatic
      # horizontal/vertical layout switching (modules/home-manager/vesktop-vitrina.css).
      "wal/templates/vesktop.css".text =
        builtins.replaceStrings
          [
            "--vt-gap:       6px;"
            "--vt-radius:    16px;"
            "--vt-radius-sm: 14px;"
            "--vt-radius: 16px;"
            "'Nunito'"
            "'Maple Mono NF'"
          ]
          [
            "--vt-gap:       ${px look.gap}px;"
            "--vt-radius:    ${px look.radius.window}px;"
            "--vt-radius-sm: ${px look.radius.control}px;"
            "--vt-radius: ${px look.radius.window}px;"
            "'${look.uiFont}'"
            "'${look.monoFont}'"
          ]
          (builtins.readFile ./vesktop-vitrina.css);
      # qt5ct / qt6ct palette (fusion style + custom colors).
      # exported by wal to ~/.cache/wal/qt-colors.conf on every set-wal run,
      # then symlinked into both qt5ct/colors/ and qt6ct/colors/ below.
      # 21 entries = qpalette roles: windowtext, button, light, midlight,
      # dark, mid, text, brighttext, buttontext, base, window, shadow,
      # highlight, highlightedtext, link, linkvisited, alternatebase,
      # norole, tooltipbase, tooltiptext, placeholdertext.
      "wal/templates/qt-colors.conf".text = ''
        [ColorScheme]
        active_colors={foreground}, {raised}, {raised}, {raised}, {sunken}, {border}, {foreground}, {foreground}, {foreground}, {background}, {background}, {background}, {accent}, {on_accent}, {info}, {third}, {line}, {background}, {overlay}, {foreground}, {faint}
        disabled_colors={faint}, {raised}, {raised}, {raised}, {sunken}, {border}, {faint}, {faint}, {faint}, {background}, {background}, {background}, {border}, {subtle}, {faint}, {faint}, {line}, {background}, {overlay}, {faint}, {faint}
        inactive_colors={foreground}, {raised}, {raised}, {raised}, {sunken}, {border}, {foreground}, {foreground}, {foreground}, {background}, {background}, {background}, {selection}, {on_selection}, {info}, {third}, {line}, {background}, {overlay}, {foreground}, {faint}
      '';

      "wal/templates/emacs.el".text =
        #elisp
        ''
          (setq doom-font (font-spec :family "Maple Mono NF" :size 14))
          (setq doom-variable-pitch-font (font-spec :family "${look.uiFont}" :size 15))
          (setq nerd-icons-font-family "Maple Mono NF")
          (setq doom-symbol-font (font-spec :family "Maple Mono NF"))

          (set-face-attribute 'font-lock-comment-face nil :slant 'italic)
          (set-face-attribute 'font-lock-function-name-face nil :slant 'italic)
          (set-face-attribute 'font-lock-variable-name-face nil :slant 'italic)

          ;; the same breathing room as kitty's window_padding_width
          (setf (alist-get 'internal-border-width default-frame-alist) ${px look.padding})
          (dolist (frame (frame-list))
            (when (display-graphic-p frame)
              (set-frame-parameter frame 'internal-border-width ${px look.padding})))

          (defun frogix/apply-pywal-theme ()
            (custom-set-faces!
              `(default                              :background "{background}" :foreground "{foreground}")
              `(cursor                               :background "{accent}")
              `(region                               :background "{selection}")
              `(hl-line                              :background "{line}")
              `(solaire-default-face                 :background "{sunken}")
              `(solaire-hl-line-face                 :background "{line}")
              `(solaire-mode-line-face               :background "{raised}")
              `(solaire-mode-line-inactive-face      :background "{sunken}")
              `(mode-line                            :background "{raised}" :foreground "{foreground}" :family "${look.uiFont}" :box (:line-width 8 :color "{raised}"))
              `(mode-line-active                     :background "{raised}" :foreground "{foreground}" :family "${look.uiFont}" :box (:line-width 8 :color "{raised}"))
              `(mode-line-inactive                   :background "{background}" :foreground "{faint}" :family "${look.uiFont}" :box (:line-width 8 :color "{background}"))
              `(fringe                               :background "{background}")
              `(internal-border                      :background "{background}")
              `(window-divider                       :foreground "{border}")
              `(window-divider-first-pixel           :foreground "{background}")
              `(window-divider-last-pixel            :foreground "{background}")
              `(tooltip                              :background "{overlay}" :foreground "{foreground}")
              `(company-tooltip                      :background "{raised}" :foreground "{foreground}")
              `(company-tooltip-selection            :background "{accent}" :foreground "{on_accent}")
              `(company-tooltip-common               :foreground "{accent}")
              `(vertico-current                      :background "{selection}" :foreground "{on_selection}")
              `(magit-section-highlight              :background "{raised}")
              `(isearch                              :background "{accent}" :foreground "{on_accent}")
              `(lazy-highlight                       :background "{second_bg}" :foreground "{on_second_bg}")
              `(line-number                          :foreground "{faint}")
              `(line-number-current-line             :foreground "{accent}")
              `(vertical-border                      :background "{border}" :foreground "{border}")
              '(doom-modeline-buffer-file            :background unspecified)
              '(doom-modeline-buffer-path            :background unspecified)
              '(doom-modeline-buffer-modified        :background unspecified)
              '(doom-modeline-project-dir            :background unspecified)
              '(doom-modeline-info                   :background unspecified)
              '(doom-modeline-warning                :background unspecified)
              `(error                                :foreground "{error}")
              `(warning                              :foreground "{warning}")
              `(success                              :foreground "{success}")
              `(link                                 :foreground "{info}")
              `(minibuffer-prompt                    :foreground "{accent}")
              `(font-lock-keyword-face               :foreground "{accent}")
              `(font-lock-type-face                  :foreground "{third}")
              `(font-lock-constant-face              :foreground "{second}")
              `(font-lock-string-face                :foreground "{second}")
              `(font-lock-comment-face               :foreground "{faint}")
              `(font-lock-variable-name-face         :foreground "{foreground}")
              `(font-lock-function-name-face         :foreground "{accent_soft}")))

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

      "bottom/bottom.toml" = lib.mkIf config.programs.bottom.enable {
        source = lib.mkForce (config.lib.file.mkOutOfStoreSymlink "${walCache}/bottom.toml");
      };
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

    # rendered by wal instead of home-manager, so they follow the wallpaper
    home.file = lib.mkIf config.programs.starship.enable {
      ${config.programs.starship.configPath}.source = lib.mkForce (
        config.lib.file.mkOutOfStoreSymlink "${walCache}/starship.toml"
      );
    };
    xdg.dataFile =
      lib.genAttrs [ "icons/frogix-a" "icons/frogix-b" "themes/frogix-a" "themes/frogix-b" ]
        (name: {
          source = config.lib.file.mkOutOfStoreSymlink "${walCache}/${name}";
        });
    home.sessionVariables = {
      FZF_DEFAULT_OPTS_FILE = "${walCache}/fzfrc";
    }
    // lib.optionalAttrs config.programs.lazygit.enable {
      # later files win; lazygit refuses to start if a listed one is missing
      LG_CONFIG_FILE = lib.concatStringsSep "," (
        lib.optional (config.programs.lazygit.settings != { }) "${config.xdg.configHome}/lazygit/config.yml"
        ++ [ "${walCache}/lazygit.yml" ]
      );
    };

    home.activation.seedPywal = lib.hm.dag.entryAfter [ "linkGeneration" "dconfSettings" ] ''
      run mkdir -p "${walCache}"
      if [ ! -e "${walCache}/colors.sh" ]; then
        # the seed is mode-aware so a dark-mode host never boots with a wal
        # palette: light seeds with lightBackend, dark seeds with darkBackend (the
        # first set-wal regenerates both from the real wallpaper anyway).
        verboseEcho "Seeding pywal cache from the bundled wallpaper"
        seed_mode="dark"
        if [ -r "${riceModeFile}" ]; then
          seed_mode="$(tr -d '[:space:]' < "${riceModeFile}")"
        fi
        if [ "$seed_mode" = "light" ]; then
          run env -i HOME="$HOME" TERM=xterm-256color ${pywal16-full}/bin/wal --backend ${cfg.lightBackend} -l -i ${./wallpaper.png} -n -q || true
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
