{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.frogix.vesktop;
  look = config.frogix.look;
  px = toString;

  # Vencord has no runtime loading of third-party plugins: they have to be in
  # src/userplugins when it is built. Consequence: Vencord then comes from
  # nixpkgs and updates with the flake, not by itself.
  vencord = pkgs.vencord.overrideAttrs (old: {
    postPatch = (old.postPatch or "") + ''
      mkdir -p src/userplugins
      cp -r ${./vesktop-switcher} src/userplugins/frogixSwitcher
      chmod -R u+w src/userplugins

      # Avoid unloading and re-fetching local enabledThemes (custom.css) via a
      # cache-busted @import whenever Discord's ThemeStore flips light <-> dark
      # (triggered by dconf color-scheme). initThemes() only needs ThemeStore
      # to filter @light/@dark online themeLinks; skip it when none exist.
      # Remove once upstream Vencord guards initQuickCssThemeStore similarly.
      #
      # Also fast-path pure `:root { --prop: val; }` quickCss.css updates onto
      # document.documentElement.style.setProperty(): mutating <style>.textContent
      # destroys Blink's RuleSet and triggers a ~1 s full-document selector
      # re-match across vesktop-vitrina.css's [class*="..."] rules, whereas
      # updating inline custom properties on :root only propagates values.
      # Watch <html>'s style attribute with a MutationObserver so when Discord
      # rewrites it (e.g. font-size / ThemeStore updates), our --wal-* vars are
      # restored in the same microtask before paint instead of falling back to
      # vesktop-vitrina.css's default blue.
      substituteInPlace src/api/Themes.ts \
        --replace-fail \
          $'async function toggle(isEnabled: boolean) {\n    if (!style) {\n        if (isEnabled) {\n            style = createAndAppendStyle("vencord-custom-css", userStyleRootNode);\n            VencordNative.quickCss.addChangeListener(css => {\n                style.textContent = css;\n                // At the time of writing this, changing textContent resets the disabled state\n                style.disabled = !Settings.useQuickCss;\n                updatePopoutWindows();\n            });\n            style.textContent = await VencordNative.quickCss.get();\n        }\n    } else\n        style.disabled = !isEnabled;\n}' \
          $'let rootVars = new Map<string, [string, string]>();\nlet rootObserver: MutationObserver | undefined;\nfunction syncRootVars() {\n    if (!Settings.useQuickCss || rootVars.size === 0) return;\n    const s = document.documentElement.style;\n    let dirty = false;\n    for (const [k, [v, prio]] of rootVars) {\n        if (s.getPropertyValue(k).trim() !== v || s.getPropertyPriority(k) !== prio) {\n            dirty = true;\n            break;\n        }\n    }\n    if (!dirty) return;\n    for (const [k, [v, prio]] of rootVars) {\n        s.setProperty(k, v, prio);\n    }\n    rootObserver?.takeRecords();\n}\nfunction clearRootVars() {\n    rootObserver?.disconnect();\n    rootObserver = undefined;\n    for (const prev of rootVars.keys()) document.documentElement.style.removeProperty(prev);\n    rootVars.clear();\n}\nfunction applyQuickCss(css: string) {\n    const m = /^\\s*:root\\s*\\{([\\s\\S]*)\\}\\s*$/.exec(css);\n    if (m) {\n        const pairs: [string, string, string][] = [];\n        let pure = true;\n        for (const raw of m[1].split(";")) {\n            const decl = raw.trim();\n            if (!decl) continue;\n            const d = /^(--[a-zA-Z0-9_-]+)\\s*:\\s*([\\s\\S]+?)(?:\\s*(!important))?$/.exec(decl);\n            if (!d) { pure = false; break; }\n            pairs.push([d[1], d[2].trim(), d[3] ? "important" : ""]);\n        }\n        if (pure && pairs.length > 0) {\n            if (style.textContent) style.textContent = "";\n            const next = new Map<string, [string, string]>();\n            for (const [k, v, prio] of pairs) next.set(k, [v, prio]);\n            for (const prev of rootVars.keys()) {\n                if (!next.has(prev)) document.documentElement.style.removeProperty(prev);\n            }\n            for (const [k, [v, prio]] of next) {\n                document.documentElement.style.setProperty(k, v, prio);\n            }\n            rootVars = next;\n            if (!rootObserver) {\n                rootObserver = new MutationObserver(syncRootVars);\n                rootObserver.observe(document.documentElement, { attributes: true, attributeFilter: ["style"] });\n            }\n            rootObserver.takeRecords();\n            return;\n        }\n    }\n    clearRootVars();\n    style.textContent = css;\n    // At the time of writing this, changing textContent resets the disabled state\n    style.disabled = !Settings.useQuickCss;\n    updatePopoutWindows();\n}\nasync function toggle(isEnabled: boolean) {\n    if (!style) {\n        if (isEnabled) {\n            style = createAndAppendStyle("vencord-custom-css", userStyleRootNode);\n            VencordNative.quickCss.addChangeListener(css => {\n                if (Settings.useQuickCss) applyQuickCss(css);\n            });\n            applyQuickCss(await VencordNative.quickCss.get());\n        }\n    } else {\n        style.disabled = !isEnabled;\n        if (!isEnabled) {\n            clearRootVars();\n        } else {\n            applyQuickCss(await VencordNative.quickCss.get());\n        }\n    }\n}' \
        --replace-fail \
          $'        currentTheme = themeStore.theme;\n        initThemes();' \
          $'        currentTheme = themeStore.theme;\n        if (Settings.themeLinks.some(l => /^@(light|dark) /.test(l))) {\n            initThemes();\n        }'

      # Trim quickCss.css watcher debounce from 50 ms to 10 ms so live pywal
      # palette updates land before ThemeWave sweeps across Vesktop while still
      # coalescing O_TRUNC + write from `cat > quickCss.css`.
      substituteInPlace src/main/ipcMain.ts \
        --replace-fail \
          $'        quickCssWatcher = watch(QUICK_CSS_PATH, { persistent: false }, debounce(async () => {\n            sender.postMessage(IpcEvents.QUICK_CSS_UPDATE, await readCss());\n        }, 50));' \
          $'        quickCssWatcher = watch(QUICK_CSS_PATH, { persistent: false }, debounce(async () => {\n            sender.postMessage(IpcEvents.QUICK_CSS_UPDATE, await readCss());\n        }, 10));'
    '';
    # The build strips types without checking them, so an API change in a
    # Vencord bump would otherwise only show up as a broken Ctrl+K.
    preBuild = (old.preBuild or "") + ''
      pnpm test:ts
    '';
  });
in
{
  options.frogix."vesktop" = {
    enable =
      lib.mkOption {
        type = lib.types.bool;
        default = config.frogix.enable;
        description = "vesktop with hw accel and arRPC";
      }
      // {
        ui = {
          displayName = "Vesktop";
          summary = "Discord client";
          area = "Chat";
          category = "Apps";
        };
      };

    switcher.enable =
      lib.mkOption {
        type = lib.types.bool;
        default = config.frogix.enable;
        description = ''
          Replace Discord's Ctrl+K with the frogix switcher (and Ctrl+T with the
          current server's channel view, disabled outside servers): unread channels
          grouped by server, your most visited channels, and Tab to browse a server's
          channels by category. It also fills Discord's home page in place of
          the friends list (still one click away), with a home button at the
          left of every channel header. It is a Vencord plugin, so enabling it builds
          Vencord from source and pins it to the nixpkgs version instead of
          letting Vesktop download updates. It also carries the small script that
          curves the joins between chat bubbles of different widths.
        '';
      }
      // {
        ui = {
          displayName = "Quick switcher";
          summary = "Replaces Ctrl+K";
        };
      };
  };

  config = lib.mkIf cfg.enable {
    programs.vesktop = {
      enable = true;
      package = lib.mkIf cfg.switcher.enable (pkgs.vesktop.override { inherit vencord; });
      vencord.useSystem = cfg.switcher.enable;
      settings = {
        discordBranch = "stable";
        tray = false;
        minimizeToTray = false;
        hardwareVideoAcceleration = true;
        disableMinSize = true;
        arRPC = true;
      };
    };

    # Ensure Vencord enables quickCss.css + custom.css without overwriting the
    # user's mutable settings/settings.json (which stores all plugin settings).
    home.activation.vesktopVencordTheme = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      vencord_settings="${config.xdg.configHome}/vesktop/settings/settings.json"
      run mkdir -p "$(dirname "$vencord_settings")"
      if [ ! -f "$vencord_settings" ]; then
        run ${pkgs.jq}/bin/jq -n '{useQuickCss: true, enabledThemes: ["custom.css"], plugins: {ThemeAttributes: {enabled: true}}}' > "$vencord_settings"
      elif ! ${pkgs.jq}/bin/jq -e '.plugins.ThemeAttributes.enabled == true and .useQuickCss == true and ((.enabledThemes // []) | index("custom.css") != null)' "$vencord_settings" >/dev/null 2>&1; then
        tmp="$vencord_settings.frogix.tmp"
        if ${pkgs.jq}/bin/jq '.plugins.ThemeAttributes.enabled = true | .useQuickCss = true | .enabledThemes = (((.enabledThemes // []) + ["custom.css"]) | unique)' "$vencord_settings" > "$tmp"; then
          run mv -f "$tmp" "$vencord_settings"
        else
          rm -f "$tmp"
        fi
      fi
    '';

    # Static theme sheet: colours come from --wal-* custom properties written
    # in-place to settings/quickCss.css by pywal, so switching wallpapers never
    # unloads or re-fetches custom.css.
    xdg.configFile."vesktop/themes/custom.css".text =
      builtins.replaceStrings
        [
          "--vt-gap:          6px;"
          "--vt-radius:       16px;"
          "--vt-radius-card:  20px;"
          "--vt-radius-panel: 28px;"
          "--vt-radius-sm:    14px;"
          "--vt-beat:         12s;"
          "'Nunito'"
          "'Frogix Bold'"
          "'Maple Mono NF'"
        ]
        [
          "--vt-gap:          ${px look.gap}px;"
          "--vt-radius:       ${px look.radius.window}px;"
          "--vt-radius-card:  ${px look.radius.card}px;"
          "--vt-radius-panel: ${px look.radius.panel}px;"
          "--vt-radius-sm:    ${px look.radius.control}px;"
          "--vt-beat:         ${if look.idleMotion && !look.reduceMotion then "12s" else "0s"};"
          "'${look.uiFont}'"
          "'${look.boldFont}'"
          "'${look.monoFont}'"
        ]
        (builtins.readFile ./vesktop-vitrina.css);
  };
}
