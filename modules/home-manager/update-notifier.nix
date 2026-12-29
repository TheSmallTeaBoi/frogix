{
  config,
  lib,
  pkgs,
  inputs,
  nixosConfig ? null,
  ...
}:
let
  cfg = config.frogix.updateNotifier;
  # clean flake builds expose the git commit in inputs.self.rev; dirty trees
  # omit it, so fall back to empty string and rely on last-seen-upstream-rev.
  builtRev = inputs.self.rev or "";
  localChangelog = ../../CHANGELOG.md;
  # Raw file URL for https repos; ssh/other URLs fetch via git instead.
  upstreamRaw =
    let
      url = lib.removeSuffix ".git" cfg.repoUrl;
    in
    lib.optionalString (lib.hasPrefix "https://" url) "${url}/raw/${cfg.branch}/CHANGELOG.md";

  frogix-changelog = pkgs.writeShellApplication {
    name = "frogix-changelog";
    runtimeInputs = with pkgs; [
      coreutils
      curl
      gawk
      git
    ];
    text = ''
      REPO_URL=${lib.escapeShellArg cfg.repoUrl}
      BRANCH=${lib.escapeShellArg cfg.branch}
      RAW_URL=${lib.escapeShellArg upstreamRaw}
      LOCAL_CHANGELOG="${localChangelog}"
      STATE_DIR="''${XDG_STATE_HOME:-$HOME/.local/state}/frogix"
      STATE_FILE="$STATE_DIR/last-seen-changelog"
      CACHE_FILE="$STATE_DIR/upstream-changelog.md"
      CACHE_TIME="$STATE_DIR/upstream-changelog.fetched"
      CHANGELOG_FILE="$LOCAL_CHANGELOG"

      # Fetch the changelog from upstream, not the copy baked into this build:
      # entries should show up after the daily check, not after a rebuild.
      # The shell hook reads the cache only, so opening a shell stays offline.
      refresh_changelog() {
        if [ -n "$RAW_URL" ]; then
          tmp="$(mktemp)" || return 1
          if timeout 15 curl -fsSL --max-time 15 "$RAW_URL" -o "$tmp" 2>/dev/null && grep -q '^## ' "$tmp"; then
            mkdir -p "$STATE_DIR"
            mv "$tmp" "$CACHE_FILE"
            date +%s > "$CACHE_TIME"
            return 0
          fi
          rm -f "$tmp"
        fi
        # git fallback for ssh (or otherwise non-https) repo URLs
        tmpdir="$(mktemp -d)" || return 1
        if GIT_TERMINAL_PROMPT=0 timeout 30 git init -q --bare "$tmpdir/repo" 2>/dev/null \
           && GIT_TERMINAL_PROMPT=0 timeout 30 git -C "$tmpdir/repo" fetch --quiet --depth 1 --no-tags "$REPO_URL" "$BRANCH" 2>/dev/null \
           && git -C "$tmpdir/repo" show "FETCH_HEAD:CHANGELOG.md" > "$tmpdir/changelog.md" 2>/dev/null \
           && grep -q '^## ' "$tmpdir/changelog.md"; then
          mkdir -p "$STATE_DIR"
          mv "$tmpdir/changelog.md" "$CACHE_FILE"
          date +%s > "$CACHE_TIME"
          rm -rf "$tmpdir"
          return 0
        fi
        rm -rf "$tmpdir"
        return 1
      }

      resolve_changelog() {
        if [ -f "$CACHE_FILE" ]; then
          CHANGELOG_FILE="$CACHE_FILE"
        else
          CHANGELOG_FILE="$LOCAL_CHANGELOG"
        fi
      }

      refresh_if_stale() {
        fetched=0
        [ -f "$CACHE_TIME" ] && fetched="$(cat "$CACHE_TIME" 2>/dev/null || echo 0)"
        [ -z "$fetched" ] && fetched=0
        case "$fetched" in *[!0-9]*) fetched=0 ;; esac
        if [ ! -f "$CACHE_FILE" ] || [ $(( $(date +%s) - fetched )) -ge 3600 ]; then
          refresh_changelog || true
        fi
        resolve_changelog
      }

      cmd="''${1:-unread}"
      if [ "$cmd" = "--refresh" ]; then
        refresh_changelog || true
        exit 0
      fi
      case "$cmd" in
        --all|all|unread|--unread)
          refresh_if_stale
          ;;
        *)
          resolve_changelog
          ;;
      esac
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
      Usage: frogix-changelog [unread | --all | --ack | --summary | --refresh]

        unread      Show changelog entries added since you last read them and mark as read (default)
                    (fetches from upstream first if the cache is stale)
        --all       Show the full frogix changelog
        --ack       Mark the current changelog as read without printing
        --summary   Print a compact one-line-per-entry reminder if anything is unread
        --refresh   Fetch the changelog from upstream now; used by the update timer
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
            "frogix update available ($short_rev)" \
            "${
              if hasUpdater then
                "Open Settings, then Updates, to install it."
              else
                "New commits on $BRANCH. Run 'frogix-update' then 'nixb'."
            }" \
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

  # Pulls from cfg.repoUrl, the repository the notifier watches, and not from
  # origin: on a fork, origin is the fork itself and never has anything new.
  frogix-update = pkgs.writeShellApplication {
    name = "frogix-update";
    runtimeInputs = with pkgs; [
      coreutils
      git
      gnugrep
      gnused
      nix
    ];
    text = ''
      REPO_URL=${lib.escapeShellArg cfg.repoUrl}
      BRANCH=${lib.escapeShellArg cfg.branch}
      DEFAULT_REPO_DIR=${lib.escapeShellArg "${config.home.homeDirectory}/frogix"}
      # whoever maintains flake.lock must not have it replaced by upstream's
      OWNS_LOCK=${if cfg.updatePackages then "1" else "0"}
      # a private ref, so the user's own remotes and branches stay untouched
      UPSTREAM=refs/frogix/upstream

      case "''${1:-}" in
        -h|--help|help)
          cat <<EOF
      Usage: frogix-update [repo-dir]

      Safely update a frogix fork or clone (default: $DEFAULT_REPO_DIR) from
      $REPO_URL ($BRANCH):
        1. Fails if any file outside hosts/ was changed, committed or not. Your
           own flake inputs are fine once flake.nix and flake.lock are committed.
        2. Stashes uncommitted hosts/ changes (including untracked/staged files).
        3. Merges upstream. Under hosts/, your version wins any conflict.
        4. If you have your own flake inputs, takes upstream's flake.lock and
           adds them to it at their latest version.
        5. Re-applies the stashed hosts/ changes and stages hosts/ for flakes.
      EOF
          exit 0
          ;;
      esac

      REPO_DIR="''${1:-$DEFAULT_REPO_DIR}"
      if [ ! -d "$REPO_DIR" ] || ! git -C "$REPO_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
        printf 'frogix-update: not a git repository: %s\n' "$REPO_DIR" >&2
        exit 1
      fi
      # git status and ls-files print paths relative to the top level
      REPO_DIR="$(git -C "$REPO_DIR" rev-parse --show-toplevel)"

      repo() {
        git --literal-pathspecs -C "$REPO_DIR" "$@"
      }

      git_dir="$(repo rev-parse --absolute-git-dir)"
      if [ -f "$git_dir/MERGE_HEAD" ] || [ -d "$git_dir/rebase-merge" ] || [ -d "$git_dir/rebase-apply" ] || [ -f "$git_dir/CHERRY_PICK_HEAD" ] || [ -f "$git_dir/BISECT_LOG" ]; then
        printf 'frogix-update: repository has an in-progress git operation (merge/rebase/cherry-pick/bisect). Resolve it first.\n' >&2
        exit 1
      fi

      if ! repo symbolic-ref -q HEAD >/dev/null 2>&1; then
        printf 'frogix-update: HEAD is detached. Check out a branch first.\n' >&2
        exit 1
      fi

      # host/owner/repo, so https and ssh URLs of one repository compare equal
      repo_id() {
        printf '%s\n' "''${1,,}" | sed -E 's#^[a-z+]+://##; s#^[^@/]*@##; s#:#/#; s#/+$##; s#\.git$##'
      }
      is_fork=0
      if origin_url="$(repo remote get-url origin 2>/dev/null)" && [ "$(repo_id "$origin_url")" != "$(repo_id "$REPO_URL")" ]; then
        is_fork=1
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
      done < <(repo status --porcelain=v1 -z -uall)

      if [ "''${#bad_paths[@]}" -gt 0 ]; then
        printf 'frogix-update: refusing to update because files outside hosts/ were modified locally:\n' >&2
        for p in "''${bad_paths[@]}"; do
          printf '  - %s\n' "$p" >&2
        done
        printf 'Commit them if they are your own inputs in flake.nix and flake.lock; revert anything else.\n' >&2
        exit 1
      fi

      printf 'Fetching %s (%s)...\n' "$REPO_URL" "$BRANCH"
      GIT_TERMINAL_PROMPT=0 git -C "$REPO_DIR" fetch --no-tags "$REPO_URL" "+refs/heads/$BRANCH:$UPSTREAM"

      local_rev="$(repo rev-parse HEAD)"
      remote_rev="$(repo rev-parse "$UPSTREAM")"

      # The notifier compares revisions, and a fork's never equals upstream's.
      # Record what was merged, or its reminder would outlive the update.
      mark_seen() {
        local state_dir="''${XDG_STATE_HOME:-$HOME/.local/state}/frogix"
        mkdir -p "$state_dir"
        printf '%s\n' "$remote_rev" > "$state_dir/last-seen-upstream-rev"
        rm -f "$state_dir/update-available"
      }

      behind_count="$(repo rev-list --count "HEAD..$UPSTREAM")"
      if [ "$behind_count" -eq 0 ]; then
        if [ "$hosts_dirty" -eq 1 ]; then
          repo add -A -- hosts
        fi
        mark_seen
        printf 'frogix is already up to date (%s).\n' "''${local_rev:0:7}"
        printf "Run 'nixb' to rebuild your system.\n"
        exit 0
      fi

      if ! base="$(repo merge-base HEAD "$UPSTREAM")"; then
        printf 'frogix-update: this repository shares no history with %s.\n' "$REPO_URL" >&2
        exit 1
      fi

      merge_by_hand() {
        printf 'Merge by hand instead, resolving any conflicts:\n' >&2
        printf '  git -C %q fetch %q %q\n' "$REPO_DIR" "$REPO_URL" "$BRANCH" >&2
        printf '  git -C %q merge -X no-renames FETCH_HEAD\n' "$REPO_DIR" >&2
      }

      # Changes the user committed outside hosts/ can conflict with upstream in
      # ways only they can judge. Their own flake inputs are the exception:
      # flake.nix merges as text and flake.lock is made again from upstream's.
      bad_commits=()
      own_inputs=0
      while IFS= read -r -d "" p; do
        case "$p" in
          hosts/*|hosts) ;;
          flake.nix|flake.lock)
            if [ "$OWNS_LOCK" -eq 1 ]; then
              bad_commits+=("$p")
            else
              own_inputs=1
            fi
            ;;
          *) bad_commits+=("$p") ;;
        esac
      done < <(repo diff --no-renames --name-only -z "$base" HEAD)

      if [ "''${#bad_commits[@]}" -gt 0 ]; then
        printf 'frogix-update: refusing to update because your commits modify files outside hosts/:\n' >&2
        for p in "''${bad_commits[@]}"; do
          printf '  - %s\n' "$p" >&2
        done
        merge_by_hand
        exit 1
      fi

      has_conflicts() {
        [ -n "$(repo ls-files --unmerged)" ]
      }

      # Settle every conflict under hosts/ with the user's version, including
      # "I deleted this host". $1 is the side holding it: ours or theirs.
      keep_mine() {
        local side="$1" stage=2 p
        local paths=()
        [ "$side" = ours ] || stage=3
        while IFS= read -r -d "" p; do
          case "$p" in
            hosts/*) paths+=("$p") ;;
            *) return 1 ;;
          esac
        done < <(repo diff --name-only --diff-filter=U -z)

        for p in "''${paths[@]}"; do
          if repo ls-files --unmerged -- "$p" | cut -f1 | grep -q " $stage\$"; then
            repo checkout -q "--$side" -- "$p" || return 1
            repo add -- "$p" || return 1
          else
            repo rm -q -f -- "$p" >/dev/null || return 1
          fi
          printf '  kept your version of %s\n' "$p"
        done
      }

      stash_rev=""
      restore_stash() {
        [ -n "$stash_rev" ] || return 0
        printf 'Restoring stashed hosts/ changes...\n'
        if ! repo stash pop -q --index >/dev/null 2>&1; then
          # --index fails up front, changing nothing, if only the index clashes
          if ! has_conflicts; then
            repo stash pop -q >/dev/null 2>&1 || true
          fi
          if has_conflicts && keep_mine theirs; then
            repo stash drop -q
          fi
        fi
        if has_conflicts || [ "$(repo rev-parse --verify -q refs/stash || true)" = "$stash_rev" ]; then
          printf 'frogix-update: could not restore your hosts/ changes. They are still safe in "git stash list".\n' >&2
          return 1
        fi
        stash_rev=""
        repo add -A -- hosts
      }

      if [ "$hosts_dirty" -eq 1 ]; then
        printf 'Stashing local hosts/ changes...\n'
        before_stash="$(repo rev-parse --verify -q refs/stash || true)"
        repo stash push -q --include-untracked -m "frogix-update: hosts backup" -- hosts
        after_stash="$(repo rev-parse --verify -q refs/stash || true)"
        if [ "$after_stash" != "$before_stash" ]; then
          stash_rev="$after_stash"
        fi
      fi

      # Merge, never rebase: a fork's commits are usually pushed already, and
      # rewriting them would need a force-push. Rename detection is
      # off because git would apply upstream template changes to a host that was
      # renamed from the template.
      merge_message="Merge upstream frogix (''${remote_rev:0:7})"
      flake_conflict=0

      # Upstream's lock keeps every shared package at the version frogix was
      # tested with; `nix flake lock` only adds the inputs missing from it.
      merge_own_inputs() {
        repo merge -q --no-commit --no-ff -X no-renames -m "$merge_message" "$UPSTREAM" >/dev/null || true
        [ -f "$git_dir/MERGE_HEAD" ] || return 1
        repo checkout -q "$UPSTREAM" -- flake.lock || return 1
        if [ -n "$(repo ls-files --unmerged -- flake.nix)" ]; then
          flake_conflict=1
          return 1
        fi
        if has_conflicts; then
          keep_mine ours || return 1
        fi
        printf 'Adding your own inputs to flake.lock...\n'
        nix --extra-experimental-features 'nix-command flakes' flake lock "$REPO_DIR" || return 1
        repo add -- flake.lock || return 1
        # like a plain `git merge`, which does not run the pre-commit hook
        repo commit -q --no-verify --no-edit || return 1
        printf '  shared packages are at the versions frogix uses, your own inputs at their latest\n'
      }

      update_upstream() {
        if [ "$own_inputs" -eq 1 ]; then
          merge_own_inputs && return 0
          repo merge --abort >/dev/null 2>&1 || true
          return 1
        fi
        repo merge -q --no-edit -X no-renames -m "$merge_message" "$UPSTREAM" >/dev/null && return 0
        if has_conflicts && keep_mine ours && repo commit -q --no-edit; then
          return 0
        fi
        repo merge --abort >/dev/null 2>&1 || true
        return 1
      }

      printf 'Merging upstream %s (%s new commits)...\n' "''${remote_rev:0:7}" "$behind_count"
      if ! update_upstream; then
        printf 'frogix-update: update failed; restoring hosts/ changes.\n' >&2
        restore_stash || true
        if [ "$flake_conflict" -eq 1 ]; then
          printf 'frogix-update: you and upstream changed the same lines of flake.nix.\n' >&2
          merge_by_hand
        fi
        exit 1
      fi

      mark_seen
      restore_stash

      new_rev="$(repo rev-parse HEAD)"
      printf '\nfrogix updated (%s -> %s).\n' "''${local_rev:0:7}" "''${new_rev:0:7}"
      printf "Run 'nixb' to rebuild your system.\n"
      if [ "$is_fork" -eq 1 ]; then
        printf "Then 'git push' to update your fork.\n"
      fi
    '';
  };
  # behind the Updates page of the Settings app
  frogix-upgrade = pkgs.writeShellApplication {
    name = "frogix-upgrade";
    runtimeInputs = [
      frogix-update
      pkgs.libnotify
      pkgs.git
      pkgs.nix
      pkgs.systemd
    ];
    text = ''
      export FROGIX_REPO=${lib.escapeShellArg "${config.home.homeDirectory}/frogix"}
      export FROGIX_URL=${lib.escapeShellArg cfg.repoUrl}
      export FROGIX_BRANCH=${lib.escapeShellArg cfg.branch}
      export FROGIX_PACKAGES=${if cfg.updatePackages then "1" else "0"}
      export FROGIX_HOST=${lib.escapeShellArg nixosConfig.frogix.updater.host}
      export FROGIX_ACTIVATE=${lib.getExe nixosConfig.frogix.updater.package}
      exec ${lib.getExe pkgs.python3} ${./settings/upgrade.py} "$@"
    '';
  };
  hasUpdater = nixosConfig != null && nixosConfig.frogix.updater.enable;
in
{
  options.frogix.updateNotifier = {
    enable =
      lib.mkOption {
        type = lib.types.bool;
        default = config.frogix.enable;
        description = ''
          periodically check upstream frogix for new commits and surface unread
          CHANGELOG.md entries fetched from upstream (desktop notifications,
          terminal shell hook, and the frogix-update / frogix-update-check /
          frogix-changelog commands)
        '';
      }
      // {
        ui = {
          displayName = "Check for updates";
          summary = "Look for new frogix versions";
          area = "Updates";
          category = "System";
        };
      };

    repoUrl =
      lib.mkOption {
        type = lib.types.str;
        default = "https://github.com/thesmallteaboi/frogix.git";
        description = "git URL of upstream frogix: polled for new commits, merged by frogix-update, and the changelog is fetched from it. Leave it alone on a fork; it is not the address of your own repository";
      }
      // {
        ui = {
          displayName = "Update source";
          summary = "Upstream git address";
        };
      };

    branch =
      lib.mkOption {
        type = lib.types.str;
        default = "main";
        description = "branch on repoUrl to watch and merge";
      }
      // {
        ui = {
          displayName = "Branch";
          summary = "Branch to follow";
        };
      };

    updatePackages =
      lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = ''
          offer to update flake.lock, and with it every package, in the Settings
          app. Only for whoever maintains the repository: packages normally arrive
          with frogix updates, and frogix-update puts the shared ones back to
          upstream's versions. With this on it refuses to merge over your
          flake.nix and flake.lock commits instead
        '';
      }
      // {
        ui = {
          displayName = "Offer package updates";
          summary = "For the repository maintainer";
        };
      };
    interval =
      lib.mkOption {
        type = lib.types.str;
        default = "daily";
        description = "systemd OnCalendar schedule for checking upstream updates";
      }
      // {
        ui = {
          displayName = "How often";
          summary = "A systemd calendar time";
        };
      };

    desktopNotifications =
      lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "send a desktop notification via notify-send when a new upstream commit is detected";
      }
      // {
        ui = {
          displayName = "Desktop notifications";
          summary = "Tell me about updates";
        };
      };

    shellHook =
      lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "print pending update and unread changelog reminders when opening a new interactive shell";
      }
      // {
        ui = {
          displayName = "Terminal reminders";
          summary = "Show news in new shells";
        };
      };
  };

  config = lib.mkIf cfg.enable {
    home.packages = [
      frogix-update
      frogix-update-check
      frogix-changelog
    ]
    ++ lib.optional hasUpdater frogix-upgrade;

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
        ExecStart = [
          (lib.getExe frogix-update-check)
          "${lib.getExe frogix-changelog} --refresh"
        ]
        ++ lib.optional hasUpdater "${lib.getExe frogix-upgrade} check";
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
