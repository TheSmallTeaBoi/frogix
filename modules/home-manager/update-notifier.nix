{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:
let
  cfg = config.frogix.updateNotifier;
  # clean flake builds expose the git commit in inputs.self.rev; dirty trees
  # omit it, so fall back to empty string and rely on last-seen-upstream-rev.
  builtRev = inputs.self.rev or "";
  changelogFile = ../../CHANGELOG.md;

  frogix-changelog = pkgs.writeShellApplication {
    name = "frogix-changelog";
    runtimeInputs = with pkgs; [
      coreutils
      gawk
    ];
    text = ''
      CHANGELOG_FILE="${changelogFile}"
      STATE_DIR="''${XDG_STATE_HOME:-$HOME/.local/state}/frogix"
      STATE_FILE="$STATE_DIR/last-seen-changelog"

      latest_heading="$(awk '/^## / { print; exit }' "$CHANGELOG_FILE")"

      print_unread() {
        local last_seen="$1"
        awk -v last="$last_seen" '
          /^## / {
            if (found_last) exit
            if (last != "" && $0 == last) { found_last = 1; exit }
            count++
            in_entry = 1
          }
          in_entry { lines[++n] = $0; entry_idx[n] = count }
          END {
            if (count == 0) exit
            limit = found_last ? count : 1
            for (i = 1; i <= n; i++) {
              if (entry_idx[i] <= limit) print lines[i]
            }
          }
        ' "$CHANGELOG_FILE"
      }

      cmd="''${1:-unread}"
      case "$cmd" in
        --all|all)
          cat "$CHANGELOG_FILE"
          ;;
        --ack|ack)
          if [ -n "$latest_heading" ]; then
            mkdir -p "$STATE_DIR"
            printf '%s\n' "$latest_heading" > "$STATE_FILE"
          fi
          ;;
        --seed)
          if [ ! -f "$STATE_FILE" ] && [ -n "$latest_heading" ]; then
            mkdir -p "$STATE_DIR"
            printf '%s\n' "$latest_heading" > "$STATE_FILE"
          fi
          ;;
        --summary)
          [ -f "$STATE_FILE" ] || exit 0
          [ -n "$latest_heading" ] || exit 0
          last_seen="$(cat "$STATE_FILE")"
          [ "$last_seen" = "$latest_heading" ] && exit 0

          mapfile -t headings < <(print_unread "$last_seen" | awk '/^## / { sub(/^## /, ""); print }')
          count="''${#headings[@]}"
          [ "$count" -gt 0 ] || exit 0

          if [ "$count" -eq 1 ]; then
            printf '[frogix] 1 new changelog entry since your last update:\n'
          else
            printf '[frogix] %d new changelog entries since your last update:\n' "$count"
          fi
          shown=0
          for h in "''${headings[@]}"; do
            if [ "$shown" -lt 5 ]; then
              printf '  - %s\n' "$h"
            fi
            shown=$((shown + 1))
          done
          if [ "$count" -gt 5 ]; then
            printf '  ... and %d more\n' "$((count - 5))"
          fi
          printf "  run 'frogix-changelog' to read (and dismiss).\n"
          ;;
        --unread|unread)
          last_seen=""
          if [ -f "$STATE_FILE" ]; then
            last_seen="$(cat "$STATE_FILE")"
          fi
          if [ -n "$latest_heading" ] && [ "$last_seen" = "$latest_heading" ]; then
            printf "frogix changelog is up to date (run 'frogix-changelog --all' to view full history).\n"
            exit 0
          fi
          output="$(print_unread "$last_seen")"
          if [ -n "$output" ]; then
            printf '%s\n' "$output"
          else
            printf "frogix changelog is up to date (run 'frogix-changelog --all' to view full history).\n"
          fi
          if [ -n "$latest_heading" ]; then
            mkdir -p "$STATE_DIR"
            printf '%s\n' "$latest_heading" > "$STATE_FILE"
          fi
          ;;
        -h|--help|help)
          cat <<'EOF'
      Usage: frogix-changelog [unread | --all | --ack | --summary]

        unread      Show changelog entries added since you last read them and mark as read (default)
        --all       Show the full frogix changelog
        --ack       Mark the current changelog as read without printing
        --summary   Print a compact one-line-per-entry reminder if anything is unread
      EOF
          ;;
        *)
          printf 'frogix-changelog: unknown option: %s\n' "$cmd" >&2
          exit 2
          ;;
      esac
    '';
  };

  frogix-update-check = pkgs.writeShellApplication {
    name = "frogix-update-check";
    runtimeInputs =
      with pkgs;
      [
        coreutils
        git
      ]
      ++ lib.optional cfg.desktopNotifications pkgs.libnotify;
    text = ''
      REPO_URL=${lib.escapeShellArg cfg.repoUrl}
      BRANCH=${lib.escapeShellArg cfg.branch}
      BUILT_REV=${lib.escapeShellArg builtRev}
      DESKTOP_NOTIFY=${if cfg.desktopNotifications then "1" else "0"}

      STATE_DIR="''${XDG_STATE_HOME:-$HOME/.local/state}/frogix"
      LAST_SEEN_FILE="$STATE_DIR/last-seen-upstream-rev"
      NOTICE_FILE="$STATE_DIR/update-available"

      send_notification() {
        local short_rev="$1"
        [ "$DESKTOP_NOTIFY" = "1" ] || return 0
        if [ -n "''${DBUS_SESSION_BUS_ADDRESS:-}" ] || [ -S "/run/user/$(id -u)/bus" ]; then
          notify-send \
            -a "frogix" \
            -u normal \
            "frogix update available" \
            "New commits on $BRANCH ($short_rev). Run 'frogix-update' then 'nixb'." \
            2>/dev/null || true
        fi
      }

      cmd="''${1:-check}"
      case "$cmd" in
        --ack|ack)
          rm -f "$NOTICE_FILE"
          exit 0
          ;;
        --status|status)
          printf 'repo:       %s (%s)\n' "$REPO_URL" "$BRANCH"
          printf 'built rev:  %s\n' "''${BUILT_REV:-<dirty tree>}"
          if [ -f "$LAST_SEEN_FILE" ]; then
            printf 'upstream:   %s\n' "$(cat "$LAST_SEEN_FILE")"
          else
            printf 'upstream:   <not checked yet>\n'
          fi
          if [ -f "$NOTICE_FILE" ]; then
            printf 'status:     update available\n'
          else
            printf 'status:     up to date (or acknowledged)\n'
          fi
          exit 0
          ;;
        check|--force|force)
          ;;
        -h|--help|help)
          cat <<'EOF'
      Usage: frogix-update-check [check | --force | --ack | --status]

        check     Poll upstream and notify once per new commit (default, used by timer)
        --force   Poll upstream now and print the result
        --ack     Dismiss the pending terminal update reminder
        --status  Show built revision and last-checked upstream revision
      EOF
          exit 0
          ;;
        *)
          printf 'frogix-update-check: unknown option: %s\n' "$cmd" >&2
          exit 2
          ;;
      esac

      # exit 0 when offline so the systemd user unit does not enter a failed
      # state on laptops without network.
      out="$(timeout 15 env GIT_TERMINAL_PROMPT=0 git ls-remote --heads "$REPO_URL" "refs/heads/$BRANCH" 2>/dev/null || true)"
      remote_rev=""
      if [ -n "$out" ]; then
        read -r remote_rev _ <<< "$out"
      fi
      if [ -z "$remote_rev" ]; then
        if [ "$cmd" = "--force" ] || [ "$cmd" = "force" ]; then
          printf 'frogix-update-check: could not reach %s (%s)\n' "$REPO_URL" "$BRANCH" >&2
          exit 1
        fi
        exit 0
      fi

      mkdir -p "$STATE_DIR"
      last_seen=""
      if [ -f "$LAST_SEEN_FILE" ]; then
        last_seen="$(cat "$LAST_SEEN_FILE")"
      fi

      # if running the exact upstream commit, clear any stale notice.
      if [ -n "$BUILT_REV" ] && [ "$remote_rev" = "$BUILT_REV" ]; then
        printf '%s\n' "$remote_rev" > "$LAST_SEEN_FILE"
        rm -f "$NOTICE_FILE"
        if [ "$cmd" = "--force" ] || [ "$cmd" = "force" ]; then
          printf 'frogix is up to date (%s).\n' "''${remote_rev:0:7}"
        fi
        exit 0
      fi

      # first run on a dirty build: seed with current upstream so we notify on
      # the next upstream commit instead of spuriously firing immediately.
      if [ -z "$last_seen" ]; then
        if [ -n "$BUILT_REV" ]; then
          last_seen="$BUILT_REV"
        else
          printf '%s\n' "$remote_rev" > "$LAST_SEEN_FILE"
          if [ "$cmd" = "--force" ] || [ "$cmd" = "force" ]; then
            printf 'seeded upstream tracking at %s (built from dirty tree).\n' "''${remote_rev:0:7}"
          fi
          exit 0
        fi
      fi

      if [ "$remote_rev" != "$last_seen" ] || [ "$cmd" = "--force" ] || [ "$cmd" = "force" ]; then
        if [ "$remote_rev" != "$last_seen" ]; then
          printf '%s\n' "$remote_rev" > "$LAST_SEEN_FILE"
          printf 'REMOTE_REV=%s\nBUILT_REV=%s\n' "$remote_rev" "$BUILT_REV" > "$NOTICE_FILE"
          send_notification "''${remote_rev:0:7}"
        fi
        if [ "$cmd" = "--force" ] || [ "$cmd" = "force" ]; then
          if [ "$remote_rev" = "$last_seen" ]; then
            printf 'no new upstream commits since last check (%s).\n' "''${remote_rev:0:7}"
          else
            printf 'frogix update available: %s\n' "''${remote_rev:0:7}"
          fi
        fi
      fi
    '';
  };

  frogix-shell-notice = pkgs.writeShellApplication {
    name = "frogix-shell-notice";
    runtimeInputs = with pkgs; [
      coreutils
    ];
    text = ''
      BUILT_REV=${lib.escapeShellArg builtRev}
      STATE_DIR="''${XDG_STATE_HOME:-$HOME/.local/state}/frogix"
      NOTICE_FILE="$STATE_DIR/update-available"

      if [ -f "$NOTICE_FILE" ]; then
        remote_rev=""
        saved_built=""
        while IFS='=' read -r k v; do
          case "$k" in
            REMOTE_REV) remote_rev="$v" ;;
            BUILT_REV) saved_built="$v" ;;
          esac
        done < "$NOTICE_FILE"

        # if the host has since been rebuilt to a different clean revision (or
        # directly to remote_rev), the old notice is stale — clear it.
        if [ -n "$BUILT_REV" ] && { [ "$BUILT_REV" != "$saved_built" ] || [ "$BUILT_REV" = "$remote_rev" ]; }; then
          rm -f "$NOTICE_FILE"
        elif [ -n "$remote_rev" ]; then
          printf "[frogix] upstream update available (%s) — run 'frogix-update' then 'nixb', or 'frogix-update-check --ack' to dismiss.\n" "''${remote_rev:0:7}"
        fi
      fi

      ${lib.getExe frogix-changelog} --summary
    '';
  };

  frogix-update = pkgs.writeShellApplication {
    name = "frogix-update";
    runtimeInputs = with pkgs; [
      coreutils
      git
    ];
    text = ''
      BRANCH=${lib.escapeShellArg cfg.branch}
      DEFAULT_REPO_DIR=${lib.escapeShellArg "${config.home.homeDirectory}/frogix"}

      case "''${1:-}" in
        -h|--help|help)
          cat <<EOF
      Usage: frogix-update [repo-dir]

      Safely update a frogix checkout (default: $DEFAULT_REPO_DIR) from origin/$BRANCH:
        1. Fails if any file outside hosts/ has local modifications or unpushed commits.
        2. Stashes local hosts/ changes (including untracked/staged files).
        3. Updates to origin/$BRANCH.
        4. Re-applies the stashed hosts/ changes and stages hosts/ for flakes.
      EOF
          exit 0
          ;;
      esac

      REPO_DIR="''${1:-$DEFAULT_REPO_DIR}"
      if [ ! -d "$REPO_DIR" ] || ! git -C "$REPO_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
        printf 'frogix-update: not a git repository: %s\n' "$REPO_DIR" >&2
        exit 1
      fi

      git_dir="$(git -C "$REPO_DIR" rev-parse --git-dir)"
      case "$git_dir" in
        /*) ;;
        *) git_dir="$REPO_DIR/$git_dir" ;;
      esac

      if [ -f "$git_dir/MERGE_HEAD" ] || [ -d "$git_dir/rebase-merge" ] || [ -d "$git_dir/rebase-apply" ] || [ -f "$git_dir/CHERRY_PICK_HEAD" ] || [ -f "$git_dir/BISECT_LOG" ]; then
        printf 'frogix-update: repository has an in-progress git operation (merge/rebase/cherry-pick/bisect). Resolve it first.\n' >&2
        exit 1
      fi

      if ! git -C "$REPO_DIR" symbolic-ref -q HEAD >/dev/null 2>&1; then
        printf 'frogix-update: HEAD is detached. Check out a branch first.\n' >&2
        exit 1
      fi

      if ! git -C "$REPO_DIR" remote get-url origin >/dev/null 2>&1; then
        printf 'frogix-update: remote "origin" is not configured in %s\n' "$REPO_DIR" >&2
        exit 1
      fi

      hosts_dirty=0
      bad_paths=()

      check_path() {
        local p="$1"
        case "$p" in
          hosts/*|hosts)
            hosts_dirty=1
            ;;
          *)
            bad_paths+=("$p")
            ;;
        esac
      }

      while IFS= read -r -d "" entry; do
        xy="''${entry:0:2}"
        path="''${entry:3}"
        check_path "$path"
        if [[ "$xy" == *R* || "$xy" == *C* ]]; then
          IFS= read -r -d "" orig_path || true
          check_path "$orig_path"
        fi
      done < <(git -C "$REPO_DIR" status --porcelain=v1 -z -uall)

      if [ "''${#bad_paths[@]}" -gt 0 ]; then
        printf 'frogix-update: refusing to update because files outside hosts/ were modified locally:\n' >&2
        for p in "''${bad_paths[@]}"; do
          printf '  - %s\n' "$p" >&2
        done
        printf 'Revert or commit/handle those changes manually before running frogix-update.\n' >&2
        exit 1
      fi

      printf 'Fetching origin/%s...\n' "$BRANCH"
      git -C "$REPO_DIR" fetch origin "$BRANCH"

      local_rev="$(git -C "$REPO_DIR" rev-parse HEAD)"
      remote_rev="$(git -C "$REPO_DIR" rev-parse "origin/$BRANCH")"

      # Also block if unpushed local commits touch anything outside hosts/.
      ahead_count="$(git -C "$REPO_DIR" rev-list --count "origin/$BRANCH..HEAD")"
      if [ "$ahead_count" -gt 0 ]; then
        bad_commits=()
        while IFS= read -r -d "" p; do
          case "$p" in
            hosts/*|hosts) ;;
            *) bad_commits+=("$p") ;;
          esac
        done < <(git -C "$REPO_DIR" diff --name-only -z "origin/$BRANCH...HEAD")

        if [ "''${#bad_commits[@]}" -gt 0 ]; then
          printf 'frogix-update: refusing to update because local commits modify files outside hosts/:\n' >&2
          for p in "''${bad_commits[@]}"; do
            printf '  - %s\n' "$p" >&2
          done
          printf 'Update manually with git instead.\n' >&2
          exit 1
        fi
      fi

      behind_count="$(git -C "$REPO_DIR" rev-list --count "HEAD..origin/$BRANCH")"
      if [ "$behind_count" -eq 0 ]; then
        if [ "$hosts_dirty" -eq 1 ]; then
          git -C "$REPO_DIR" add -A -- hosts
        fi
        printf 'frogix is already up to date (%s).\n' "''${local_rev:0:7}"
        printf "Run 'nixb' to rebuild your system.\n"
        exit 0
      fi

      stashed=0
      restore_stash() {
        if [ "$stashed" -eq 1 ]; then
          printf 'Restoring stashed hosts/ changes...\n'
          if ! git -C "$REPO_DIR" stash pop --index >/dev/null 2>&1; then
            if ! git -C "$REPO_DIR" stash pop; then
              printf 'frogix-update: conflict while restoring hosts/ stash. Your files are still safe in "git stash list".\n' >&2
              return 1
            fi
          fi
          stashed=0
          git -C "$REPO_DIR" add -A -- hosts
        fi
      }

      if [ "$hosts_dirty" -eq 1 ]; then
        printf 'Stashing local hosts/ changes...\n'
        before_stash="$(git -C "$REPO_DIR" rev-parse --verify -q refs/stash || true)"
        git -C "$REPO_DIR" stash push --include-untracked -m "frogix-update: hosts backup" -- hosts
        after_stash="$(git -C "$REPO_DIR" rev-parse --verify -q refs/stash || true)"
        if [ -n "$after_stash" ] && [ "$after_stash" != "$before_stash" ]; then
          stashed=1
        fi
      fi

      update_ok=0
      if [ "$ahead_count" -gt 0 ]; then
        printf 'Rebasing local hosts/ commits onto origin/%s...\n' "$BRANCH"
        if git -C "$REPO_DIR" rebase "origin/$BRANCH"; then
          update_ok=1
        else
          git -C "$REPO_DIR" rebase --abort >/dev/null 2>&1 || true
        fi
      else
        printf 'Updating to origin/%s (%s -> %s)...\n' "$BRANCH" "''${local_rev:0:7}" "''${remote_rev:0:7}"
        if git -C "$REPO_DIR" merge --ff-only "origin/$BRANCH"; then
          update_ok=1
        fi
      fi

      if [ "$update_ok" -ne 1 ]; then
        printf 'frogix-update: update failed; restoring hosts/ changes.\n' >&2
        restore_stash || true
        exit 1
      fi

      restore_stash

      new_rev="$(git -C "$REPO_DIR" rev-parse HEAD)"
      printf '\nfrogix updated (%s -> %s).\n' "''${local_rev:0:7}" "''${new_rev:0:7}"
      printf "Run 'nixb' to rebuild your system.\n"
    '';
  };
in
{
  options.frogix.updateNotifier = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = config.frogix.enable;
      description = ''
        periodically check upstream frogix for new commits and surface unread
        CHANGELOG.md entries after a rebuild (desktop notifications, terminal
        shell hook, and the frogix-update / frogix-update-check /
        frogix-changelog commands)
      '';
    };

    repoUrl = lib.mkOption {
      type = lib.types.str;
      default = "https://github.com/thesmallteaboi/frogix.git";
      description = "git remote URL polled with git ls-remote for upstream updates";
    };

    branch = lib.mkOption {
      type = lib.types.str;
      default = "main";
      description = "branch on repoUrl to watch for new commits";
    };

    interval = lib.mkOption {
      type = lib.types.str;
      default = "daily";
      description = "systemd OnCalendar schedule for checking upstream updates";
    };

    desktopNotifications = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "send a desktop notification via notify-send when a new upstream commit is detected";
    };

    shellHook = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "print pending update and unread changelog reminders when opening a new interactive shell";
    };
  };

  config = lib.mkIf cfg.enable {
    home.packages = [
      frogix-update
      frogix-update-check
      frogix-changelog
    ];

    # seed last-seen-changelog on first activation so a fresh install does not
    # dump historical entries; subsequent rebuilds with new entries will surface.
    home.activation.frogixChangelogSeed = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      run ${lib.getExe frogix-changelog} --seed
    '';

    systemd.user.services.frogix-update-notifier = {
      Unit = {
        Description = "Check upstream frogix for updates";
        After = [ "network-online.target" ];
      };
      Service = {
        Type = "oneshot";
        ExecStart = lib.getExe frogix-update-check;
      };
    };

    systemd.user.timers.frogix-update-notifier = {
      Unit = {
        Description = "Periodically check upstream frogix for updates";
      };
      Timer = {
        OnCalendar = cfg.interval;
        OnStartupSec = "5m";
        RandomizedDelaySec = "30m";
        Persistent = true;
      };
      Install = {
        WantedBy = [ "timers.target" ];
      };
    };

    # interactiveShellInit runs after frogix.shell's mkBefore tmux autostart,
    # so the notice prints once inside tmux (or in non-tmux shells) rather than
    # twice.
    programs.fish.interactiveShellInit = lib.mkIf cfg.shellHook ''
      ${lib.getExe frogix-shell-notice}
    '';

    programs.bash.initExtra = lib.mkIf (cfg.shellHook && config.programs.bash.enable) ''
      ${lib.getExe frogix-shell-notice}
    '';
  };
}
