# Focused-window CPU priority.
#
# Why this replaces scx_lavd instead of running on top of it: lavd ignores
# cgroup cpu.weight and barely reacts to nice. Measured 2026-12-24 on scx_lavd
# 1.1.5 with every core saturated, weights 1000 and 20 got identical CPU time.
# The kernel's default scheduler (EEVDF) honours the weights.
#
# Removal condition: lavd gains cpu.weight support (then drop the scx override),
# or niri/systemd boost the focused app's cgroup themselves.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.frogix."focus-priority";

  daemon = pkgs.writeShellApplication {
    name = "frogix-focus-priority";
    runtimeInputs = [
      pkgs.niri
      pkgs.jq
      pkgs.gawk
      pkgs.procps
      pkgs.systemd
    ];
    text = ''
      boost=${toString cfg.weight}
      declare -A previous=() # boosted unit -> weight to restore

      # Units under app.slice holding the window's process or any descendant.
      # Electron and Chromium apps split themselves over several scopes, so the
      # window's own pid is not enough.
      units_of() {
        ps -eo pid=,ppid=,cgroup= | awk -v root="$1" '
          { parent[$1] = $2; cgroup[$1] = $3 }
          END {
            for (pid in parent) {
              p = pid
              while (p != root && p > 1 && (p in parent)) p = parent[p]
              if (p != root) continue
              if (match(cgroup[pid], /\/app\.slice\/.*/)) {
                n = split(substr(cgroup[pid], RSTART), part, "/")
                for (i = 3; i <= n; i++)
                  if (part[i] ~ /\.(scope|service)$/) { print part[i]; break }
              }
            }
          }' | sort -u
      }

      set_weight() {
        # the app may have exited in the meantime
        systemctl --user set-property --runtime -- "$1" "CPUWeight=$2" 2>/dev/null || true
      }

      restore_all() {
        local unit
        for unit in "''${!previous[@]}"; do
          set_weight "$unit" "''${previous[$unit]}"
        done
        previous=()
      }
      trap restore_all EXIT
      trap 'exit 0' TERM INT

      apply() {
        local pid unit weight
        local -A wanted=()
        pid=$(niri msg --json focused-window | jq -r '.pid // empty') || return 0
        # nothing focused (empty workspace, launcher): keep the last app boosted
        [ -n "$pid" ] || return 0

        while read -r unit; do
          [ -n "$unit" ] && wanted[$unit]=1
        done < <(units_of "$pid")

        for unit in "''${!previous[@]}"; do
          if [ -z "''${wanted[$unit]:-}" ]; then
            set_weight "$unit" "''${previous[$unit]}"
            unset "previous[$unit]"
          fi
        done
        for unit in "''${!wanted[@]}"; do
          [ -z "''${previous[$unit]:-}" ] || continue
          weight=$(systemctl --user show -p CPUWeight --value -- "$unit")
          # Restore an explicit 100 rather than "unset": otherwise systemd
          # turns the cpu controller off and on again at every focus change.
          case "$weight" in
            "" | *[!0-9]*) weight=100 ;;
          esac
          previous[$unit]=$weight
          set_weight "$unit" "$boost"
        done
      }

      while read -r _; do
        # collapse bursts (focus-follows-mouse sweeping across windows)
        while read -r -t 0.1 _; do :; done
        apply
      done < <(niri msg --json event-stream \
        | jq --unbuffered -c 'select(.WindowFocusChanged or .WindowsChanged or .WindowOpenedOrChanged.window.is_focused) | 1')
    '';
  };
in
{
  options.frogix."focus-priority" = {
    enable = lib.mkOption {
      type = lib.types.bool;
      # off by default: it swaps the CPU scheduler, and only works under niri
      default = false;
      description = ''
        give the focused niri window's application a larger share of the CPU
        than background applications whenever the CPU is busy. Turns off the
        scx_lavd scheduler that `frogix.boot` enables, because it ignores
        these priorities. Applications launched from the same process share one
        priority.
      '';
    };
    weight = lib.mkOption {
      type = lib.types.ints.between 100 10000;
      default = 1000;
      description = "CPU weight of the focused application; background applications have 100";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = !config.services.scx-loader.enable;
        message = ''frogix."focus-priority" needs services.scx-loader.enable = false: scx schedulers such as scx_lavd ignore CPU weights.'';
      }
    ];

    # beats the mkDefault in boot.nix, still loses to a plain host value
    services.scx-loader.enable = lib.mkOverride 900 false;

    # Weights only compete between siblings, so the levels above the apps need
    # them too: the desktop over system services (nix builds, romm, ...), and
    # the compositor and audio over all apps.
    systemd.slices.user.sliceConfig.CPUWeight = 500;
    systemd.user.slices.session.sliceConfig.CPUWeight = 500;

    systemd.user.services.frogix-focus-priority = {
      description = "Raise the CPU weight of the focused niri window";
      wantedBy = [ "graphical-session.target" ];
      partOf = [ "graphical-session.target" ];
      after = [ "graphical-session.target" ];
      serviceConfig = {
        ExecStart = lib.getExe daemon;
        Restart = "always";
        RestartSec = 2;
        Slice = "session.slice";
      };
    };
  };
}
