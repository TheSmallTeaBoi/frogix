{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:
let
  cfg = config.frogix.pi;
  frogixUser = config.frogix.user;

  # pi-bg-handoff reads its config from <agentDir>/pi-bg-handoff.json or the
  # path in PI_BG_HANDOFF_CONFIG (read once per load, never written back), so a
  # read-only store file is enough — no need to plant anything in ~/.pi/agent.
  # windowSeconds is the foreground probe: a bash call still running after this
  # long is handed off to a background task instead of being killed. the other
  # timeout (taskTimeoutSeconds, default 4h) stays untouched. policy=silent
  # suppresses the manager's own completion notifications for handed-off tasks;
  # bg-notify.ts steers notifications into the active run as agent-launched
  # tasks finish and skips any task the agent already read. human /bg tasks
  # still notify without triggering a turn (hardcoded in the manager).
  bgHandoffConfig = pkgs.writeText "pi-bg-handoff.json" (
    builtins.toJSON {
      windowSeconds = 60;
      policy = "silent";
    }
  );

  # anthropics/skills' frontend-design skill — instructions only (one SKILL.md,
  # no scripts or components), so it is passed to pi as a plain --skill path.
  # pinned by rev+hash like the other external sources in this repo; refresh by
  # re-running
  #   nix-prefetch-url --unpack https://github.com/anthropics/skills/archive/<rev>.tar.gz
  # and swapping rev/hash. nothing to remove: it only shapes design choices
  # (palette, type, layout) and needs no upstream patch.
  anthropicSkills = pkgs.fetchFromGitHub {
    owner = "anthropics";
    repo = "skills";
    rev = "e4bb5d960d87126ff3b3a8af1a104b7db67560ba";
    hash = "sha256-Gr9LatjawHHK9uKpoclWoiDHZ0NTpP3/4Pmeatl8p/Q=";
  };
  frontendDesignSkill = "${anthropicSkills}/skills/frontend-design";

  # the wrapper binary pi.nix builds around the raw package (merges settings,
  # sources the sops dotenv, passes rules/skills/extensions). the desktop
  # entry below must launch this one — through piPicker below, not the bare
  # package — or the shared provider setup silently stops applying when pi is
  # started from a launcher.
  piWrapped = config.programs.pi.coding-agent.finalPackage;

  # the directory picker the desktop entry runs before pi: fzf's directory
  # walker over the frogix user's whole home (any directory is fair game, not
  # just git repos), fuzzy-search with a contents preview. a pi session is
  # pinned to the directory it starts in, so the choice has to happen before
  # launch; esc exits without starting pi and kitty then closes the window.
  # walker matches come back home-relative with a trailing slash (verified on
  # fzf 0.75), so a plain relative cd lands in the pick.
  piPicker = pkgs.writeShellApplication {
    name = "pi-picker";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.fzf
      pkgs.git
    ];
    text = ''
      home="${config.users.users.${frogixUser}.home}"
      cd "$home"

      selection=$(
        fzf --walker=dir,follow --height=100% --layout=reverse --border \
            --header='pi · pick a directory (esc cancels)' \
            --preview='git -C {} log --oneline -8 2>/dev/null || ls -A --group-directories-first --color=always {}' \
            --preview-window=right:55%:wrap
      ) || exit 0
      [ -n "$selection" ] || exit 0

      cd -- "$selection"
      exec ${lib.getExe piWrapped}
    '';
  };
in
{
  # pi — earendil-works' terminal coding agent via lukasl-dev/pi.nix (input
  # declared in flake.nix). imported here, not in flake.nix's hostModules,
  # so this file is the one self-contained place that defines pi on every
  # machine: flip its defaults below and the whole suite changes pi at once.
  # a host overrides per-machine values through frogix.pi.*; anything this
  # module has no knob for (jail, mcp, ...) is set as programs.pi.coding-agent.*
  # directly in the host.
  imports = [ inputs.pi.nixosModules.default ];

  options.frogix.pi = {
    # deliberate break from the default-to-frogix.enable contract: pi is not
    # universal infrastructure — it installs an agent wired to a personal
    # provider and a sops-sourced api key that only exists in the shared
    # secrets.yaml. defaulting on would key every fresh host (and the vm
    # template, which cannot decrypt that secret at all) to it. hosts opt IN
    # with frogix.pi.enable = true and get the identical shared setup.
    enable =
      lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "pi coding agent with its shared setup and binary cache";
      }
      // {
        ui = {
          displayName = "Pi";
          summary = "The pi coding agent";
          area = "Pi coding agent";
          category = "AI tools";
        };
      };

    cache = {
      enable =
        lib.mkOption {
          type = lib.types.bool;
          default = true;
          description = ''
            add pi.nix's cachix substituters and signing keys to nix.settings.
            upstream ships them only as flake nixConfig, which nix ignores
            without --accept-flake-config — declared here the agent builds from
            the cache with no flags on any host that imports frogix
          '';
        }
        // {
          ui = {
            displayName = "Pi binary cache";
            summary = "Download builds instead of compiling";
          };
        };
    };

    envFile =
      lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = "hermes_env";
        description = ''
          name of a sops secret holding a KEY=VALUE dotenv that is sourced
          (set -a) into pi's environment on every launch. defaults to
          hermes_env, which carries SURPLUS_API_KEY — the key the surplus
          provider extension interpolates at request time — along with other
          now-retired hermes vars that pi simply ignores. the module declares
          the secret owned by frogix.user so the invoking user can read it;
          exclusive with the secrets knob
        '';
      }
      // {
        ui = {
          displayName = "Secret env file";
          summary = "Name of a sops secret";
        };
      };

    rules =
      lib.mkOption {
        type = lib.types.nullOr (lib.types.either lib.types.lines lib.types.path);
        default = "Verify work before declaring it working or done. Never 'recall', investigate using your tools.";
        description = ''
          shared instructions appended to pi's system prompt on every machine
          (upstream passes them via --append-system-prompt). edit here to
          change pi everywhere; a host may override with its own text or a
          path to a rules file
        '';
      }
      // {
        ui = {
          displayName = "Instructions";
          summary = "Added to the system prompt";
        };
      };

    settings =
      lib.mkOption {
        type = lib.types.attrs;
        default = {
          defaultProvider = "qwen-token-plan";
          defaultModel = "deepseek-v4.1-flash-1214";
          # `system` samples the live terminal palette: kitty's palette itself
          # comes from pywal's colors-kitty.conf template, so the TUI still
          # tracks the wallpaper through the terminal. the dedicated pywal theme
          # file (wal template + ~/.pi/agent/themes symlink) is gone — one color
          # pipeline (kitty's) instead of two that could disagree.
          theme = "system";
          # hide pi's built-in startup splash/header (logo, version, key hints,
          # model scope and loaded-resource listing) completely.
          quietStartup = true;
          # pi packages (extensions/skills/etc as one unit). web search and
          # page fetch are NOT a package here: they come from the ransack MCP
          # server in frogix.pi.mcp, so there is one web toolchain to key and
          # rate-limit instead of an npm extension with its own provider ladder.
          # pi installs npm sources on startup, no store-pinning needed here
          packages = [
            # single-agent delegation + scripted multi-agent workflows
            # (ships its own skills/ and prompts/ alongside the extension)
            "npm:pi-subagents"
            # vision: delegates image analysis only when the active model is
            # text-only; passes images straight through on multimodal models
            "npm:@getpipher/vision"
            # computer-use-linux: native desktop control for the agent —
            # screenshots, AT-SPI accessibility trees, Wayland/X11 input. the
            # package carries its own prebuilt binary (downloaded at pi startup;
            # runs through nix-ld on this system). the AT-SPI bus and bridge env
            # it needs come from frogix."computer-use-linux"
            "npm:@agent-sh/computer-use-linux"
            # bg-handoff: moves long-running bash calls to background tasks, adds
            # host-side wait tools + the background-commands skill. its 60s probe
            # window comes from bgHandoffConfig below (frogix.pi.env)
            "npm:pi-bg-handoff"
            # openui: render_widget draws interactive dashboards, charts, diagrams
            # and maps inline in the TUI via OpenUI Lang — no browser, no network
            "npm:pi-openui"
            # rpiv-ask-user-question: registers the ask_user_question tool, a
            # structured questionnaire (typed options, multi-select, optional
            # external-editor answer) the model can put to the user instead of
            # guessing on underspecified requests
            "npm:@juicesharp/rpiv-ask-user-question"
            # pi-polish: Claude Code-style output — folds runs of tool calls into
            # one summary line, renders edit/write diffs with syntax highlighting,
            # adds turn/status chrome and tidier markdown tables/headings
            "npm:pi-polish"
            # pi-co-authored-by: appends Co-Authored-By / Generated-By trailers
            # to git commits the agent runs, without touching the repo — it
            # intercepts the bash tool call and injects core.hooksPath at the
            # process level, so real hooks still run and manual commits are
            # never touched. chosen over pi-coauthor (which writes a
            # prepare-commit-msg hook into every repo Pi opens) and over
            # pi-must-win (adds Pi branding/promo, not just attribution)
            "npm:@shelken/pi-co-authored-by"
            # pi-goal-x: /goal and /sisyphus — a persisted objective with a task
            # tree, recorded evidence and an independent completion auditor that
            # reviews the work before a goal is archived, so long multi-step
            # work survives a paused session or a closed terminal instead of
            # living only in the transcript. complements pi-subagents (which
            # fans work out but tracks nothing) rather than replacing it. its
            # tools are goal-scoped (create_goal, get_goal, update_goal,
            # set_goal_tasks, update_goal_task, goal_question,
            # goal_questionnaire, propose_goal_draft, submit_goal_oracle_advice)
            # so none of them clash with the tool names above — pi aborts
            # startup on a duplicate tool name, which is why this matters.
            # goal_question/goal_questionnaire are the drafting-conversation
            # tools, not a second copy of ask_user_question. its own settings
            # live in <agentDir>/pi-goal-x-settings.json (project override
            # <cwd>/.pi/pi-goal-x-settings.json), so /goal-settings choices —
            # task tracking, subtask depth, auditor model — persist across
            # launches instead of fighting the merged settings.json
            "npm:pi-goal-x"
          ];

          # pi-subagents knobs, shared by every host. children already default to
          # the parent session's model (pi-subagents resolves it to an explicit
          # provider/id); defaultModel = "inherit" states that instead of leaning
          # on the fallback, so a later global default cannot pin children to a
          # model the parent is not running.
          #
          # the surplus provider and bg-notify reach the parent only as CLI
          # --extension files, and the detached runner behind background/async
          # children starts with --no-extensions, so a child cannot resolve
          # "surplus/<model>" and every async or parallel launch fails before its
          # first turn. bg-notify must also travel with children so silent
          # background-task launches still wake them unless already read; the
          # built-in qwen-token-plan provider is always present in children, so
          # those are the only extensions needed here.
          # defaultSubagentOnlyExtensions adds the extensions to children while
          # leaving ambient extension discovery intact; defaultExtensions would be
          # a plain allowlist for children and silently drop the rest (vision,
          # co-authored-by, automode) from them.
          subagents = {
            defaultModel = "inherit";
            defaultSubagentOnlyExtensions = [
              "${./pi/surplus-provider.ts}"
              "${./pi/bg-notify.ts}"
            ];
          };
        };
        description = ''
          shared contents of pi's settings.json, recursively merged into
          ~/.pi/agent/settings.json on each invocation. defaults to starting
          every machine on pi's built-in qwen-token-plan provider with
          deepseek-v4.1-flash-1214 — the provider ships its own live catalog
          discovery and upstream thinking levels, with its key read from
          frogix.pi.envFile as QWEN_TOKEN_PLAN_TEAM_API_KEY. the surplus
          intelligence provider remains registered and selectable, with live
          catalog discovery and its key also from frogix.pi.envFile

          the subagents.* defaults keep pi-subagents' children on the current
          session's model and attach the surplus provider inside background
          children, which otherwise start without the parent's --extension flags
          and cannot resolve a surplus model at all

          the merge is deep but the store side wins, so any key listed here is
          the value every launch gets, whatever a package or /setting wrote
          into ~/.pi/agent/settings.json is undone on the next start — edit it here
          instead. keys this set leaves alone are user-owned and do persist.
          the bundled default-model extension keeps a chosen default model in
          ~/.pi/agent/default-model.json and applies it on fresh sessions, so
          /default-model (or saving a selection in /model with Ctrl+S) survives
          the store merge without a rebuild. autocompact.ts likewise stores the
          auto-compaction threshold in ~/.pi/agent/autocompact.json and maps it
          to the active model's context window, and bg-notify.ts steers completed
          background-task notifications into the active run as they finish while
          skipping tasks the agent already read
        '';
      }
      // {
        ui = {
          displayName = "Settings";
          summary = "Contents of settings.json";
        };
      };

    skills =
      lib.mkOption {
        type = lib.types.listOf lib.types.path;
        default = [ frontendDesignSkill ];
        defaultText = lib.literalExpression "[ frontendDesignSkill ]";
        description = ''
          shared skill directories passed to pi via --skill on every
          invocation (paths into this repo, e.g. ./skills/nixpkgs). defaults to
          anthropics/skills' frontend-design skill, which pushes pi toward
          deliberate, non-templated visual design when building web UI
        '';
      }
      // {
        ui = {
          displayName = "Skill folders";
          summary = "Shared by every machine";
          input = "dir";
        };
      };

    mcp =
      lib.mkOption {
        type = lib.types.attrs;
        default = {
          # ransack.tools — metasearch fanout (serper/brave/ddg plus reference,
          # academic and news engines) and a fetch ladder (plain HTTP, TLS
          # impersonation, headless render, archive/cache fallbacks) behind one
          # flat-rate key. key arrives as RANSACK_API_KEY from frogix.pi.envFile; pi
          # interpolates ${...} in headers itself, so only the reference — never
          # the secret — reaches the world-readable store copy of mcp.json.
          mcpServers.ransack = {
            url = "https://ransack.tools/mcp";
            headers.Authorization = "Bearer \${RANSACK_API_KEY}";
            description = "Search, fetch and read the live web (metasearch fanout + page extraction ladder)";
            # declared to the model directly, like the built-in tools the old
            # web-search package registered; every mode lives behind the one
            # `ransack` tool, so only it and the transcript reader are needed.
            exposure = "direct";
            # hidden, not deferred/codemode: these are redundant with `ransack`
            # (search/fetch are literal-name aliases for its modes) or niche
            # (legacy research reports, the US permit index, a low-confidence
            # document index) and each one declared costs context on every call.
            # `ransack` mode=help documents all of them if one is ever wanted.
            toolExposure = {
              search = "hidden";
              fetch = "hidden";
              get_report = "hidden";
              ransack_permit_search = "hidden";
              search_memory = "hidden";
            };
          };
        };
        description = ''
          contents of pi's mcp.json — remote MCP servers and their exposure,
          recursively merged into ~/.pi/agent/mcp.json on each invocation (the
          wrapper merges declarative entries over the file; unmanaged entries
          are kept). defaults to the ransack.tools server, which gives pi its
          web search and page-fetch tools; its bearer key is read from the
          RANSACK_API_KEY environment variable, so put the key in
          frogix.pi.envFile or frogix.pi.secrets, never inline here
        '';
      }
      // {
        ui = {
          displayName = "MCP servers";
          summary = "Contents of mcp.json";
        };
      };

    extensions =
      lib.mkOption {
        type = lib.types.listOf (lib.types.either lib.types.path lib.types.str);
        default = [
          ./pi/surplus-provider.ts
          # default-model: /default-model picker + startup application of the
          # user's chosen default model. keeps the choice in
          # ~/.pi/agent/default-model.json because the wrapper's store-merged
          # settings.json wins over defaultProvider/defaultModel every launch
          ./pi/default-model.ts
          # autocompact: /autocompact chooses the auto-compaction threshold as a
          # percentage of the active model's context window or an absolute token
          # count; persisted in ~/.pi/agent/autocompact.json and applied by
          # wrapping the compaction settings lookup so it survives the store merge
          ./pi/autocompact.ts
          # bg-notify: takes over pi-background-tasks notifications for
          # agent-launched tasks, steering each completion into the active run as
          # it finishes (or starting a turn when idle), and drops tasks already
          # read via bg_logs/bg_status/bg_kill before delivery
          ./pi/bg-notify.ts
          # ui: replaces pi's stock footer with the compact frogix footer — no
          # cwd, branch/session line, colored BG count beside token stats, automode
          # folded into a colored `auto` prefix on the model name — keeps the full
          # chat transcript visible across compaction, and styles background
          # wake/completion messages and bg_logs like pi-polish
          ./pi/ui.ts
          # herdr-ask-user-blocked: bridge pi's program status into Herdr.
          # rpiv-ask-user-question mounts its dialog via ctx.ui.custom() without
          # pi's `blocked` option, so this re-asserts the blocked OSC 7501 status
          # (Herdr's "needs attention") while a question waits. it also keeps
          # reporting `working` while a pi-bg-handoff host-side wait is armed:
          # yielding inference settles the turn, and pi would otherwise report
          # `done`/`idle` to Herdr while a timer or background task is still
          # being watched. lives here, outside the npm package, so plugin updates
          # and rebuilds keep it. redundant (and harmless) if the plugin adds
          # native `blocked` support upstream
          ./pi/herdr-ask-user-blocked.ts
          # automode: local replacement for npm pi-automode. one System One
          # decision-model call per tool call with the policy system prompt, last
          # user prompt, bounded recent conversation, capped AGENTS.md, working
          # directory and tool call JSON; keeps the
          # deterministic allow/deny tiers and /automode command. config stays
          # user-owned at ~/.pi/agent/extensions/pi-automode/config.json
          ./pi/automode.ts
        ];
        defaultText = lib.literalExpression ''
          [
                  ./pi/surplus-provider.ts
                  ./pi/default-model.ts
                  ./pi/autocompact.ts
                  ./pi/bg-notify.ts
                  ./pi/ui.ts
                  ./pi/herdr-ask-user-blocked.ts
                  ./pi/automode.ts
                ]'';
        description = ''
          shared extensions passed to pi via --extension on every invocation.
          the bundled defaults register the surplus intelligence provider with
          live catalog discovery — refreshModels pulls /models so new marketplace
          models or price changes need no repo edits; the fallback inside covers
          offline starts for glm-5.3-flash — wire the default-model picker,
          whose /default-model command saves the startup model in
          ~/.pi/agent/default-model.json so it is not overwritten by the
          Nix-managed settings.json on the next launch, add /autocompact for a
          percentage or token-count auto-compaction threshold, carry bg-notify
          so completed background tasks are injected mid-run as they finish
          without notifying for tasks the agent already read, replace the
          footer with the compact branch/BG/auto layout, keep the full chat
          transcript visible across compaction, render background
          task wakes/notifications in the pi-polish row style, keep Herdr's
          OSC 7501 status at `working` during host-side waits instead of letting
          a yielding turn settle as done/idle, and run the lean local automode
          guardrail whose single System One decision-model call sees the policy
          prompt, last user prompt, bounded recent conversation, capped
          AGENTS.md, working directory and tool call. the Token
          Plan provider itself is pi's
          built-in qwen-token-plan. pricing is key-scoped: the
          calling key's provider allow/deny list and trust preference (read via
          /v1/keys by secret prefix) filter the live /api/markets order book, so
          /model shows what this key can actually pay, and /models-by-price ranks
          models by blended 9:1 in:out $/1M
        '';
      }
      // {
        ui = {
          displayName = "Extensions";
          summary = "Loaded every time pi starts";
        };
      };

    themes =
      lib.mkOption {
        type = lib.types.listOf lib.types.path;
        default = [ ];
        description = "shared themes passed to pi via --theme on every invocation";
      }
      // {
        ui = {
          displayName = "Themes";
          summary = "Shared by every machine";
        };
      };

    promptTemplates =
      lib.mkOption {
        type = lib.types.listOf lib.types.path;
        default = [ ];
        description = "shared prompt templates passed to pi via --prompt-template on every invocation";
      }
      // {
        ui = {
          displayName = "Prompt templates";
          summary = "Shared by every machine";
        };
      };

    models =
      lib.mkOption {
        type = lib.types.nullOr lib.types.path;
        default = null;
        description = ''
          optional extra models.json installed into ~/.pi/agent/models.json
          (contents 0600; user-owned state wins once written — delete the file
          to re-seed). not needed for surplus: that provider and its live
          model/pricing discovery come from the bundled extension
          (frogix.pi.extensions), so catalogue entries never go stale here
        '';
      }
      // {
        ui = {
          displayName = "Extra models file";
          summary = "A models.json to install";
        };
      };

    secrets =
      lib.mkOption {
        type = lib.types.attrsOf lib.types.str;
        default = { };
        description = ''
          environment variable -> sops secret name. the module declares each
          secret (owned by frogix.user: the pi wrapper runs as the invoking
          user, root-owned 0400 secrets would be unreadable) and exports it
          into pi's environment at launch — pi.nix cats the file at runtime,
          so nothing secret-shaped lands in the store. the keys must exist in
          the shared secrets.yaml; requires frogix.sops
        '';
        example = lib.literalExpression "{ OPENAI_API_KEY = \"openai_api_key\"; }";
      }
      // {
        ui = {
          displayName = "Secret variables";
          summary = "variable = sops secret name";
        };
      };

    env =
      lib.mkOption {
        type = lib.types.attrsOf lib.types.str;
        default = {
          # 60s foreground probe for pi-bg-handoff (see bgHandoffConfig). set to
          # {} to fall back to the package's own 120s default.
          PI_BG_HANDOFF_CONFIG = "${bgHandoffConfig}";
          # skip pi.dev's startup latest-version check so pi doesn't announce an
          # "Update Available" block in the transcript. model catalog refreshes
          # still run (PI_OFFLINE would disable those too).
          PI_SKIP_VERSION_CHECK = "1";
        };
        description = ''
          extra literal environment variables exported before pi launches
          (merged with envFile/secrets). values land in the nix store, so only
          put non-secret settings here — secrets belong in the secrets knob or
          the envFile dotenv
        '';
      }
      // {
        ui = {
          displayName = "Environment variables";
          summary = "name = value; not for secrets";
        };
      };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.envFile == null || cfg.secrets == { };
        message = "frogix.pi: envFile and secrets are exclusive — environment is either one sourced dotenv or an attrset of single variables";
      }
      {
        assertion = (cfg.envFile == null && cfg.secrets == { }) || config.frogix.sops.enable;
        message = "frogix.pi: envFile/secrets read from sops-nix, so frogix.sops has to be on (or set frogix.pi.envFile = null).";
      }
    ];

    programs.pi.coding-agent = {
      enable = true;
      rules = lib.mkDefault cfg.rules;
      settings = lib.mkDefault cfg.settings;
      skills = lib.mkDefault cfg.skills;
      extensions = lib.mkDefault cfg.extensions;
      themes = lib.mkDefault cfg.themes;
      promptTemplates = lib.mkDefault cfg.promptTemplates;
      models = lib.mkDefault cfg.models;
      mcp = lib.mkDefault cfg.mcp;
    };

    # both pi-bg-handoff and pi-subagents register a tool named bg_wait, and pi
    # refuses to load two extensions with the same tool name (fatal at startup).
    # pi-subagents documents renaming its wait tool for exactly this case; doing
    # that keeps every tool from both: bg_wait/bg_wait_for_task stay the
    # handoff ones (which the background-commands skill names), and subagents'
    # becomes subagent_wait — its prompts, status output and children follow
    # the configured name. the config lives in the agent dir, which the pi
    # wrapper only merges settings.json/mcp.json into, so it is contributed to
    # home-manager instead of written from system activation. sharedModules
    # scope it to the frogix user's home; without home-manager the file has to
    # be created by hand.
    home-manager.sharedModules = [
      (
        { config, lib, ... }:
        lib.mkIf (config.home.username == frogixUser) {
          home.file.".pi/agent/extensions/subagent/config.json".text = builtins.toJSON {
            waitTool.name = "subagent_wait";
          };

          # desktop entry: piPicker asks for the project directory first (a pi
          # session is pinned to the directory it starts in — see piPicker
          # above), then pi runs in a kitty of its own, with tmux's environment
          # stripped. pi's terminal-image detection short-circuits on TMUX*/
          # TERM_PROGRAM=tmux, and those variables leak into any process
          # launched from a tmux pane — including a `kitty -e pi` whose kitty
          # window actually talks to the compositor directly, no tmux in the
          # render path. launching through this entry keeps detection honest:
          # unset vars mean pi auto-detects kitty graphics when it owns the
          # terminal, and still falls back to text in a real tmux pane. needs
          # frogix.kitty: the entry exists for graphics, and it reuses the
          # module's kitty package rather than a bare `kitty` from PATH.
          xdg.desktopEntries = lib.mkIf config.frogix.kitty.enable {
            pi = {
              name = "pi";
              genericName = "Terminal Coding Agent";
              icon = "utilities-terminal";
              exec = lib.concatStringsSep " " [
                (lib.getExe config.programs.kitty.package)
                "--class pi"
                "-e"
                "env"
                "-u TMUX"
                "-u TMUX_PANE"
                "-u TERM_PROGRAM"
                "-u TERM_PROGRAM_VERSION"
                (lib.getExe piPicker)
              ];
              categories = [
                "Development"
                "TerminalEmulator"
              ];
              # hm's desktopEntries has no startupWMClass attr; the key goes
              # through the freeform settings set instead
              settings."StartupWMClass" = "pi";
            };
          };
        }
      )
    ];

    # key material never enters the store: a dotenv secret (envFile) is
    # sourced wholesale, single-variable secrets are exported one by one, and
    # cfg.env adds plain values on top.
    programs.pi.coding-agent.environment =
      lib.mkIf (cfg.envFile != null || cfg.secrets != { } || cfg.env != { })
        (
          if cfg.envFile != null && cfg.env == { } then
            # unchanged fast path: hand pi.nix the dotenv itself
            config.sops.secrets.${cfg.envFile}.path
          else if cfg.envFile != null then
            # a dotenv AND extra values: pi.nix takes one file, not both, so source
            # the dotenv through a generated shim (pi.nix already wraps it in set -a)
            pkgs.writeText "pi-env.sh" ''
              . ${lib.escapeShellArg config.sops.secrets.${cfg.envFile}.path}
              ${lib.concatStringsSep "\n" (
                lib.mapAttrsToList (name: value: "export ${name}=${lib.escapeShellArg value}") cfg.env
              )}
            ''
          else
            (lib.mapAttrs (_envVar: secretName: {
              file = config.sops.secrets.${secretName}.path;
            }) cfg.secrets)
            // (lib.mapAttrs (_name: value: { inherit value; }) cfg.env)
        );

    # declare the mapped secrets so hosts only keep the plaintext in
    # secrets.yaml; mkDefault owner so an explicit host owner still wins
    # (pi's wrapper runs as the invoking user — root-owned 0400 secrets
    # would be unreadable)
    sops.secrets = lib.mkIf (config.frogix.sops.enable && (cfg.envFile != null || cfg.secrets != { })) (
      lib.genAttrs (lib.attrValues cfg.secrets ++ lib.optional (cfg.envFile != null) cfg.envFile)
        (_secretName: {
          owner = lib.mkDefault config.frogix.user;
        })
    );

    # both substituters from pi.nix's nixConfig: its own build results live on
    # pi.cachix.org, and the bun toolchain behind the -bun variant comes
    # through nix-community (bun2nix). extra-* on purpose: frogix.nix's
    # caches knob assigns substituters/trusted-public-keys outright, and the
    # extra variants append instead of clashing with it.
    nix.settings = lib.mkIf cfg.cache.enable {
      extra-substituters = [
        "https://pi.cachix.org"
        "https://nix-community.cachix.org"
      ];
      extra-trusted-public-keys = [
        "pi.cachix.org-1:lGeoGJaZ5ZDabuRzkcD5EBTNnDM4HJ1vqeOxlWk1Flk="
        "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
      ];
    };
  };
}
