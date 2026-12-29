{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.frogix.pywal;

  # vitrina/Glint.qml for GTK: a light crossing the selected row
  gtkGlint = lib.optionalString (config.frogix.look.idleMotion && !config.frogix.look.reduceMotion) ''
    row:selected {
        background-image: linear-gradient(90deg, transparent, alpha(white, 0.3), transparent);
        background-repeat: no-repeat;
        background-size: 45% 100%;
        background-position: -90% 0;
        animation: frogix-glint 12s ease-in-out infinite;
    }
    @keyframes frogix-glint {
        0% { background-position: -90% 0; }
        9% { background-position: 190% 0; }
        100% { background-position: 190% 0; }
    }
  '';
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
        gaps ${px look.gap}
        focus-ring {
            width ${px look.focusRingWidth}
            active-gradient from="#7aa2f7" to="#bbca7f" angle=135 relative-to="workspace-view" in="oklab"
            inactive-color "#00000000"
            urgent-color "#c75d5d"
        }
        border {
            off
        }
        shadow {
            off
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

  # Pre-decode static wallpapers to an uncompressed BMP off-screen in set-wal
  # so `awww img` behind ThemeWave skips PNG zlib decompression (~590ms -> ~30ms
  # on 4K PNGs). Animated GIFs/WebPs are skipped so animations keep playing.
  walPredecode = pkgs.writeText "wal-predecode.py" ''
    import sys
    from PIL import Image

    src, dst, stamp = sys.argv[1], sys.argv[2], sys.argv[3]
    if src.lower().endswith(".gif"):
        sys.exit(0)
    with Image.open(src) as im:
        if getattr(im, "is_animated", False):
            sys.exit(0)
        im.convert("RGB").save(dst, format="BMP")
    with open(stamp, "w") as f:
        f.write(src)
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

  # point both qt config tools at Fusion + the pywal scheme + vitrina QSS.
  # qt5ct/qt6ct read stylesheets under [Interface] (not [Appearance]), and
  # Fusion is case-sensitive (lowercase "fusion" falls back to Windows style).
  qtctConf = name: ''
    [Appearance]
    style=Fusion
    icon_theme=Papirus-Dark
    custom_palette=true
    color_scheme_path=${config.home.homeDirectory}/.config/${name}/colors/pywal.conf
    [Interface]
    stylesheets=${walCache}/qt-style.qss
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
      FROGIX_MATCH_MODE=0
      if [ "$(${lib.getExe config.frogix.settings.package} get pywal.matchMode)" = true ]; then FROGIX_MATCH_MODE=1; fi
      export FROGIX_MATCH_MODE
      exec ${pkgs.python3.withPackages (ps: [ ps.pillow ])}/bin/python3 ${./wallpaper/pick.py} "$@"
    '';
  };

  # see the header of wallpaper/precache.py
  wal-precache = pkgs.writeShellApplication {
    name = "wal-precache";
    runtimeInputs = with pkgs; [
      imagemagick
      systemd
    ];
    text = ''
      export FROGIX_WALLPAPERS="''${FROGIX_WALLPAPERS_DIR:-${toString config.frogix.wallpapersDir}}"
      export FROGIX_DARK_BACKEND="${cfg.darkBackend}"
      export FROGIX_LIGHT_BACKEND="${cfg.lightBackend}"
      exec ${
        pkgs.python3.withPackages (ps: [ (ps.toPythonModule pywal16-full) ])
      }/bin/python3 ${./wallpaper/precache.py} "$@"
    '';
  };

  rice-sync = pkgs.writeShellApplication {
    name = "rice-sync";
    runtimeInputs = with pkgs; [
      coreutils
      dconf
      diffutils
      findutils
      gnused
      util-linux
    ];
    text = ''
      stage_only=0
      src_dir="${walCache}"
      if [ "''${1:-}" = "--stage" ] && [ -n "''${2:-}" ]; then
        stage_only=1
        src_dir="$2"
      fi

      mkdir -p "${walCache}"
      # Serialize concurrent syncs (e.g. rice-mode followed immediately by set-wal)
      # so frogix-a / frogix-b alternation and dconf writes never race.
      exec 8> "${walCache}/sync.lock"
      flock -w 5 8 || true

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

      # folder icons in the accent. toolkits only re-read an icon theme when its
      # name changes, so two names take turns; the same palette keeps its theme.
      if [ -r "$src_dir/roles.sh" ]; then
        # shellcheck disable=SC1091
        . "$src_dir/roles.sh"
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
      theme_stamp=""
      if [ -r "$src_dir/gtk-colors.css" ]; then
        current="" stamp=""
        if [ -r "${walCache}/themes/current" ]; then
          read -r current stamp < "${walCache}/themes/current" || true
        fi
        gtk4_src="$src_dir/gtk4-colors.css"
        [ -r "$gtk4_src" ] || gtk4_src="$src_dir/gtk-colors.css"
        want="$(cat "$src_dir/gtk-colors.css" "$gtk4_src" | md5sum | cut -c1-32)-$gtk_theme"
        theme_stamp="$want"
        # When applying (not staging), ensure the target slot differs from what
        # GTK3 currently holds in dconf if the palette changed since last apply.
        live_theme=""
        applied_stamp=""
        if [ "$stage_only" -eq 0 ]; then
          if [ -z "''${DBUS_SESSION_BUS_ADDRESS:-}" ]; then
            bus="''${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/bus"
            [ -S "$bus" ] && export DBUS_SESSION_BUS_ADDRESS="unix:path=$bus"
          fi
          live_theme="$(dconf read /org/gnome/desktop/interface/gtk-theme 2>/dev/null | tr -d "'" || true)"
          [ -r "${walCache}/themes/applied" ] && read -r applied_stamp < "${walCache}/themes/applied" || true
        fi
        need_rebuild=0
        if [ "$want" != "$stamp" ] || [ ! -d "${walCache}/themes/$current" ]; then
          need_rebuild=1
        elif [ "$stage_only" -eq 0 ] && [ "$want" != "$applied_stamp" ] && [ "$current" = "$live_theme" ]; then
          need_rebuild=1
        fi
        if [ "$need_rebuild" -eq 1 ]; then
          if [ "$stage_only" -eq 0 ] && [ -n "$live_theme" ]; then
            if [ "$live_theme" = "frogix-a" ]; then current="frogix-b"; else current="frogix-a"; fi
          else
            if [ "$current" = "frogix-a" ]; then current="frogix-b"; else current="frogix-a"; fi
          fi
          dir="${walCache}/themes/$current"
          mkdir -p "$dir/gtk-3.0" "$dir/gtk-4.0"
          printf '[Desktop Entry]\nType=X-GNOME-Metatheme\nName=%s\n' "$current" > "$dir/index.theme"
          cp "$src_dir/gtk-colors.css" "$dir/gtk-3.0/colors.css"
          cp "$gtk4_src" "$dir/gtk-4.0/colors.css"
          for v in 3.0 4.0; do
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

      # --stage builds the inactive frogix-{a,b} icon & GTK theme directories
      # off-screen before ThemeWave covers the display; rice-apply then hits the
      # stamp cache and only runs the fast dconf/settings updates.
      [ "$stage_only" -eq 0 ] || exit 0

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

      ${lib.optionalString config.frogix.vesktop.enable ''
        # Sync Vesktop's palette into quickCss.css if it hasn't been written yet
        # (e.g. on activation). rice-apply writes it directly in parallel so
        # cmp avoids a duplicate write during theme switches.
        if [ -r "${walCache}/vesktop-colors.css" ]; then
          quickcss="${config.xdg.configHome}/vesktop/settings/quickCss.css"
          mkdir -p "$(dirname "$quickcss")"
          if ! cmp -s "${walCache}/vesktop-colors.css" "$quickcss" 2>/dev/null; then
            cat "${walCache}/vesktop-colors.css" > "$quickcss" || true
          fi
        fi
      ''}

      # these two only load themes from their own folder, and watch it, so they
      # get a copy instead of a link. pick "frogix" once in the app's settings.
      if [ -d "${config.xdg.configHome}/herdr-app" ] && [ -r "${walCache}/herdr.json" ]; then
        mkdir -p "${config.xdg.configHome}/herdr-app/themes"
        cat "${walCache}/herdr.json" > "${config.xdg.configHome}/herdr-app/themes/frogix.json"
      fi
      if [ -d "${config.xdg.configHome}/feishin" ] && [ -r "${walCache}/feishin.json" ]; then
        mkdir -p "${config.xdg.configHome}/feishin/Themes"
        tmp_feishin="${config.xdg.configHome}/feishin/Themes/.frogix.json.tmp"
        sed "s/@mode@/$mode/" "${walCache}/feishin.json" > "$tmp_feishin"
        if ! cmp -s "$tmp_feishin" "${config.xdg.configHome}/feishin/Themes/frogix.json" 2>/dev/null; then
          mv -f "$tmp_feishin" "${config.xdg.configHome}/feishin/Themes/frogix.json"
        else
          rm -f "$tmp_feishin"
        fi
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
      prev_scheme="$(dconf read $key/color-scheme 2>/dev/null | tr -d "'" || true)"
      prev_applied=""
      [ -r "${walCache}/themes/applied" ] && read -r prev_applied < "${walCache}/themes/applied" || true

      # libadwaita ignores gtk-theme and accent-color for reloading user CSS
      # (~/.config/gtk-4.0/gtk.css); it only reloads when color-scheme flips.
      # On a same-mode palette change, briefly pulse color-scheme so running
      # GTK4/libadwaita apps re-read the new gtk4-colors.css (which already
      # pins the new dark/light window bg, avoiding a white flash).
      if [ -n "$theme_stamp" ] && [ "$theme_stamp" != "$prev_applied" ] && [ "$prev_scheme" = "prefer-$mode" ]; then
        if [ "$mode" = "dark" ]; then other="light"; else other="dark"; fi
        dconf write $key/color-scheme "'prefer-$other'" || true
        sleep 0.04
      fi

      dconf write $key/color-scheme "'prefer-$mode'" || true
      dconf write $key/gtk-theme "'$gtk_theme'" || true
      dconf write $key/icon-theme "'$icons'" || true
      # Hide CSD titlebar close/min/max buttons — Niri owns window management.
      dconf write /org/gnome/desktop/wm/preferences/button-layout "':'" || true
      if [ -n "$theme_stamp" ]; then
        mkdir -p "${walCache}/themes"
        printf '%s\n' "$theme_stamp" > "${walCache}/themes/applied"
      fi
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
      find "${walNext}" -maxdepth 1 -type f ! -name lock ! -name 'wallpaper.bmp' ! -name 'wallpaper.bmp.src' -exec cp -t "${walCache}" {} +
      flock -u 9

      ${lib.optionalString config.frogix.vesktop.enable ''
        # Vencord reloads themes/ files by rewriting an @import URL with a new
        # ?v= timestamp, which unloads custom.css until the async fetch returns
        # and re-triggers every @keyframes animation (a visible flash).
        # quickCss.css is watched in-place and applied synchronously to a
        # <style> tag's textContent, so updating only the CSS variables there
        # recolours Vesktop atomically without ever unloading custom.css.
        # Write it synchronously first (<1 ms) before rice-sync or slower
        # subshells so Vesktop starts repainting ahead of ThemeWave's 35 ms
        # lead-in and never races with rice-sync's fallback copy.
        if [ -r "${walCache}/vesktop-colors.css" ]; then
          quickcss="${config.xdg.configHome}/vesktop/settings/quickCss.css"
          mkdir -p "$(dirname "$quickcss")"
          cat "${walCache}/vesktop-colors.css" > "$quickcss" || true
        fi
      ''}

      pids=()
      # each app gets a moment, but none can hold up the rest
      tell() {
        (timeout 1.5 "$@" > /dev/null 2>&1 || true) &
        pids+=($!)
      }

      tell rice-sync
      # Wallpaper swap: when ThemeWave runs the circular shader over the screen
      # (RICE_STYLE=wave), swap instantaneously behind the cover using the
      # pre-decoded BMP staged by set-wal so even 4K PNGs land before the wave
      # passes over them. Automatic switches (RICE_STYLE=fade) fade live.
      if [ -s "${walCache}/wal" ]; then
        wall="$(head -n1 "${walCache}/wal")"
        awww_src="$wall"
        if [ -r "${walNext}/wallpaper.bmp" ] && [ -r "${walNext}/wallpaper.bmp.src" ] \
          && [ "$(cat "${walNext}/wallpaper.bmp.src")" = "$wall" ]; then
          awww_src="${walNext}/wallpaper.bmp"
        fi
        if [ "''${RICE_STYLE:-wave}" = "fade" ]; then
          tell awww img "$awww_src" --transition-type fade --transition-duration 0.45 --transition-fps 60
        else
          tell awww img "$awww_src" --transition-type none --filter Bilinear
        fi
      fi
      # the login screen wears the last theme (modules/system/display.nix). it
      # can't read a home folder, so it gets copies; fire-and-forget so copying
      # a large wallpaper never holds up the live screen transition.
      login="/var/lib/frogix-login"
      if [ -w "$login" ] && [ -r "${walCache}/login.conf" ]; then
        (
          cp "$(head -n1 "${walCache}/wal")" "$login/.picture" && chmod 644 "$login/.picture" && mv "$login/.picture" "$login/picture"
          install -m 644 "${walCache}/login.conf" "$login/.theme.conf" && mv "$login/.theme.conf" "$login/theme.conf"
        ) > /dev/null 2>&1 &
      fi
      # send pywal's pre-rendered OSC sequences directly to open terminals,
      # plus OSC 4 slots 248-255 for the OKLCH role colours (raised, error,
      # accent, on_accent, second, third, subtle, border) used by live-recolouring
      # prompts/TUIs (starship, tmux, fzf), and signal kitty to reload
      # colors-kitty.conf (~3ms vs ~170ms spawning python).
      # NixOS wraps kitty as .kitty-wrapped, so signal both comm names.
      (
        role_seq=""
        if [ -r "${walCache}/roles.sh" ]; then
          # shellcheck disable=SC1091
          . "${walCache}/roles.sh"
          # shellcheck disable=SC2154
          role_seq="$(printf '\033]4;248;%s\007\033]4;249;%s\007\033]4;250;%s\007\033]4;251;%s\007\033]4;252;%s\007\033]4;253;%s\007\033]4;254;%s\007\033]4;255;%s\007' \
            "$raised" "$error" "$accent" "$on_accent" "$second" "$third" "$subtle" "$border")"
        fi
        if [ -r "${walCache}/sequences" ]; then
          for tty in /dev/pts/[0-9]*; do
            if [ -w "$tty" ]; then
              { cat "${walCache}/sequences"; printf '%s' "$role_seq"; } > "$tty" 2>/dev/null || true
            fi
          done
        fi
        pkill -USR1 -x kitty 2>/dev/null || true
        pkill -USR1 -x .kitty-wrapped 2>/dev/null || true
      ) &
      pids+=($!)

        ${lib.optionalString config.frogix.qutebrowser.enable ''
          # a running qutebrowser watches this file and applies just the changed
          # colours (qute-rice/ricelive.py); :config-source froze it for that.
          date +%s%N > "${walCache}/rice-stamp"
        ''}

        ${lib.optionalString config.frogix.niri.enable ''
          # niri only auto-reloads on config.kdl edits, not on this include.
          ${niriSocket}
          tell niri msg action load-config-file
        ''}

        # only has a target when Firefox runs with the pywalfox extension;
        # fire-and-forget so a slow pgrep or browser never delays completion.
        (
          if pgrep -f firefox > /dev/null 2>&1; then
            timeout 1.5 pywalfox update > /dev/null 2>&1 || true
          fi
        ) &

        # guard with pgrep so socket-activated Emacs isn't booted just to theme;
        # NixOS wraps emacs as .emacs-<version>-wrapped (truncated in /proc/comm).
        # Fire-and-forget so Doom theme swaps never hold up the live switch.
        if command -v emacsclient > /dev/null 2>&1 && (pgrep -x emacs > /dev/null 2>&1 || pgrep -f '/\.?emacs(-[0-9][^ /]*-wrapped)?( |$)' > /dev/null 2>&1); then
          (timeout 4 emacsclient --eval '(load-file "~/.config/emacs/pywal.el")' > /dev/null 2>&1 || true) &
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
        rice-sync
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

      # Pre-build the next frogix-{a,b} folder icon and GTK theme directories
      # off-screen so rice-apply doesn't spend transition time copying SVGs.
      rice-sync --stage "${walNext}" || true

      # Pre-decode static wallpapers to an uncompressed BMP off-screen while the
      # desktop is still live so `awww img` behind ThemeWave skips PNG zlib
      # decompression (~590ms -> ~30ms on 4K PNGs).
      rm -f "${walNext}/wallpaper.bmp" "${walNext}/wallpaper.bmp.src"
      if [ -s "${walNext}/wal" ]; then
        next_wall="$(head -n1 "${walNext}/wal")"
        if [ -f "$next_wall" ]; then
          ${pkgs.python3.withPackages (ps: [ ps.pillow ])}/bin/python3 ${walPredecode} \
            "$next_wall" "${walNext}/wallpaper.bmp" "${walNext}/wallpaper.bmp.src" \
            || rm -f "${walNext}/wallpaper.bmp" "${walNext}/wallpaper.bmp.src"
        fi
      fi

      # Automatic changes (shuffle timer, sunrise/sunset, login) apply live
      # without covering the screen: awww fades the wallpaper and Vitrina/apps
      # recolour smoothly in place.
      if [ "''${RICE_STYLE:-wave}" = "fade" ]; then
        RICE_STYLE=fade rice-apply
        exit 0
      fi

      ${lib.optionalString config.frogix.vitrina.enable ''
        # see vitrina/ThemeWave.qml: wipes the whole desktop with the circular
        # wave shader, starting immediately without waiting on background apps.
        if [ "$(timeout 2 quickshell ipc --any-display -p "${config.xdg.configHome}/vitrina" call vitrina retheme \
          "''${RICE_STYLE:-wave}" "$(command -v rice-apply)" 2> /dev/null)" = "ok" ]; then
          exit 0
        fi
      ''}
      RICE_STYLE="''${RICE_STYLE:-wave}" rice-apply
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
      libnotify
    ];
    text = ''
      set -euo pipefail

      # set when the configuration has decided, see settings.nix
      locked="${lib.optionalString config.frogix.settings.knobs."pywal.mode".locked cfg.mode}"
      mode_file="${riceModeFile}"
      pref_file="${ricePreferenceFile}"
      current="dark"
      if [ -r "$mode_file" ]; then
        current="$(tr -d '[:space:]' < "$mode_file")"
      fi

      chosen="$locked"
      if [ -z "$chosen" ] && [ -r "$pref_file" ]; then
        chosen="$(tr -d '[:space:]' < "$pref_file")"
      elif [ -z "$chosen" ]; then
        # never chosen: stay as it is, or start with the default
        chosen="${cfg.mode}"
        if [ -r "$mode_file" ] && [ "$chosen" != "auto" ]; then chosen="$current"; fi
      fi

      want="''${1:-}"
      case "$want" in
        "") echo "$current"; exit 0 ;;
        light|dark|auto) ;;
        sync|resolve) ;;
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
        light|dark|auto)
          if [ -n "$locked" ]; then
            echo "frogix.pywal.mode is set in the configuration" >&2
            notify-send -a Settings "Light and dark are set in your configuration" "frogix.pywal.mode" || true
            exit 1
          fi
          printf '%s\n' "$want" > "$pref_file"
          chosen="$want"
          ;;
        *) if [ -n "$locked" ]; then printf '%s\n' "$locked" > "$pref_file"; fi ;;
      esac
      want="$chosen"
      if [ "$want" = "auto" ]; then
        if [ "$(frogix-daylight)" = "day" ]; then want="light"; else want="dark"; fi
      fi
      case "$action" in
        auto|sync|resolve) if [ "$want" = "$current" ] && [ -r "$mode_file" ]; then exit 0; fi ;;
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
        ${
          if config.frogix.settings.knobs."pywal.cycleInterval".locked then
            ''
              return 0
            ''
          else
            ''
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
            ''
        }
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
  options.frogix.pywal.enable =
    lib.mkOption {
      type = lib.types.bool;
      default = config.frogix.enable;
      description = "pywal16 rice engine: set-wal, light mode and every consumer template";
    }
    // {
      ui = {
        displayName = "Wallpaper colours";
        summary = "Theme apps from the wallpaper";
        area = "Theme and wallpaper";
        category = "Appearance";
      };
    };

  options.frogix.pywal.darkBackend =
    lib.mkOption {
      type = lib.types.str;
      default = "frogix";
      description = ''
        Backend pywal uses to extract dark-mode palettes.

        The frogix engine keeps backgrounds dark with a hint of the wallpaper's
        shadow colour. It samples six colours from the wallpaper and adjusts
        their lightness for contrast. Each colour goes into the closest available
        terminal slot, so a blue wallpaper can give every slot a shade of blue.
        Status indicators keep their usual colours.

        The others follow the wallpaper more literally. The k-means ones, such as
        colorz, keep the background near black; wal can turn murky on bright or
        pastel wallpapers.

        Must name a backend pywal16-full ships: wal, colorthief, fast_colorthief,
        modern_colorthief, haishoku, colorz or frogix.
      '';
    }
    // {
      ui = {
        displayName = "Dark colour engine";
        summary = "pywal backend";
      };
    };

  options.frogix.pywal.lightBackend =
    lib.mkOption {
      type = lib.types.str;
      default = "frogix";
      description = ''
        Backend pywal uses to extract light-mode palettes. Takes the same names as
        `frogix.pywal.darkBackend`. Accents from every backend but frogix are
        darkened afterwards until they are readable on the light background.
      '';
    }
    // {
      ui = {
        displayName = "Light colour engine";
        summary = "pywal backend";
      };
    };

  options.frogix.pywal.mode =
    lib.mkOption {
      type = lib.types.enum [
        "dark"
        "light"
        "auto"
      ];
      default = "dark";
      description = "dark or light, or light during the day and dark at night with auto";
    }
    // {
      ui = {
        displayName = "Appearance";
        summary = "Dark, light or automatic";
      };
    };

  options.frogix.pywal.matchMode =
    lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        shuffle to wallpapers that suit the current mode: darker pictures in dark
        mode, brighter ones in light mode. Wallpapers you pick yourself are never
        affected
      '';
    }
    // {
      ui = {
        displayName = "Match wallpaper to mode";
        summary = "Dark pictures in dark mode";
      };
    };

  options.frogix.pywal.cycleInterval =
    lib.mkOption {
      type = lib.types.int;
      default = 15;
      description = "minutes between wallpaper shuffles (0 = pick one at login and stay on it)";
    }
    // {
      ui = {
        displayName = "Change wallpaper every";
        summary = "Minutes; 0 keeps one";
        unit = "min";
      };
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
      wal-precache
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
      @import url("file://${walCache}/gtk4-colors.css");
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
        @define-color blue_1 {accent};
        @define-color blue_2 {accent};
        @define-color blue_3 {accent};
        @define-color blue_4 {accent};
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

        /* shape & motion, from frogix.look — borderless tonal surfaces like Vitrina */
        window, .background {
            background-color: {background};
            color: {foreground};
        }

        headerbar, .titlebar, toolbar, .primary-toolbar, menubar, statusbar, actionbar {
            background-color: {background};
            box-shadow: none;
            border: none;
        }

        button, spinbutton, dropdown > button, combobox button {
            background-color: {raised};
            background-image: none;
            color: {foreground};
            border: none;
            box-shadow: none;
            border-radius: ${px look.radius.control}px;
            transition: background-color 140ms ease, color 140ms ease;
        }

        button.flat, headerbar button, toolbar button {
            background-color: transparent;
            background-image: none;
            box-shadow: none;
            border: none;
        }

        .linked > button,
        .linked > button:first-child,
        .linked > button:last-child,
        .linked > button:only-child,
        .path-bar button {
            border-radius: ${px look.radius.control}px;
            margin-left: 2px;
            margin-right: 2px;
        }

        button:hover, dropdown > button:hover, combobox button:hover {
            background-color: {overlay};
        }

        button.flat:hover, headerbar button:hover, toolbar button:hover {
            background-color: {raised};
        }

        button:checked, button:active,
        button.flat:checked, button.flat:active,
        headerbar button:checked, headerbar button:active,
        toolbar button:checked, toolbar button:active {
            background-color: {accent};
            color: {on_accent};
        }

        button.suggested-action {
            background-color: {accent};
            color: {on_accent};
            border-radius: 999px;
            font-weight: 700;
        }

        button.destructive-action {
            background-color: {error};
            color: {on_error};
            border-radius: 999px;
            font-weight: 700;
        }

        entry, searchbar entry {
            background-color: {raised};
            color: {foreground};
            border: none;
            box-shadow: none;
            border-radius: 999px;
            padding: 6px 14px;
            transition: background-color 140ms ease;
        }

        entry:focus, searchbar entry:focus {
            background-color: {overlay};
            box-shadow: none;
        }

        .card, list.boxed-list, frame > border, scrolledwindow.frame {
            border-radius: ${px look.radius.card}px;
            border: none;
            box-shadow: none;
        }

        popover > contents, popover.background, menu, .menu, .csd .menu {
            background-color: {overlay};
            border-radius: ${px look.radius.panel}px;
            border: none;
            padding: 6px;
        }

        menuitem, modelbutton, row, .navigation-sidebar > row, placessidebar row {
            border-radius: ${px look.radius.control}px;
            transition: background-color 140ms ease, color 140ms ease;
        }

        row:selected, treeview.view:selected, .navigation-sidebar > row:selected,
        placessidebar row:selected, .sidebar .view:selected, menuitem:hover,
        modelbutton:hover {
            background-color: {accent};
            color: {on_accent};
        }

        ${gtkGlint}
        /* Tabs: solid accent pill instead of a bottom underline */
        notebook > header {
            background-color: {background};
            border: none;
            box-shadow: none;
        }

        notebook > header > tabs > tab {
            border: none;
            box-shadow: none;
            border-radius: ${px look.radius.control}px;
            padding: 6px 14px;
            margin: 3px;
            color: {subtle};
            transition: background-color 140ms ease, color 140ms ease;
        }

        notebook > header > tabs > tab:hover {
            background-color: {raised};
            color: {foreground};
        }

        notebook > header > tabs > tab:checked {
            background-color: {accent};
            color: {on_accent};
            font-weight: 700;
        }

        /* Switches, sliders, progressbars, checkboxes */
        switch {
            background-color: {raised};
            border: none;
            border-radius: 999px;
            transition: background-color 140ms ease;
        }

        switch:checked {
            background-color: {accent};
        }

        switch slider {
            background-color: {foreground};
            border: none;
            border-radius: 999px;
            box-shadow: none;
        }

        switch:checked slider {
            background-color: {on_accent};
        }

        scale trough, progressbar trough {
            background-color: {raised};
            border: none;
            border-radius: 999px;
            min-height: 6px;
        }

        scale highlight, progressbar progress {
            background-color: {accent};
            border: none;
            border-radius: 999px;
        }

        scale slider {
            background-color: {accent};
            border: none;
            border-radius: 999px;
            box-shadow: none;
        }

        checkbutton check, radiobutton radio {
            background-color: {raised};
            border: none;
            box-shadow: none;
        }

        checkbutton check {
            border-radius: 6px;
        }

        checkbutton check:checked, radiobutton radio:checked {
            background-color: {accent};
            color: {on_accent};
        }

        /* Slim pill scrollbars */
        scrollbar, scrollbar trough {
            background-color: transparent;
            border: none;
        }

        scrollbar slider {
            background-color: {border};
            border: none;
            border-radius: 999px;
            min-width: 5px;
            min-height: 5px;
        }

        scrollbar slider:hover {
            background-color: {faint};
        }

        paned > separator,
        paned > separator.wide,
        separator {
            background-color: transparent;
            background-image: none;
            min-width: 0;
            min-height: 0;
        }

        tooltip, tooltip.background {
            background-color: {overlay};
            border-radius: ${px look.radius.control}px;
            border: none;
        }

        /* Clean borderless list/table headers and menubar across GTK3 apps */
        menubar {
            background-color: {sunken};
            padding: 2px 6px;
        }

        menubar > menuitem {
            border-radius: ${px look.radius.control}px;
            padding: 4px 10px;
            color: {subtle};
        }

        menubar > menuitem:hover {
            background-color: {raised};
            color: {foreground};
        }

        treeview header button,
        treeview.view header button {
            background-color: {sunken};
            background-image: none;
            color: {subtle};
            border: none;
            box-shadow: none;
            border-radius: 0;
            padding: 8px 12px;
            font-weight: 700;
        }

        treeview header button:hover,
        treeview.view header button:hover {
            background-color: {raised};
            color: {foreground};
        }

        /* Floating hover status pill (Nemo, filechoosers) */
        .floating-bar {
            background-color: {overlay};
            color: {foreground};
            border: none;
            box-shadow: none;
            border-radius: 999px;
            padding: 4px 14px;
            margin: 8px;
        }

        /* Nemo file manager: match Vitrina's tonal hierarchy (sunken sidebar,
           borderless airy toolbar, pill pathbar breadcrumbs, rounded views,
           zero 1px dividers) by overriding adw-gtk3's high-specificity rules. */
        .nemo-window .sidebar,
        .nemo-window .sidebar viewport,
        .nemo-window .sidebar viewport.frame,
        .nemo-window .sidebar scrolledwindow,
        .nemo-window .sidebar scrolledwindow.frame.nemo-places-sidebar {
            background-color: {sunken};
            background-image: none;
            border: none;
            box-shadow: none;
        }

        .nemo-window .sidebar scrolledwindow.frame.nemo-places-sidebar {
            padding: 4px 2px;
        }

        /* GtkTreeView paints each column cell (expander, icon/label, eject)
           separately, so border-radius on places-treeview slices a row into
           disconnected pills — keep it square like QTreeView::item. */
        .nemo-window .sidebar viewport.frame box.vertical treeview.view.places-treeview,
        .nemo-window .sidebar treeview.view.places-treeview {
            background-color: {sunken};
            background-image: none;
            color: {foreground};
            border-radius: 0;
        }

        .nemo-window .sidebar viewport.frame box.vertical treeview.view.places-treeview:not(:selected):not(:backdrop):hover,
        .nemo-window .sidebar treeview.view.places-treeview:not(:selected):hover {
            background-color: {raised};
            background-image: none;
            border-radius: 0;
        }

        .nemo-window .sidebar viewport.frame box.vertical treeview.view.places-treeview:selected,
        .nemo-window .sidebar treeview.view.places-treeview:selected {
            background-color: {accent};
            background-image: none;
            color: {on_accent};
            border-radius: 0;
            font-weight: 700;
        }

        .nemo-window toolbar.horizontal.primary-toolbar {
            background-color: {background};
            background-image: none;
            border: none;
            border-bottom: none;
            box-shadow: none;
            padding: 8px 12px;
        }

        .nemo-window toolbar.horizontal.primary-toolbar .linked button,
        .nemo-window toolbar.horizontal.primary-toolbar widget.linked.raised button {
            background-color: {raised};
            background-image: none;
            color: {foreground};
            border: none;
            box-shadow: none;
            border-radius: ${px look.radius.control}px;
            margin-left: 2px;
            margin-right: 2px;
            padding: 6px 10px;
        }

        .nemo-window toolbar.horizontal.primary-toolbar .linked button:hover,
        .nemo-window toolbar.horizontal.primary-toolbar widget.linked.raised button:hover {
            background-color: {overlay};
        }

        .nemo-window toolbar.horizontal.primary-toolbar .linked button:checked,
        .nemo-window toolbar.horizontal.primary-toolbar .linked button:active,
        .nemo-window toolbar.horizontal.primary-toolbar widget.linked.raised button:checked,
        .nemo-window toolbar.horizontal.primary-toolbar widget.linked.raised button:active {
            background-color: {accent};
            color: {on_accent};
        }

        .nemo-window .path-bar button,
        .nemo-window .path-bar.linked > button,
        filechooser .path-bar.linked > button {
            background-color: {raised};
            background-image: none;
            color: {subtle};
            border: none;
            box-shadow: none;
            border-radius: 999px;
            padding: 5px 14px;
            margin-left: 3px;
            margin-right: 3px;
            font-weight: 600;
        }

        .nemo-window .path-bar button:hover,
        .nemo-window .path-bar.linked > button:hover,
        filechooser .path-bar.linked > button:hover {
            background-color: {overlay};
            color: {foreground};
        }

        .nemo-window .path-bar button:checked,
        .nemo-window .path-bar button:active,
        .nemo-window .path-bar.linked > button:checked,
        filechooser .path-bar.linked > button:checked {
            background-color: {accent};
            color: {on_accent};
            font-weight: 700;
        }

        .nemo-window .nemo-window-pane .view,
        .nemo-window .nemo-window-pane iconview,
        .nemo-window .nemo-window-pane treeview.view {
            background-color: {background};
            color: {foreground};
            border: none;
        }

        .nemo-window .nemo-window-pane .view:selected,
        .nemo-window .nemo-window-pane iconview:selected {
            background-color: {accent};
            color: {on_accent};
            border-radius: ${px look.radius.control}px;
        }

        .nemo-window .nemo-inactive-pane .view,
        .nemo-window .nemo-inactive-pane iconview {
            background-color: {sunken};
        }

        .nemo-window .nemo-window-pane widget.entry {
            background-color: {raised};
            color: {foreground};
            border: none;
            box-shadow: none;
            border-radius: ${px look.radius.control}px;
            padding: 4px 10px;
        }

        .nemo-window .nemo-window-pane widget.entry:selected {
            background-color: {accent};
            color: {on_accent};
            border: none;
            border-radius: ${px look.radius.control}px;
        }

        .nemo-window statusbar,
        .nemo-window .nemo-statusbar,
        .nemo-window box.horizontal.statusbar {
            background-color: transparent;
            color: {subtle};
            border: none;
            box-shadow: none;
        }

        .nemo-window paned > separator {
            background-color: transparent;
            background-image: none;
            min-width: 0;
            min-height: 0;
        }

        /* GTK4 safety fallback in case a running app still references gtk-colors.css */
        entry:focus-within {
            background-color: {overlay};
            box-shadow: none;
            outline-style: none;
            outline-width: 0;
            outline-color: transparent;
        }

        notebook > header.top > tabs > tab:checked,
        notebook > header.bottom > tabs > tab:checked {
            background-color: {accent};
            color: {on_accent};
            box-shadow: none;
            border: none;
        }
      '';

      # GTK4 + libadwaita 1.6-1.10+ recolor: sets both legacy @define-color
      # names and modern CSS custom properties (:root --accent-bg-color, etc.)
      # so libadwaita apps (Loupe, File Roller, Nicotine+, pavucontrol) adopt
      # the wallpaper palette cleanly without stray Adwaita blue or 1px dividers.
      "wal/templates/gtk4-colors.css".text = ''
        /* Generated by pywal — GTK4 & libadwaita colors + Vitrina geometry. */
        @define-color theme_bg_color {background};
        @define-color theme_fg_color {foreground};
        @define-color theme_base_color {background};
        @define-color theme_text_color {foreground};
        @define-color theme_selected_bg_color {accent};
        @define-color theme_selected_fg_color {on_accent};
        @define-color insensitive_bg_color {line};
        @define-color insensitive_fg_color {faint};
        @define-color insensitive_base_color {line};
        @define-color borders transparent;
        @define-color unfocused_borders transparent;

        @define-color blue_1 {accent};
        @define-color blue_2 {accent};
        @define-color blue_3 {accent};
        @define-color blue_4 {accent};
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
        @define-color headerbar_bg_color {background};
        @define-color headerbar_fg_color {foreground};
        @define-color headerbar_backdrop_color {background};
        @define-color headerbar_border_color transparent;
        @define-color headerbar_shade_color transparent;
        @define-color card_bg_color {raised};
        @define-color card_fg_color {foreground};
        @define-color card_shade_color transparent;
        @define-color popover_bg_color {overlay};
        @define-color popover_fg_color {foreground};
        @define-color popover_shade_color transparent;
        @define-color dialog_bg_color {overlay};
        @define-color dialog_fg_color {foreground};
        @define-color sidebar_bg_color {sunken};
        @define-color sidebar_fg_color {foreground};
        @define-color sidebar_backdrop_color {sunken};
        @define-color sidebar_border_color transparent;
        @define-color sidebar_shade_color transparent;
        @define-color shade_color transparent;

        :root,
        window {
            --accent-blue: {accent};
            --accent-bg-color: {accent};
            --accent-fg-color: {on_accent};
            --accent-color: {accent};
            --destructive-bg-color: {error};
            --destructive-fg-color: {on_error};
            --destructive-color: {error};
            --error-bg-color: {error};
            --error-fg-color: {on_error};
            --error-color: {error};
            --warning-bg-color: {warning};
            --warning-fg-color: {on_warning};
            --warning-color: {warning};
            --success-bg-color: {success};
            --success-fg-color: {on_success};
            --success-color: {success};
            --window-bg-color: {background};
            --window-fg-color: {foreground};
            --view-bg-color: {background};
            --view-fg-color: {foreground};
            --headerbar-bg-color: {background};
            --headerbar-fg-color: {foreground};
            --headerbar-backdrop-color: {background};
            --headerbar-border-color: transparent;
            --headerbar-shade-color: transparent;
            --headerbar-darker-shade-color: transparent;
            --sidebar-bg-color: {sunken};
            --sidebar-fg-color: {foreground};
            --sidebar-backdrop-color: {sunken};
            --sidebar-border-color: transparent;
            --sidebar-shade-color: transparent;
            --secondary-sidebar-bg-color: {sunken};
            --secondary-sidebar-fg-color: {foreground};
            --secondary-sidebar-backdrop-color: {sunken};
            --secondary-sidebar-border-color: transparent;
            --secondary-sidebar-shade-color: transparent;
            --card-bg-color: {raised};
            --card-fg-color: {foreground};
            --card-shade-color: transparent;
            --dialog-bg-color: {overlay};
            --dialog-fg-color: {foreground};
            --popover-bg-color: {overlay};
            --popover-fg-color: {foreground};
            --popover-shade-color: transparent;
            --thumbnail-bg-color: {raised};
            --thumbnail-fg-color: {foreground};
            --shade-color: transparent;
            --border-color: transparent;
            --window-outline-color: transparent;
            --active-toggle-bg-color: {accent};
            --active-toggle-fg-color: {on_accent};
            --overview-bg-color: {sunken};
            --overview-fg-color: {foreground};
        }

        window,
        window.background,
        .background,
        .view,
        .content-view,
        textview,
        textview > text,
        toolbarview,
        overlay,
        carousel,
        lpimage,
        lp-image-page,
        lp-image-view,
        .image-view {
            background-color: {background};
            color: {foreground};
        }

        headerbar,
        .titlebar,
        toolbar,
        .primary-toolbar,
        toolbarview > .top-bar,
        toolbarview > .bottom-bar,
        menubar,
        statusbar,
        actionbar,
        actionbar > revealer > box {
            background-color: {background};
            box-shadow: none;
            border: none;
        }

        button,
        spinbutton,
        dropdown > button,
        combobox button {
            background-color: {raised};
            background-image: none;
            color: {foreground};
            border: none;
            box-shadow: none;
            border-radius: ${px look.radius.control}px;
            transition: background-color 140ms ease, color 140ms ease;
        }

        button.flat,
        headerbar button,
        toolbar button {
            background-color: transparent;
            background-image: none;
            box-shadow: none;
            border: none;
        }

        button:hover,
        dropdown > button:hover,
        combobox button:hover {
            background-color: {overlay};
        }

        button.flat:hover,
        headerbar button:hover,
        toolbar button:hover {
            background-color: {raised};
        }

        button:checked,
        button:active,
        button.flat:checked,
        button.flat:active,
        headerbar button:checked,
        headerbar button:active,
        toolbar button:checked,
        toolbar button:active {
            background-color: {accent};
            color: {on_accent};
        }

        button.suggested-action {
            background-color: {accent};
            color: {on_accent};
            border-radius: 999px;
            font-weight: 700;
        }

        button.destructive-action {
            background-color: {error};
            color: {on_error};
            border-radius: 999px;
            font-weight: 700;
        }

        entry,
        searchbar entry {
            background-color: {raised};
            color: {foreground};
            border: none;
            box-shadow: none;
            border-radius: 999px;
            transition: background-color 140ms ease;
        }

        /* GTK4 entries and spinbuttons wrap a child `text` node; keep it
           transparent so it does not paint a second pill inside the entry */
        entry > text,
        spinbutton > text {
            background-color: transparent;
            border: none;
            box-shadow: none;
        }

        .linked:not(.vertical) > entry,
        .linked:not(.vertical) > entry:dir(ltr):not(:first-child),
        .linked:not(.vertical) > entry:dir(ltr):not(:last-child),
        .linked:not(.vertical) > entry:dir(rtl):not(:first-child),
        .linked:not(.vertical) > entry:dir(rtl):not(:last-child) {
            border-radius: 999px;
            margin-left: 2px;
            margin-right: 2px;
        }

        .linked:not(.vertical) > button,
        .linked:not(.vertical) > button:first-child,
        .linked:not(.vertical) > button:last-child,
        .linked:not(.vertical) > menubutton > button,
        .linked:not(.vertical) > combobox > box > button.combo {
            border-radius: ${px look.radius.control}px;
            margin-left: 2px;
            margin-right: 2px;
        }

        entry:focus,
        entry:focus-within,
        spinbutton:focus-within,
        searchbar entry:focus-within,
        treeview entry:focus-within {
            background-color: {overlay};
            border: none;
            border-color: transparent;
            box-shadow: none;
            outline-style: none;
            outline-width: 0;
            outline-color: transparent;
        }

        *:focus:focus-visible {
            outline-color: {accent};
        }

        .border-top,
        .border-bottom,
        .border-start,
        .border-end,
        .border-start-dim,
        .border-end-dim {
            border: none;
            box-shadow: none;
        }

        .card,
        list.boxed-list,
        frame,
        frame > border,
        scrolledwindow.frame {
            border-radius: ${px look.radius.card}px;
            border: none;
            box-shadow: none;
        }

        popover > contents,
        popover.background > contents {
            background-color: {overlay};
            border-radius: ${px look.radius.panel}px;
            border: none;
            box-shadow: none;
            padding: 6px;
        }

        modelbutton,
        row,
        .navigation-sidebar > row,
        placessidebar row {
            border-radius: ${px look.radius.control}px;
            transition: background-color 140ms ease, color 140ms ease;
        }

        row:selected,
        .navigation-sidebar > row:selected,
        placessidebar row:selected,
        modelbutton:hover {
            background-color: {accent};
            color: {on_accent};
        }

        ${gtkGlint}
        /* Tabs: solid accent pill, stripping GTK4's inset bottom accent bar */
        notebook,
        notebook > stack,
        notebook > header,
        notebook > header.top,
        notebook > header.bottom,
        notebook > header.left,
        notebook > header.right {
            background-color: {background};
            border: none;
            box-shadow: none;
        }

        notebook > header > tabs > tab {
            border: none;
            box-shadow: none;
            border-radius: ${px look.radius.control}px;
            padding: 6px 14px;
            margin: 3px;
            color: {subtle};
            transition: background-color 140ms ease, color 140ms ease;
        }

        notebook > header > tabs > tab:hover,
        notebook > header.top > tabs > tab:hover,
        notebook > header.bottom > tabs > tab:hover,
        notebook > header.left > tabs > tab:hover,
        notebook > header.right > tabs > tab:hover {
            background-color: {raised};
            color: {foreground};
            box-shadow: none;
        }

        notebook > header > tabs > tab:checked,
        notebook > header > tabs > tab:checked:hover,
        notebook > header.top > tabs > tab:checked,
        notebook > header.top > tabs > tab:checked:hover,
        notebook > header.bottom > tabs > tab:checked,
        notebook > header.bottom > tabs > tab:checked:hover,
        notebook > header.left > tabs > tab:checked,
        notebook > header.left > tabs > tab:checked:hover,
        notebook > header.right > tabs > tab:checked,
        notebook > header.right > tabs > tab:checked:hover {
            background-color: {accent};
            color: {on_accent};
            box-shadow: none;
            border: none;
            outline-style: none;
            outline-width: 0;
            font-weight: 700;
        }

        /* Switches, sliders, progressbars, checkboxes */
        switch {
            background-color: {border};
            border: none;
            box-shadow: none;
            border-radius: 999px;
            transition: background-color 140ms ease;
        }

        switch:checked {
            background-color: {accent};
        }

        switch > slider {
            background-color: {foreground};
            border: none;
            border-radius: 999px;
            box-shadow: none;
        }

        switch:checked > slider {
            background-color: {on_accent};
        }

        scale > trough,
        progressbar > trough {
            background-color: {raised};
            border: none;
            box-shadow: none;
            border-radius: 999px;
            min-height: 6px;
        }

        scale > trough > highlight,
        scale > trough > fill,
        progressbar > trough > progress {
            background-color: {accent};
            border: none;
            box-shadow: none;
            border-radius: 999px;
        }

        scale > trough > slider {
            background-color: {accent};
            border: none;
            border-radius: 999px;
            box-shadow: none;
        }

        checkbutton > check,
        radiobutton > radio {
            background-color: {raised};
            border: none;
            box-shadow: none;
        }

        checkbutton > check {
            border-radius: 6px;
        }

        checkbutton > check:checked,
        radiobutton > radio:checked {
            background-color: {accent};
            color: {on_accent};
        }

        scrollbar,
        scrollbar > range > trough {
            background-color: transparent;
            border: none;
        }

        scrollbar > range > trough > slider {
            background-color: {border};
            border: none;
            border-radius: 999px;
            min-width: 5px;
            min-height: 5px;
        }

        scrollbar > range > trough > slider:hover {
            background-color: {faint};
        }

        paned > separator,
        paned > separator.wide,
        separator {
            background-color: transparent;
            background-image: none;
            min-width: 0;
            min-height: 0;
        }

        tooltip,
        tooltip.background {
            background-color: {overlay};
            border-radius: ${px look.radius.control}px;
            border: none;
            box-shadow: none;
        }
      '';

      # Stylesheet for qute://* internal pages (version, settings, history,
      # bookmarks, help). Replaces QtWebEngine's startup-only forced darkmode
      # on qute://* so pages match Vitrina and live-switch via ricelive.py.
      "wal/templates/qute-internal.css".text = ''
        :root {
            color-scheme: normal;
            --fg-bg: {background};
            --fg-sunken: {sunken};
            --fg-raised: {raised};
            --fg-overlay: {overlay};
            --fg-border: {border};
            --fg-text: {foreground};
            --fg-subtle: {subtle};
            --fg-faint: {faint};
            --fg-accent: {accent};
            --fg-on-accent: {on_accent};
            --fg-error: {error};
        }

        html,
        body {
            background-color: {background} !important;
            color: {foreground} !important;
            font-family: "${look.uiFont}", sans-serif !important;
            line-height: 1.55;
        }

        h1, h2, h3, h4, h5, h6 {
            color: {foreground} !important;
            border-color: transparent !important;
        }

        a, a:link {
            color: {accent} !important;
        }

        a:visited {
            color: {third} !important;
        }

        pre, code, tt {
            background-color: {raised} !important;
            color: {foreground} !important;
            font-family: "${look.monoFont}", monospace !important;
            border: none !important;
            border-radius: ${px look.radius.control}px !important;
        }

        pre {
            padding: 12px 16px !important;
        }

        code {
            padding: 2px 6px !important;
        }

        table {
            border-collapse: separate !important;
            border-spacing: 0 4px !important;
            border: none !important;
            background-color: transparent !important;
        }

        th {
            background-color: {sunken} !important;
            color: {subtle} !important;
            border: none !important;
            padding: 8px 12px !important;
        }

        td {
            background-color: {raised} !important;
            color: {foreground} !important;
            border: none !important;
            padding: 8px 12px !important;
        }

        tr:hover td {
            background-color: {overlay} !important;
        }

        input, select, textarea, button {
            background-color: {raised} !important;
            color: {foreground} !important;
            border: none !important;
            border-radius: ${px look.radius.control}px !important;
            font-family: "${look.uiFont}", sans-serif !important;
            padding: 6px 12px !important;
        }

        button:hover {
            background-color: {overlay} !important;
        }

        hr {
            border: none !important;
            height: 0 !important;
        }

        .card, .section, #log, #content {
            background-color: {background} !important;
            border: none !important;
        }

        ::-webkit-scrollbar {
            width: 6px !important;
            height: 6px !important;
            background: transparent !important;
        }

        ::-webkit-scrollbar-track {
            background: transparent !important;
        }

        ::-webkit-scrollbar-thumb {
            background-color: {border} !important;
            border-radius: 999px !important;
        }
      '';

      # the fallback lock screen (hyprlock). the whole config is templated because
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
        Second="{second}"
        Third="{third}"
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
            font_family = ${
              if look.boldFont == look.uiFont then "$vt_font ExtraBold" else "${look.boldFont} Bold"
            }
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
              width ${px look.focusRingWidth}
              active-gradient from="{accent}" to="{second}" angle=135 relative-to="workspace-view" in="oklab"
              inactive-color "#00000000"
              urgent-color "{error}"
          }
          border {
              off
          }
          shadow {
              off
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

        # Reserved OKLCH role indices for live-recolouring prompts & TUIs (starship, tmux, fzf)
        color248     {raised}
        color249     {error}
        color250     {accent}
        color251     {on_accent}
        color252     {second}
        color253     {third}
        color254     {subtle}
        color255     {border}
      '';

      # the roles as shell variables, for tmux.nix
      "wal/templates/roles.sh".text = lib.concatMapStrings (name: "${name}='{${name}}'\n") roles;

      # Vesktop palette variables — written in-place to quickCss.css so Vencord
      # updates colours atomically without reloading themes/custom.css.
      # Targets only :root so Vencord can apply --wal-* inline on
      # document.documentElement.style without triggering a full-document
      # StyleEngine RuleSet invalidation across vesktop-vitrina.css.
      "wal/templates/vesktop-colors.css".text = ''
        :root {
            --wal-sunken: {sunken};
            --wal-background: {background};
            --wal-raised: {raised};
            --wal-overlay: {overlay};
            --wal-border: {border};
            --wal-foreground: {foreground};
            --wal-subtle: {subtle};
            --wal-faint: {faint};
            --wal-accent: {accent};
            --wal-accent-soft: {accent_soft};
            --wal-on-accent: {on_accent};
            --wal-selection: {selection};
            --wal-on-selection: {on_selection};
            --wal-second: {second};
            --wal-on-second: {on_second};
            --wal-success: {success};
            --wal-on-success: {on_success};
            --wal-warning: {warning};
            --wal-on-warning: {on_warning};
            --wal-error: {error};
            --wal-on-error: {on_error};
            --wal-third: {third};
            --wal-info: {info};
            --wal-color1: {color1};
            --wal-color2: {color2};
            --wal-color3: {color3};
            --wal-color4: {color4};
            --wal-color5: {color5};
            --wal-color6: {color6};
        }
      '';
      # qt5ct / qt6ct palette (fusion style + custom colors).
      # exported by wal to ~/.cache/wal/qt-colors.conf on every set-wal run,
      # then symlinked into both qt5ct/colors/ and qt6ct/colors/ below.
      # 21 entries = qpalette roles: windowtext, button, light, midlight,
      # dark, mid, text, brighttext, buttontext, base, window, shadow,
      # highlight, highlightedtext, link, linkvisited, alternatebase,
      # norole, tooltipbase, tooltiptext, placeholdertext.
      "wal/templates/qt-colors.conf".text = ''
        [ColorScheme]
        active_colors={foreground}, {raised}, {raised}, {raised}, {sunken}, {border}, {foreground}, {foreground}, {foreground}, {background}, {background}, {background}, {accent}, {on_accent}, {accent}, {third}, {line}, {background}, {overlay}, {foreground}, {faint}
        disabled_colors={faint}, {raised}, {raised}, {raised}, {sunken}, {border}, {faint}, {faint}, {faint}, {background}, {background}, {background}, {border}, {subtle}, {faint}, {faint}, {line}, {background}, {overlay}, {faint}, {faint}
        inactive_colors={foreground}, {raised}, {raised}, {raised}, {sunken}, {border}, {foreground}, {foreground}, {foreground}, {background}, {background}, {background}, {selection}, {on_selection}, {accent}, {third}, {line}, {background}, {overlay}, {foreground}, {faint}
      '';

      # Vitrina-style QSS for Qt5 & Qt6 (loaded by qt5ct/qt6ct on top of Fusion):
      # strips Fusion's 3D bevels and 1px outlines in favour of tonal surfaces,
      # rounded corners from frogix.look, and solid accent active states.
      "wal/templates/qt-style.qss".text = ''
        /* Never set background-color/color on bare QWidget: QPalette already
           provides Window/Base/Text natively, and painting bare QWidget covers
           transparent child QLabels inside custom bars like Qutebrowser's
           StatusBar (breaking insert/passthrough mode backgrounds). */
        QWidget {
            selection-background-color: {accent};
            selection-color: {on_accent};
            outline: none;
        }

        QLabel {
            background-color: transparent;
        }

        QWidget#StatusBar QLabel,
        QWidget#StatusBar QLineEdit {
            background-color: transparent;
            border-radius: 0px;
            padding: 0px;
        }

        QMainWindow, QDialog, QAbstractScrollArea, QScrollArea, QSplitter {
            background-color: {background};
            color: {foreground};
            border: none;
        }

        QMdiArea {
            background-color: {sunken};
            border: none;
        }

        QMdiSubWindow {
            background-color: {background};
            border: none;
        }

        QMainWindow::separator {
            width: 0px;
            height: 0px;
            background: transparent;
        }

        QFrame, QGroupBox, QTabWidget::pane, QStackedWidget, QSplitter::handle {
            border: none;
        }

        QSpinBox::up-button, QSpinBox::down-button,
        QDoubleSpinBox::up-button, QDoubleSpinBox::down-button {
            border: none;
            background: transparent;
        }

        QGroupBox {
            background-color: {raised};
            border-radius: ${px look.radius.card}px;
            margin-top: 22px;
            padding: 12px;
        }

        QGroupBox::title {
            subcontrol-origin: margin;
            left: 8px;
            padding: 0 4px;
            color: {foreground};
            font-weight: bold;
        }

        QPushButton, QToolButton {
            background-color: {raised};
            color: {foreground};
            border: none;
            border-radius: ${px look.radius.control}px;
            padding: 6px 14px;
        }

        QPushButton:hover, QToolButton:hover {
            background-color: {overlay};
        }

        QPushButton:pressed, QPushButton:checked, QToolButton:pressed, QToolButton:checked {
            background-color: {accent};
            color: {on_accent};
        }

        QPushButton:disabled, QToolButton:disabled {
            background-color: {line};
            color: {faint};
        }

        QLineEdit, QTextEdit, QPlainTextEdit, QSpinBox, QDoubleSpinBox, QDateTimeEdit, QComboBox {
            background-color: {raised};
            color: {foreground};
            border: none;
            border-radius: ${px look.radius.control}px;
            padding: 6px 12px;
        }

        QLineEdit:focus, QTextEdit:focus, QPlainTextEdit:focus, QSpinBox:focus, QDoubleSpinBox:focus, QComboBox:focus {
            background-color: {overlay};
        }

        QComboBox::drop-down {
            border: none;
            width: 24px;
        }

        QComboBox QAbstractItemView {
            background-color: {overlay};
            border: none;
            border-radius: ${px look.radius.card}px;
            padding: 4px;
        }

        QTabBar::tab {
            background-color: transparent;
            color: {subtle};
            border: none;
            border-radius: ${px look.radius.control}px;
            padding: 6px 14px;
            margin: 2px;
        }

        QTabBar::tab:hover {
            background-color: {raised};
            color: {foreground};
        }

        QTabBar::tab:selected {
            background-color: {accent};
            color: {on_accent};
            font-weight: bold;
        }

        QMenuBar {
            background-color: {background};
            border: none;
        }

        QMenuBar::item {
            background: transparent;
            border-radius: ${px look.radius.control}px;
            padding: 4px 10px;
        }

        QMenuBar::item:selected {
            background-color: {raised};
        }

        QMenu {
            background-color: {overlay};
            border: none;
            border-radius: ${px look.radius.card}px;
            padding: 6px;
        }

        QMenu::item {
            border-radius: ${px look.radius.control}px;
            padding: 6px 16px;
        }

        QMenu::item:selected {
            background-color: {accent};
            color: {on_accent};
        }

        QMenu::separator {
            height: 1px;
            background: transparent;
            margin: 4px 8px;
        }

        QToolBar, QStatusBar {
            background-color: {background};
            border: none;
            spacing: 4px;
        }

        QStatusBar::item {
            border: none;
        }

        QHeaderView, QTableCornerButton::section {
            background-color: {raised};
            border: none;
        }

        QTreeView::branch {
            background: transparent;
        }

        QListView, QTreeView, QTableView {
            background-color: {background};
            alternate-background-color: {line};
            border: none;
            border-radius: 0px;
        }

        /* Never set border-radius on item views: multi-column QTreeView/QTableView
           paint each cell separately (turning rows into disconnected rounded
           pills), and QListView::item border-radius forces QStyleSheetStyle to
           discard Qt.ItemDataRole.BackgroundRole in custom delegates. */
        QListView::item, QTreeView::item, QTableView::item {
            border-radius: 0px;
            padding: 4px 8px;
        }

        QListView::item:hover, QTreeView::item:hover, QTableView::item:hover {
            background-color: {raised};
        }

        QListView::item:selected, QTreeView::item:selected, QTableView::item:selected {
            background-color: {accent};
            color: {on_accent};
        }

        QHeaderView::section {
            background-color: {raised};
            color: {subtle};
            border: none;
            padding: 6px 10px;
        }

        QCheckBox::indicator, QRadioButton::indicator {
            width: 16px;
            height: 16px;
            background-color: {raised};
            border: none;
        }

        QCheckBox::indicator {
            border-radius: 5px;
        }

        QRadioButton::indicator {
            border-radius: 8px;
        }

        QCheckBox::indicator:checked, QRadioButton::indicator:checked {
            background-color: {accent};
        }

        QSlider::groove:horizontal {
            height: 6px;
            background: {raised};
            border-radius: 3px;
        }

        QSlider::sub-page:horizontal {
            background: {accent};
            border-radius: 3px;
        }

        QSlider::handle:horizontal {
            background: {accent};
            width: 14px;
            height: 14px;
            margin: -4px 0;
            border-radius: 7px;
        }

        QProgressBar {
            background-color: {raised};
            border: none;
            border-radius: 6px;
            text-align: center;
            color: {foreground};
        }

        QProgressBar::chunk {
            background-color: {accent};
            border-radius: 6px;
        }

        QScrollBar:vertical, QScrollBar:horizontal {
            background: transparent;
            border: none;
            width: 6px;
            height: 6px;
        }

        QScrollBar::handle:vertical, QScrollBar::handle:horizontal {
            background: {border};
            border-radius: 3px;
            min-height: 24px;
            min-width: 24px;
        }

        QScrollBar::handle:hover {
            background: {faint};
        }

        QScrollBar::add-line, QScrollBar::sub-line,
        QScrollBar::add-page, QScrollBar::sub-page {
            background: transparent;
            width: 0;
            height: 0;
        }

        QToolTip {
            background-color: {overlay};
            color: {foreground};
            border: none;
            border-radius: ${px look.radius.control}px;
            padding: 6px 10px;
        }
      '';

      "wal/templates/emacs.el".text =
        #elisp
        ''
          (setq doom-font (font-spec :family "${look.monoFont}" :size 14))
          (setq doom-variable-pitch-font (font-spec :family "${look.uiFont}" :size 15))
          (setq nerd-icons-font-family "${look.monoFont}")
          (setq doom-symbol-font (font-spec :family "${look.monoFont}"))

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
              `(solaire-default-face                 :background "{background}")
              `(solaire-fringe-face                  :background "{background}")
              `(solaire-hl-line-face                 :background "{line}")
              `(solaire-line-number-face             :background "{background}" :foreground "{faint}")
              `(solaire-mode-line-face               :background "{raised}" :foreground "{foreground}" :family "${look.uiFont}" :box (:line-width 8 :color "{raised}"))
              `(solaire-mode-line-active-face        :background "{raised}" :foreground "{foreground}" :family "${look.uiFont}" :box (:line-width 8 :color "{raised}"))
              `(solaire-mode-line-inactive-face      :background "{background}" :foreground "{faint}" :family "${look.uiFont}" :box (:line-width 8 :color "{background}"))
              `(mode-line                            :background "{raised}" :foreground "{foreground}" :family "${look.uiFont}" :box (:line-width 8 :color "{raised}"))
              `(mode-line-active                     :background "{raised}" :foreground "{foreground}" :family "${look.uiFont}" :box (:line-width 8 :color "{raised}"))
              `(mode-line-inactive                   :background "{background}" :foreground "{faint}" :family "${look.uiFont}" :box (:line-width 8 :color "{background}"))
              `(header-line                          :background "{sunken}" :foreground "{subtle}" :family "${look.uiFont}" :box (:line-width 6 :color "{sunken}"))
              `(tab-bar                              :background "{sunken}" :foreground "{subtle}" :family "${look.uiFont}")
              `(tab-bar-tab                          :background "{accent}" :foreground "{on_accent}" :weight bold :box (:line-width 6 :color "{accent}"))
              `(tab-bar-tab-inactive                 :background "{sunken}" :foreground "{subtle}" :box (:line-width 6 :color "{sunken}"))
              `(fringe                               :background "{background}")
              `(internal-border                      :background "{background}")
              `(window-divider                       :foreground "{background}")
              `(window-divider-first-pixel           :foreground "{background}")
              `(window-divider-last-pixel            :foreground "{background}")
              `(vertical-border                      :background "{background}" :foreground "{background}")
              `(tooltip                              :background "{overlay}" :foreground "{foreground}")
              `(company-tooltip                      :background "{raised}" :foreground "{foreground}")
              `(company-tooltip-selection            :background "{accent}" :foreground "{on_accent}")
              `(company-tooltip-common               :foreground "{accent}")
              `(vertico-current                      :background "{selection}" :foreground "{on_selection}")
              `(which-key-key-face                   :foreground "{accent}" :weight bold)
              `(which-key-command-description-face   :foreground "{foreground}")
              `(which-key-group-description-face     :foreground "{second}")
              `(doom-dashboard-banner                :foreground "{accent}")
              `(doom-dashboard-menu-title            :foreground "{foreground}")
              `(doom-dashboard-menu-desc             :foreground "{subtle}")
              `(doom-dashboard-footer                :foreground "{faint}")
              `(doom-dashboard-footer-icon           :foreground "{accent}")
              `(show-paren-match                     :background "{accent}" :foreground "{on_accent}" :weight bold)
              `(org-level-1                          :foreground "{accent}" :weight bold)
              `(org-level-2                          :foreground "{second}" :weight bold)
              `(org-level-3                          :foreground "{third}" :weight bold)
              `(org-level-4                          :foreground "{info}" :weight bold)
              `(org-block                            :background "{raised}")
              `(org-block-begin-line                 :background "{raised}" :foreground "{subtle}")
              `(org-block-end-line                   :background "{raised}" :foreground "{subtle}")
              `(org-code                             :background "{raised}" :foreground "{accent_soft}")
              `(magit-section-highlight              :background "{raised}")
              `(isearch                              :background "{accent}" :foreground "{on_accent}")
              `(lazy-highlight                       :background "{second_bg}" :foreground "{on_second_bg}")
              `(line-number                          :foreground "{faint}")
              `(line-number-current-line             :foreground "{accent}")
              '(doom-modeline-buffer-file            :background unspecified)
              '(doom-modeline-buffer-path            :background unspecified)
              '(doom-modeline-buffer-modified        :background unspecified)
              '(doom-modeline-project-dir            :background unspecified)
              '(doom-modeline-info                   :background unspecified)
              '(doom-modeline-warning                :background unspecified)
              `(doom-modeline-buffer-major-mode      :foreground "{accent}" :weight bold :background unspecified)
              `(doom-modeline-bar                    :background "{accent}")
              `(doom-modeline-bar-inactive           :background "{raised}")
              `(doom-modeline-evil-normal-state      :foreground "{accent}" :weight bold)
              `(doom-modeline-evil-insert-state      :foreground "{success}" :weight bold)
              `(doom-modeline-evil-visual-state      :foreground "{second}" :weight bold)
              `(doom-modeline-evil-operator-state    :foreground "{third}" :weight bold)
              `(doom-modeline-evil-replace-state     :foreground "{error}" :weight bold)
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
