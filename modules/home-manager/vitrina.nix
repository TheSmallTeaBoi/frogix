{
  config,
  lib,
  pkgs,
  nixosConfig ? null,
  ...
}:
let
  cfg = config.frogix.vitrina;

  # display-aware brightness helper: prefers sysfs backlight (laptops /
  # internal panels) via brightnessctl, falls back to DDC/CI (external
  # monitors) via ddcutil, and reports "unavailable" when neither exists.
  # The shadow value file drives the vitrina OSD and Control Center slider.
  vitrina-bright = pkgs.writeShellApplication {
    name = "vitrina-bright";
    runtimeInputs = with pkgs; [
      coreutils
      brightnessctl
      ddcutil
      gawk
    ];
    text = ''
      f="''${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/vitrina-bright"

      backend() {
        if compgen -G "/sys/class/backlight/*" >/dev/null 2>&1; then
          echo "sysfs"
        elif compgen -G "/dev/i2c-*" >/dev/null 2>&1 && ddcutil detect --brief 2>/dev/null | grep -q "^Display "; then
          echo "ddc"
        else
          echo "none"
        fi
      }

      read_val() {
        case "$1" in
          sysfs)
            local cur max
            cur="$(brightnessctl get 2>/dev/null || echo 0)"
            max="$(brightnessctl max 2>/dev/null || echo 100)"
            [ "$max" -gt 0 ] || max=100
            echo $(( cur * 100 / max ))
            ;;
          ddc)
            if [ -s "$f" ]; then
              cat "$f"
            else
              local v
              v="$(ddcutil getvcp 10 --brief 2>/dev/null | awk '{print $4}' | head -1)"
              case "$v" in ""|*[!0-9]*) v=50 ;; esac
              echo "$v"
            fi
            ;;
          *)
            echo ""
            ;;
        esac
      }

      b="$(backend)"
      case "''${1:-}" in
        status)
          if [ "$b" = "none" ]; then
            echo "unavailable"
          else
            v="$(read_val "$b")"
            case "$v" in ""|*[!0-9]*) v=50 ;; esac
            printf 'available %s\n' "$v"
          fi
          exit 0
          ;;
      esac

      [ "$b" = "none" ] && exit 0

      v="$(read_val "$b")"
      case "$v" in ""|*[!0-9]*) v=50 ;; esac
      case "''${1:-}" in
        up) v=$((v + 10)) ;;
        down) v=$((v - 10)) ;;
        set)
          case "''${2:-}" in
            ""|*[!0-9]*) exit 1 ;;
            *) v="$2" ;;
          esac
          ;;
      esac
      [ "$v" -gt 100 ] && v=100
      [ "$v" -lt 0 ] && v=0

      if [ "$b" = "sysfs" ]; then
        brightnessctl set "''${v}%" >/dev/null 2>&1 || true
      else
        ddcutil setvcp 10 "$v" >/dev/null 2>&1 &
      fi
      printf '%s' "$v" > "$f"
    '';
  };

  # color picker: uses niri's native compositor color picker (`niri msg pick-color`),
  # copies the #rrggbb hex code to the clipboard, and sends a confirmation notification.
  vitrina-colorpick = pkgs.writeShellApplication {
    name = "vitrina-colorpick";
    runtimeInputs = with pkgs; [
      niri
      wl-clipboard
      libnotify
      gnugrep
      coreutils
    ];
    text = ''
      if [ -z "''${NIRI_SOCKET:-}" ]; then
        niri_dir="''${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
        for s in "$niri_dir"/niri*.sock; do
          if [ -S "$s" ]; then
            export NIRI_SOCKET="$s"
            break
          fi
        done
      fi
      out="$(niri msg pick-color 2>/dev/null || true)"
      hex="$(printf '%s\n' "$out" | grep -oE '#[0-9a-fA-F]{6}' | head -n1 || true)"
      [ -n "$hex" ] || exit 0
      printf '%s' "$hex" | wl-copy
      notify-send -a "Color Picker" "Copied $hex" "Hex color copied to clipboard"
    '';
  };

  nightLightFile = "${config.xdg.configHome}/rice/nightlight";
  inherit (config.frogix.settings) knobs;

  # night light control. "<mode> <kelvin>" lives in ~/.config/rice (survives
  # impermanent reboots); vitrina watches the file and the wlsunset unit reads
  # it on start. Mod+N toggles off <-> on, never into auto: before sunset auto
  # is neutral, so a toggle into it looks broken.
  vitrina-nightlight = pkgs.writeShellApplication {
    name = "vitrina-nightlight";
    runtimeInputs = with pkgs; [
      coreutils
      libnotify
      systemd
    ];
    text = ''
      f="${nightLightFile}"
      mode="${config.frogix.daylight.nightLight}"
      temp=${toString config.frogix.daylight.warmth}
      # what the configuration decided stays that way, see settings.nix
      mode_locked=${lib.boolToString knobs."daylight.nightLight".locked}
      temp_locked=${lib.boolToString knobs."daylight.warmth".locked}
      if [ -r "$f" ]; then
        read -r saved_mode saved_temp < "$f" || true
        if ! "$mode_locked"; then mode="''${saved_mode:-off}"; fi
        if ! "$temp_locked"; then temp="''${saved_temp:-}"; fi
      fi
      case "$mode" in on|auto) ;; *) mode="off" ;; esac
      case "$temp" in ""|*[!0-9]*) temp=4000 ;; esac
      refuse() {
        echo "$1 is set in the configuration" >&2
        notify-send -a Settings "The night light is set in your configuration" "$1" || true
        exit 1
      }
      case "''${1:-toggle}" in
        toggle|off|on|auto) if "$mode_locked"; then refuse frogix.daylight.nightLight; fi ;;
        temp) if "$temp_locked"; then refuse frogix.daylight.warmth; fi ;;
      esac

      case "''${1:-toggle}" in
        status) echo "$mode $temp"; exit 0 ;;
        toggle) if [ "$mode" = "off" ]; then mode="on"; else mode="off"; fi ;;
        off|on|auto) mode="$1" ;;
        sync) if [ "$(cat "$f" 2>/dev/null || true)" = "$mode $temp" ]; then exit 0; fi ;;
        temp)
          case "''${2:-}" in
            ""|*[!0-9]*) echo "usage: vitrina-nightlight temp <kelvin>" >&2; exit 2 ;;
          esac
          temp="$2"
          ;;
        *)
          echo "usage: vitrina-nightlight [toggle|off|on|auto|temp <kelvin>|status|sync]" >&2
          exit 2
          ;;
      esac
      [ "$temp" -ge 2500 ] || temp=2500
      [ "$temp" -le 6000 ] || temp=6000

      mkdir -p "$(dirname "$f")"
      printf '%s %s\n' "$mode" "$temp" > "$f"
      if [ "$mode" = "off" ]; then
        systemctl --user stop wlsunset
      else
        systemctl --user restart wlsunset
      fi
    '';
  };

  # what the wlsunset unit runs. "on" pins the temperature at any hour:
  # wlsunset insists on high > low, so both ends sit 1 K apart. "auto" follows
  # the frogix.daylight schedule.
  nightlight-run = pkgs.writeShellApplication {
    name = "nightlight-run";
    runtimeInputs = with pkgs; [
      vitrina-nightlight
      wlsunset
    ];
    text = ''
      read -r mode temp < <(vitrina-nightlight status)
      case "$mode" in
        on) exec wlsunset -t "$temp" -T "$((temp + 1))" -S 07:00 -s 19:00 ;;
        auto) exec wlsunset -t "$temp" -T 6500 ${lib.escapeShellArgs config.frogix.daylight.wlsunsetArgs} ;;
      esac
    '';
  };

  # caffeine switch: toggles a systemd unit that holds a logind "idle"
  # inhibitor lock (via systemd-inhibit --what=idle) for as long as it runs.
  # hypridle watches logind's BlockInhibited property and skips all idle
  # listeners while an idle inhibitor is held (it also honours ScreenSaver
  # dbus inhibits, but a plain shell script cannot cleanly name-own that bus
  # name — a logind lock avoids the fight and video players' own inhibitors
  # keep working independently). Reports the real unit state to the island
  # via the flag file, like the night light.
  vitrina-caffeine = pkgs.writeShellApplication {
    name = "vitrina-caffeine";
    runtimeInputs = with pkgs; [
      coreutils
      systemd
    ];
    text = ''
      f="''${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/vitrina-caffeine"
      if systemctl --user is-active --quiet vitrina-caffeine; then
        systemctl --user stop vitrina-caffeine
        rm -f "$f"
      else
        systemctl --user start vitrina-caffeine
        touch "$f"
      fi
    '';
  };

  # what the vitrina-locker unit runs: the lock screen (vitrina/Lock.qml), and
  # hyprlock if that can't run. Leaving the screen unlocked is never an outcome:
  # niri keeps the session locked when a locker dies, until another takes over.
  vitrina-locker = pkgs.writeShellApplication {
    name = "vitrina-locker";
    runtimeInputs = with pkgs; [
      quickshell
      hyprlock
      coreutils
    ];
    text = ''
      flag="$XDG_RUNTIME_DIR/vitrina-locked"
      rm -f "$flag"
      trap 'rm -f "$flag"' EXIT
      # without its PAM service no password would ever be accepted
      if [ -e /etc/pam.d/hyprlock ] && quickshell -p "${config.xdg.configHome}/vitrina/Lock.qml"; then
        exit 0
      fi
      (sleep 0.5 && touch "$flag") &
      if [ "''${VITRINA_LOCK_INSTANT:-0}" = 1 ]; then
        hyprlock --no-fade-in
      else
        hyprlock --grace "''${VITRINA_LOCK_GRACE:-0}"
      fi
    '';
  };

  # lock the session, idempotently, and return once it is locked (--wait: once
  # it is unlocked again). The locker is its own systemd unit, so restarting
  # whoever asked (hypridle, the shell) does not take the lock screen with it.
  # niri does not implement hyprland-lock-notify-v1, so hypridle cannot wait
  # for the locker before sleep; `vitrina-lock --instant` does.
  vitrina-lock = pkgs.writeShellApplication {
    name = "vitrina-lock";
    runtimeInputs = with pkgs; [
      systemd
      quickshell
      coreutils
    ];
    text = ''
      instant=0
      grace=0
      wait=0
      while [ $# -gt 0 ]; do
        case "$1" in
          --instant) instant=1 ;;
          --grace)
            grace="''${2:?--grace needs seconds}"
            shift
            ;;
          --wait) wait=1 ;;
          *)
            echo "usage: vitrina-lock [--instant] [--grace seconds] [--wait]" >&2
            exit 2
            ;;
        esac
        shift
      done

      running() {
        systemctl --user is-active --quiet vitrina-locker.service
      }

      flag="$XDG_RUNTIME_DIR/vitrina-locked"
      if running; then
        # asked again without a grace time: the one still running ends
        if [ "$grace" = 0 ]; then
          qs -p "${config.xdg.configHome}/vitrina/Lock.qml" ipc call lock seal >/dev/null 2>&1 || true
        fi
      else
        rm -f "$flag"
        export VITRINA_LOCK_INSTANT="$instant" VITRINA_LOCK_GRACE="$grace"
        systemd-run --user --quiet --collect --unit=vitrina-locker \
          --setenv=VITRINA_LOCK_INSTANT --setenv=VITRINA_LOCK_GRACE \
          --setenv=WAYLAND_DISPLAY --setenv=FROGIX_MAIN_SCREEN \
          ${lib.getExe vitrina-locker} || running
      fi

      for _ in $(seq 1 250); do
        [ -e "$flag" ] && break
        running || break
        sleep 0.02
      done
      [ -e "$flag" ] || { echo "the screen did not lock" >&2; exit 1; }

      if [ "$wait" = 1 ]; then
        while running; do sleep 0.3; done
      fi
    '';
  };

  # lock first, then suspend. Deterministic on niri where hypridle's sleep
  # inhibitor can't guarantee the lock is drawn before the machine sleeps.
  vitrina-lock-suspend = pkgs.writeShellApplication {
    name = "vitrina-lock-suspend";
    runtimeInputs = [
      vitrina-lock
      pkgs.systemd
    ];
    text = ''
      vitrina-lock --instant
      systemctl suspend
    '';
  };

  # screen recorder front-end around gpu-screen-recorder. Records the main
  # monitor (FROGIX_MAIN_SCREEN, falling back to the first monitor) with
  # desktop audio and an optional microphone, and keeps enough state in a
  # runtime file for the island to show status + elapsed time.
  vitrina-record = pkgs.writeShellApplication {
    name = "vitrina-record";
    runtimeInputs = with pkgs; [
      gpu-screen-recorder
      coreutils
    ];
    text = ''
      state="''${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/vitrina-record"
      outdir="''${XDG_VIDEOS_DIR:-$HOME/Videos}"
      monitor="''${FROGIX_MAIN_SCREEN:-}"

      recording() {
        [ -s "$state" ] || return 1
        read -r pid _ < "$state" || return 1
        kill -0 "$pid" 2>/dev/null
      }

      start() {
        if recording; then
          echo "already-recording"
          return 0
        fi
        mic=0
        audio=1
        while [ $# -gt 0 ]; do
          case "$1" in
            --monitor)
              if [ $# -ge 2 ]; then
                shift
                monitor="$1"
              fi
              ;;
            --mic) mic=1 ;;
            --no-audio) audio=0 ;;
          esac
          shift
        done
        if [ -z "$monitor" ]; then
          monitor="$(gpu-screen-recorder --list-monitors 2>/dev/null | head -n1 | cut -d'|' -f1)"
        fi
        [ -n "$monitor" ] || { echo "no monitor found" >&2; exit 1; }
        mkdir -p "$outdir"
        file="$outdir/recording_$(date +%Y-%m-%d_%H-%M-%S).mp4"
        args=(gpu-screen-recorder -w "$monitor" -f 60 -o "$file")
        if [ "$audio" = 1 ]; then
          args+=(-a default_output)
          if [ "$mic" = 1 ]; then
            args+=(-a default_input)
          fi
        fi
        nohup "''${args[@]}" >"$state.log" 2>&1 &
        printf '%s %s %s\n' "$!" "$(date +%s)" "$file" > "$state"
        echo "started $file"
      }

      stop() {
        if ! recording; then
          rm -f "$state"
          echo "idle"
          return 0
        fi
        read -r pid _ _ < "$state"
        kill -INT "$pid" 2>/dev/null || true
        for _ in $(seq 1 60); do
          kill -0 "$pid" 2>/dev/null || break
          sleep 0.1
        done
        rm -f "$state"
        echo "stopped"
      }

      status() {
        if recording; then
          read -r _ start file < "$state"
          echo "recording $(( $(date +%s) - start )) $file"
        else
          rm -f "$state"
          echo "idle"
        fi
      }

      cmd="''${1:-status}"
      shift 2>/dev/null || true
      case "$cmd" in
        start) start "$@" ;;
        stop) stop ;;
        toggle)
          if recording; then stop; else start "$@"; fi
          ;;
        status) status ;;
        *)
          echo "usage: vitrina-record start|stop|toggle|status" >&2
          exit 2
          ;;
      esac
    '';
  };

  # privacy indicator probe: prints "<mic> <cam>" (0 or 1 each) for active
  # microphone or webcam capture. Checks PipeWire running capture sources and
  # falls back to fuser on /dev/video* for direct V4L2 clients.
  vitrina-devices = pkgs.writeShellApplication {
    name = "vitrina-devices";
    runtimeInputs = with pkgs; [
      pipewire
      jq
      psmisc
      coreutils
    ];
    text = ''
      mic=0
      cam=0
      if dump="$(pw-dump 2>/dev/null)"; then
        read -r mic cam < <(printf '%s' "$dump" | jq -r '
          [ .[] | select(.type == "PipeWire:Interface:Node" and .info.state == "running") | (.info.props["media.class"] // "") ] as $c |
          (if ($c | any(. == "Audio/Source")) then 1 else 0 end),
          (if ($c | any(. == "Video/Source" or . == "Stream/Input/Video")) then 1 else 0 end)
        ' | paste -sd ' ' -) || true
      fi
      if [ "$cam" = 0 ] && compgen -G "/dev/video*" >/dev/null 2>&1; then
        if fuser /dev/video* >/dev/null 2>&1; then
          cam=1
        fi
      fi
      printf '%s %s\n' "''${mic:-0}" "''${cam:-0}"
    '';
  };

  # wallpaper/theme cycle controller: customizes or disables the wal-cycle
  # user timer via a systemd drop-in override, and supports immediate shuffle.
  vitrina-walcycle = pkgs.writeShellApplication {
    name = "vitrina-walcycle";
    runtimeInputs = with pkgs; [
      coreutils
      systemd
    ];
    text = ''
            state_dir="''${XDG_STATE_HOME:-$HOME/.local/state}"
            mins_file="$state_dir/vitrina-walcycle-mins"
            dropin_dir="''${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user/wal-cycle.timer.d"
            dropin="$dropin_dir/override.conf"
            default_mins="${toString config.frogix.pywal.cycleInterval}"
            locked=${lib.boolToString knobs."pywal.cycleInterval".locked}

            read_mins() {
              if ! "$locked" && [ -r "$mins_file" ]; then
                tr -d '[:space:]' < "$mins_file"
              else
                printf '%s' "$default_mins"
              fi
            }

            case "''${1:-status}" in
              status)
                mins="$(read_mins)"
                case "$mins" in ""|*[!0-9]*) mins="$default_mins" ;; esac
                if systemctl --user is-active --quiet wal-cycle.timer 2>/dev/null; then
                  printf '1 %s\n' "$mins"
                else
                  printf '0 %s\n' "$mins"
                fi
                ;;
              sync)
                # a rebuild may have decided it: drop what was chosen before
                if "$locked" && [ -e "$dropin" ]; then
                  rm -f "$dropin" "$mins_file"
                  systemctl --user daemon-reload >/dev/null 2>&1 || true
                  systemctl --user try-restart wal-cycle.timer >/dev/null 2>&1 || true
                fi
                ;;
              set)
                if "$locked"; then
                  echo "frogix.pywal.cycleInterval is set in the configuration" >&2
                  exit 1
                fi
                mins="''${2:-0}"
                case "$mins" in ""|*[!0-9]*) exit 2 ;; esac
                mkdir -p "$state_dir" "$dropin_dir"
                printf '%s\n' "$mins" > "$mins_file"
                if [ "$mins" -le 0 ]; then
                  cat > "$dropin" <<'EOF'
      [Timer]
      OnBootSec=
      OnUnitActiveSec=
      EOF
                  systemctl --user daemon-reload >/dev/null 2>&1 || true
                  systemctl --user stop wal-cycle.timer >/dev/null 2>&1 || true
                else
                  cat > "$dropin" <<EOF
      [Timer]
      OnBootSec=
      OnUnitActiveSec=
      OnBootSec=''${mins}min
      OnUnitActiveSec=''${mins}min
      EOF
                  systemctl --user daemon-reload >/dev/null 2>&1 || true
                  systemctl --user restart wal-cycle.timer >/dev/null 2>&1 || true
                fi
                ;;
              next)
                systemctl --user start wal-cycle.service >/dev/null 2>&1 || true
                ;;
              *)
                echo "usage: vitrina-walcycle status|set <mins>|next|sync" >&2
                exit 2
                ;;
            esac
    '';
  };

  # lists wallpaper image paths from FROGIX_WALLPAPERS_DIR for the Appearance
  # thumbnail grid, which only loads the ones in view.
  vitrina-wallpapers = pkgs.writeShellApplication {
    name = "vitrina-wallpapers";
    runtimeInputs = with pkgs; [
      coreutils
      findutils
    ];
    text = ''
      dir="''${FROGIX_WALLPAPERS_DIR:-${toString config.frogix.wallpapersDir}}"
      [ -d "$dir" ] || exit 0
      find "$dir" -maxdepth 3 -type f \( -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' -o -iname '*.webp' \) 2>/dev/null | sort
    '';
  };

  # vitrina/about.py, for the "This computer" page
  vitrina-about = pkgs.writeShellApplication {
    name = "vitrina-about";
    runtimeInputs = [ pkgs.pciutils ];
    text = "exec ${pkgs.python3.interpreter} ${./vitrina/about.py}";
  };

  # vitrina/lyrics_sources.py, for lyrics lrclib has no word timing for
  vitrina-lyrics = pkgs.writeShellApplication {
    name = "vitrina-lyrics";
    text = ''exec ${pkgs.python3.interpreter} ${./vitrina/lyrics_sources.py} "$@"'';
  };

  # removable drives for vitrina/Drives.qml. a disk with anything mounted
  # outside the places udisks uses belongs to the system and is left out.
  vitrina-drives = pkgs.writeShellApplication {
    name = "vitrina-drives";
    runtimeInputs = with pkgs; [
      coreutils
      jq
      libnotify
      systemd
      udisks
      util-linux
      xdg-utils
    ];
    text = ''
      parent() { echo "/dev/$(lsblk -ndo PKNAME "$1" | head -n1)"; }
      where() { lsblk -ndo MOUNTPOINT "$1" | head -n1; }

      case "''${1:-list}" in
        list)
          lsblk -J -o PATH,LABEL,SIZE,RM,TRAN,MOUNTPOINT,FSTYPE,TYPE,MODEL | jq -c '
            def outside: . != null and (test("^/(run/)?media/") | not);
            [ .blockdevices[]
              | select(.type == "disk" and (.rm or .tran == "usb" or .tran == "mmc"))
              | . as $disk
              | [ $disk, ($disk.children // [])[] ] as $all
              | select(any($all[] | .. | objects | .mountpoint; outside) | not)
              | $all[]
              | select(.fstype != null)
              | { path, size, name: (.label // (($disk.model // "") | gsub("^ +| +$"; "") | select(. != "")) // "External drive") }
            ]'
          ;;
        watch)
          exec stdbuf -oL udevadm monitor --udev --subsystem-match=block
          ;;
        open)
          if [ -z "$(where "$2")" ] && ! error="$(udisksctl mount -b "$2" 2>&1 >/dev/null)"; then
            notify-send -a Drives -i drive-removable-media "Couldn't open the drive" "$error"
            exit 1
          fi
          xdg-open "$(where "$2")"
          ;;
        eject)
          disk="$(parent "$2")"
          [ -b "$disk" ] || disk="$2"
          for part in $(lsblk -nro PATH "$disk"); do
            [ -n "$(where "$part")" ] || continue
            if ! udisksctl unmount -b "$part" >/dev/null 2>&1; then
              notify-send -a Drives -i drive-removable-media "The drive is still in use" "Close the files on it and try again."
              exit 1
            fi
          done
          if [ "$(lsblk -ndo TRAN "$disk")" = "usb" ]; then
            udisksctl power-off -b "$disk" >/dev/null 2>&1 || true
          fi
          notify-send -a Drives -i drive-removable-media "Safe to unplug" "Everything has been saved to the drive."
          ;;
        announce)
          if [ "$(notify-send -a Drives -i drive-removable-media -A open=Open "$3" "Plugged in")" = "open" ]; then
            exec "$0" open "$2"
          fi
          ;;
        *)
          echo "usage: vitrina-drives list|watch|open PATH|eject PATH|announce PATH NAME" >&2
          exit 2
          ;;
      esac
    '';
  };

  # lightweight CPU / RAM / temperature probe for the Controls footer strip.
  # Prints "<cpu%> <ram%> <tempC>" (tempC is "-" if no thermal sensor found).
  vitrina-sysstats = pkgs.writeShellApplication {
    name = "vitrina-sysstats";
    runtimeInputs = with pkgs; [
      coreutils
      gawk
    ];
    text = ''
      read -r _ u1 n1 s1 i1 w1 q1 sq1 st1 _ < /proc/stat
      sleep 0.15
      read -r _ u2 n2 s2 i2 w2 q2 sq2 st2 _ < /proc/stat
      t1=$((u1+n1+s1+i1+w1+q1+sq1+st1))
      t2=$((u2+n2+s2+i2+w2+q2+sq2+st2))
      dt=$((t2 - t1))
      di=$(( (i2 + w2) - (i1 + w1) ))
      if [ "$dt" -gt 0 ]; then
        cpu=$(( (dt - di) * 100 / dt ))
      else
        cpu=0
      fi

      ram="$(awk '/MemTotal:/ {t=$2} /MemAvailable:/ {a=$2} END { if (t>0) printf "%d", (t-a)*100/t; else print 0 }' /proc/meminfo)"

      temp="-"
      for f in /sys/class/hwmon/hwmon*/temp1_input /sys/class/thermal/thermal_zone*/temp; do
        if [ -r "$f" ]; then
          raw="$(cat "$f" 2>/dev/null || true)"
          case "$raw" in
            *[!0-9]*|"") continue ;;
            *)
              if [ "$raw" -gt 1000 ]; then
                temp=$((raw / 1000))
                break
              fi
              ;;
          esac
        fi
      done

      printf '%s %s %s\n' "$cpu" "$ram" "$temp"
    '';
  };

  # the music player and editor are nixos-side choices (frogix.packages and
  # frogix.shell), read through nixosConfig; standalone home-manager eval (the
  # docs pass) has no nixosConfig, and the emacs area is the editor fallback.
  music =
    if nixosConfig != null && nixosConfig.frogix.packages.music then
      nixosConfig.frogix.packages.musicPlayer
    else
      null;

  editor =
    if nixosConfig != null && nixosConfig.frogix.shell.editor != null then
      nixosConfig.frogix.shell.editor
    else if config.frogix.emacs.enable then
      "emacsclient -c"
    else
      null;

  item = key: label: { inherit key label; };

  # the hotkey cheatsheet is generated here (not hardcoded in shell.qml) so it
  # only lists binds whose area is actually on. keep it in sync with the binds
  # in modules/home-manager/niri.nix.
  hotkeyGroups = [
    {
      name = "apps";
      items = [
        (item "mod+d" "App Launcher")
        (item "mod+b" "Browser")
      ]
      ++ lib.optionals config.frogix.kitty.enable [
        (item "mod+enter" "Terminal")
      ]
      ++ lib.optionals (editor != null) [
        (item "mod+o" "Editor")
      ]
      ++ [ (item "mod+e" "Files") ]
      ++ lib.optionals (music != null) [
        (item "mod+l" "Music Player")
      ]
      ++ [
        (item "mod+r" "Clipboard")
        (item "mod+c" "Calculator")
        (item "mod+i" "Settings")
        (item "mod+." "Emoji")
      ];
    }
    {
      name = "windows";
      items = [
        (item "mod+t" "Close Window")
        (item "mod+w" "Window Switcher")
        (item "mod+f" "Fullscreen")
        (item "mod+s" "Maximize")
        (item "mod+p" "Float")
        (item "mod+j / mod+k" "Focus Down / Up")
        (item "mod+left / mod+right" "Focus Column")
        (item "mod+shift+left / mod+shift+right" "Move Column")
        (item "mod+shift+j / mod+shift+k" "Move Down / Up")
        (item "mod+[ / mod+]" "Join / Split Column")
        (item "mod+minus / mod+=" "Column Width")
        (item "mod+tab / mod+`" "Monitor Right / Left")
        (item "mod+ctrl+tab / mod+ctrl+`" "Move To Monitor")
      ];
    }
    {
      name = "workspaces";
      items = [
        (item "mod+1..9" "Focus Workspace")
        (item "mod+ctrl+1..9" "Move To Workspace")
        (item "mod+pgup / mod+pgdn" "Workspace Up / Down")
        (item "mod+ctrl+pgup / mod+ctrl+pgdn" "Move Up / Down")
        (item "super+wheel" "Switch Workspace / Column")
      ];
    }
    {
      name = "system";
      items = [
        (item "print" "Screenshot")
        (item "shift+print" "Copy Screen")
        (item "ctrl+print" "Copy Window")
        (item "super+shift+print" "Save Screen")
        (item "super+ctrl+print" "Save Window")
      ]
      ++ lib.optionals config.frogix.pywal.enable [
        (item "mod+shift+w" "Next Wallpaper")
        (item "mod+shift+l" "Light / Dark")
      ]
      ++ [
        (item "mod+n" "Night Light")
        (item "xf86audioplay" "Play / Pause")
        (item "xf86audionext / xf86audioprev" "Next / Previous Song")
        (item "xf86audioraisevolume / xf86audiolowervolume" "Volume Up / Down")
        (item "xf86audiomute" "Mute Sound")
        (item "xf86audiomicmute / f17" "Mute Microphone")
        (item "xf86monbrightnessup / down" "Brightness")
        (item "mod+shift+/" "This List")
      ];
    }
  ];

  look = config.frogix.look;
  daylight = config.frogix.daylight;
  hasWeather = daylight.latitude != null && daylight.longitude != null;
  weatherUrl =
    if hasWeather then
      "https://api.open-meteo.com/v1/forecast?latitude=${toString daylight.latitude}&longitude=${toString daylight.longitude}&current=temperature_2m,weather_code&timezone=auto"
    else
      "";
  lookQml = pkgs.writeText "Look.qml" (
    lib.concatStringsSep "\n" (
      [
        "pragma Singleton"
        "import QtQuick"
        "import Quickshell"
        "Singleton {"
      ]
      ++ lib.mapAttrsToList (name: value: "    readonly property int ${name}: ${toString value}") {
        windowRadius = look.radius.window;
        panelRadius = look.radius.panel;
        cardRadius = look.radius.card;
        controlRadius = look.radius.control;
        focusRingWidth = if config.frogix.pywal.enable then look.focusRingWidth else 0;
        inherit (look) gap barHeight;
      }
      ++ [
        "    readonly property string uiFont: ${builtins.toJSON look.uiFont}"
        "    readonly property string boldFont: ${builtins.toJSON look.boldFont}"
        "    readonly property bool hasWeather: ${lib.boolToString hasWeather}"
        "    readonly property string weatherUrl: ${builtins.toJSON weatherUrl}"
        "}\n"
      ]
    )
  );

  hotkeysJson = pkgs.writeText "vitrina-hotkeys.json" (builtins.toJSON hotkeyGroups);
  workspaceIconsJson = pkgs.writeText "vitrina-workspace-icons.json" (
    builtins.toJSON cfg.workspaceIcons
  );
in
{
  options.frogix."vitrina".enable =
    lib.mkOption {
      type = lib.types.bool;
      default = config.frogix.enable;
      description = "quickshell shell packages + config, including the lock screen (vitrina-lock)";
    }
    // {
      ui = {
        displayName = "Desktop shell";
        summary = "Bar, launcher, settings, lock screen";
        area = "Desktop shell";
        category = "Desktop";
      };
    };

  options.frogix."vitrina".extraLyrics =
    lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        When lrclib.net has no word-by-word timing for a song, also ask
        NetEase, Kugou, the AMLL TTML database (on GitHub) and BetterLyrics.
        Each is sent the song's title and artist. Turn it off to use lrclib
        only.
      '';
    }
    // {
      ui = {
        displayName = "More lyrics sources";
        summary = "Ask other services for word timing";
      };
    };

  options.frogix."vitrina".workspaceIcons =
    lib.mkOption {
      type = lib.types.listOf (
        lib.types.submodule {
          options = {
            icon = lib.mkOption {
              type = lib.types.str;
              description = "a glyph of Maple Mono NF";
            };
            apps = lib.mkOption {
              type = lib.types.listOf lib.types.str;
              description = "app ids, where * stands for anything, or title:text for a window title containing text";
            };
          };
        }
      );
      default = [
        # games
        {
          icon = "";
          apps = [
            "steam_app_*"
            "gamescope"
            "*.exe"
          ];
        }
        # code
        {
          icon = "";
          apps = [
            "emacs"
            "code"
            "codium"
            "dev.zed.Zed"
            "jetbrains-*"
            "title:nvim"
          ];
        }
        # chat
        {
          icon = "";
          apps = [
            "vesktop"
            "discord"
            "org.telegram.desktop"
            "signal"
            "Element"
            "title:iamb"
          ];
        }
        # video
        {
          icon = "";
          apps = [
            "mpv"
            "vlc"
            "com.stremio.stremio"
            "title:YouTube"
            "title:Twitch"
          ];
        }
        # music
        {
          icon = "";
          apps = [
            "feishin"
            "spotify"
          ];
        }
        # mail
        {
          icon = "";
          apps = [
            "thunderbird"
            "org.gnome.Geary"
          ];
        }
        # documents
        {
          icon = "";
          apps = [
            "obsidian"
            "org.pwmt.zathura"
            "org.gnome.Evince"
            "libreoffice-*"
            "calibre-*"
          ];
        }
        # pictures
        {
          icon = "";
          apps = [
            "org.gnome.Loupe"
            "gimp"
            "org.kde.krita"
            "org.inkscape.Inkscape"
          ];
        }
        # web
        {
          icon = "󰖟";
          apps = [
            "org.qutebrowser.qutebrowser"
            "qute"
            "firefox"
            "chromium*"
            "google-chrome"
            "librewolf"
            "zen*"
          ];
        }
        # terminal
        {
          icon = "";
          apps = [
            "kitty"
            "foot"
            "Alacritty"
            "com.mitchellh.ghostty"
            "org.wezfurlong.wezterm"
          ];
        }
        # files
        {
          icon = "";
          apps = [
            "nemo"
            "org.gnome.Nautilus"
            "thunar"
          ];
        }
      ];
      defaultText = lib.literalMD "icons for games, code, chat, video, music, mail, documents, pictures, web, terminals and files";
      description = ''
        the icon a workspace gets on the bar for what is on it: the first entry
        naming one of its windows wins, so their order is their priority.
        workspaces with only other windows get a plain window icon
      '';
    }
    // {
      ui = {
        displayName = "Workspace icons";
        summary = "Which icon the bar gives each app";
        input = "icons";
      };
    };

  config = lib.mkIf cfg.enable {
    home.sessionVariables = {
      FROGIX_MAIN_SCREEN = config.frogix.screens.main;
      FROGIX_WALLPAPERS_DIR = toString config.frogix.wallpapersDir;
    };
    home.packages = [
      pkgs.quickshell
      pkgs.playerctl
      pkgs.pulseaudio
      pkgs.ddcutil
      pkgs.wlsunset
      pkgs.libqalculate
      pkgs.curl # lyrics + calendar weather fetch
      pkgs.libnotify # timer & color-picker notifications
      vitrina-bright
      vitrina-colorpick
      vitrina-nightlight
      vitrina-caffeine
      vitrina-lock
      vitrina-lock-suspend
      vitrina-record
      vitrina-devices
      vitrina-walcycle
      vitrina-wallpapers
      vitrina-about
      vitrina-lyrics
      vitrina-drives
      vitrina-sysstats
    ];

    # keep libqalculate's exchange-rate cache fresh so the launcher's qalc
    # calls never block on a network fetch mid-query
    systemd.user.services.qalculate-exrates = {
      Unit.Description = "Refresh qalculate exchange rates";
      Service = {
        Type = "oneshot";
        ExecStart = "${pkgs.libqalculate}/bin/qalc -e -t --color=0 -- 1";
      };
    };

    systemd.user.timers.qalculate-exrates = {
      Unit.Description = "Daily qalculate exchange rate refresh";
      Timer = {
        OnCalendar = "daily";
        Persistent = true;
      };
      Install.WantedBy = [ "timers.target" ];
    };

    # caffeine: unit exists but never autostarts — the island toggle (or
    # systemctl --user start vitrina-caffeine) owns it. While running it holds
    # a logind idle inhibitor, so hypridle never blanks, locks or powers off
    # outputs from idleness; manual hyprlock and logind suspend are untouched.
    systemd.user.services.vitrina-caffeine = {
      Unit.Description = "Caffeine (inhibit idle while running)";
      Service = {
        ExecStart = "${pkgs.systemd}/bin/systemd-inhibit --what=idle --who=vitrina --mode=block sleep infinity";
        Restart = "on-failure";
      };
    };

    # night light: starts with the session so on/auto survive a relogin, and
    # exits straight away when the saved mode is off. vitrina-nightlight
    # restarts it on every change; the temperature slider can do that more
    # often than systemd's default start limit allows.
    systemd.user.services.wlsunset = {
      Unit = {
        Description = "Night light (color temperature schedule)";
        PartOf = [ "graphical-session.target" ];
        After = [ "graphical-session.target" ];
        StartLimitIntervalSec = 0;
      };
      Service = {
        ExecStart = lib.getExe nightlight-run;
        Restart = "on-failure";
        RestartSec = 2;
      };
      Install.WantedBy = [ "graphical-session.target" ];
    };

    xdg.configFile."vitrina" = {
      # ship the static qml plus the generated hotkey cheatsheet as one dir;
      # symlink the directory as a whole so onChange fires once per rebuild
      # and restarts any running quickshell instance inside the user's session.
      source = pkgs.runCommand "vitrina-config" { nativeBuildInputs = [ pkgs.qt6.qtshadertools ]; } ''
        cp -r ${./vitrina} $out
        chmod -R u+w $out
        rm $out/about.py $out/lyrics_sources.py
        for f in $out/shaders/*.frag; do
          qsb --glsl "100 es,120,150" --hlsl 50 --msl 12 -o "$f.qsb" "$f"
        done
        cp ${hotkeysJson} $out/hotkeys.json
        cp ${workspaceIconsJson} $out/workspace-icons.json
        cp ${lookQml} $out/Look.qml
      '';
      onChange = ''
        uid="$(id -u)"
        export XDG_RUNTIME_DIR="''${XDG_RUNTIME_DIR:-/run/user/$uid}"
        # match via quickshell's runtime registry first: after a crash-handler
        # auto-restart, argv drops "-p .../vitrina" so pgrep alone misses it.
        if ${pkgs.quickshell}/bin/qs kill --any-display -p "${config.xdg.configHome}/vitrina" >/dev/null 2>&1 \
          || ${pkgs.procps}/bin/pkill -u "$uid" -f "/bin/(\.quickshell-wrapped|quickshell) .*vitrina$" >/dev/null 2>&1; then
          sleep 0.3
          niri_sock="''${NIRI_SOCKET:-}"
          if [ -z "$niri_sock" ]; then
            for s in "$XDG_RUNTIME_DIR"/niri*.sock; do
              if [ -S "$s" ]; then
                niri_sock="$s"
                break
              fi
            done
          fi
          if [ -n "$niri_sock" ]; then
            NIRI_SOCKET="$niri_sock" ${pkgs.niri}/bin/niri msg action spawn -- \
              ${pkgs.quickshell}/bin/quickshell -p "${config.xdg.configHome}/vitrina" >/dev/null 2>&1 || true
          else
            ${pkgs.systemd}/bin/systemd-run --user --quiet --collect -p KillMode=process \
              ${pkgs.quickshell}/bin/quickshell -p "${config.xdg.configHome}/vitrina" || true
          fi
        fi
      '';
    };

    xdg.desktopEntries.frogix-settings = {
      name = "Settings";
      comment = "Change how this computer looks and works";
      icon = "preferences-system";
      exec = ''${pkgs.quickshell}/bin/qs -p ${config.xdg.configHome}/vitrina ipc call vitrina settings ""'';
      categories = [
        "Settings"
        "System"
      ];
    };

    # emoji search dataset, from the rofi plugin of the same name
    xdg.dataFile."vitrina/emojis.txt".source = "${pkgs.rofi-emoji}/share/rofi-emoji/all_emojis.txt";
  };
}
