# `frogix.*` options

The full option reference, generated from the live option tree — this is
what the modules declare.

Every `enable` defaults to `frogix.enable`, so a host that sets only
`frogix.enable = true` gets the whole suite; everything below can be
overridden per host. Values shown are the universal defaults.

Options are listed alphabetically and split by tree: system modules first,
home-manager modules second (the latter are set under
`home-manager.users.<user>.frogix.*`).

After touching a module's options, regenerate this page (module prose lives
in the option descriptions, not here):

```bash
nix eval --raw .#docs.optionsMd > docs/options.md
```

# system modules (nixos side)

## frogix.enable



Whether to enable the frogix module suite.



*Type:*
boolean



*Default:*

```nix
false
```



*Example:*

```nix
true
```




## frogix.packages.enable



the frogix package sets (packs below follow this master switch)



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.packages.coding



dev tooling (nix-alien, devenv, claude code, codex, secret/keyring CLIs)



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.packages.gui



personal GUI apps (obsidian, calibre, warpinator, obs, pandoc)



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.packages.keyboard



QMK firmware tooling (the Vial GUI lives in frogix.vial)



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.packages.music



music listening/library tools (production plugins live in frogix.musicMaking)



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.packages.musicPlayer



which music player the music pack installs and niri launches on
Mod+L; switch it per host (package, launch command, and window app-id)



*Type:*
submodule



*Default:*

```nix
{ }
```




## frogix.packages.musicPlayer.package



the player package the music pack installs



*Type:*
package



*Default:*

```nix
pkgs.feishin
```




## frogix.packages.musicPlayer.appId



Wayland app-id niri matches to float the player window



*Type:*
string



*Default:*

```nix
"feishin"
```




## frogix.packages.musicPlayer.command



executable niri spawns on Mod+L (a bare name resolves against the installed package)



*Type:*
string



*Default:*

```nix
"feishin"
```




## frogix.packages.piracy



aria2 + stremio :)



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.packages.rice



ricing CLI (pywal)



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.packages.terminal



core CLI tools (fetch, browse, clipboard, av wrangling, compression)



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.bailian-cli.enable

install the official Alibaba Cloud Model Studio CLI (` bl `) from its
published npm tarball (not in nixpkgs). used by the herdr token-plan
quota meter (` bl usage token-plan `). impermanence persists ~/.bailian
when enabled so the OAuth login survives reboots



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.boot.enable



frogix boot: latest kernel, ntsync, quiet splash, systemd-boot, memlock ulimit and performance governor



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.computer-use-linux.enable



accessibility plumbing (AT-SPI bus, GTK/Qt bridge env) that
@agent-sh/computer-use-linux needs to read this desktop. the binary
itself is not installed here: it ships inside the pi package
npm:@agent-sh/computer-use-linux (see frogix.pi.settings.packages),
which downloads it when pi starts. disabling this makes computer-use’s
apps/state tools come back empty; changes take effect for new login
sessions only (the variables are PAM session variables)



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.core.enable



desktop machine defaults: timezone, zram, fonts, qt, peripheral
hardware (uinput/bluetooth/opentabletdriver), and the hm-backup-sweep
that clears stale home-manager .back files before activation so
app-rewritten configs can’t wedge the switch



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.core.fonts



extra system font packages (the rice’s Maple Mono NF ships regardless — kitty/vitrina/emacs/qt hard-code it)



*Type:*
list of package



*Default:*

```nix
[
  <derivation noto-fonts-2026.12.01>
  <derivation noto-fonts-color-emoji-2.051>
]
```




## frogix.core.iconPackages



icon theme packages installed system-wide



*Type:*
list of package



*Default:*

```nix
[ ]
```




## frogix.core.java.enable



programs.java for the desktop



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.core.timeZone



system timezone



*Type:*
string



*Default:*

```nix
"UTC"
```




## frogix.core.zram.algorithm



zram compression algorithm



*Type:*
string



*Default:*

```nix
"zstd"
```




## frogix.core.zram.memoryPercent



zram swap size as percent of RAM



*Type:*
signed integer



*Default:*

```nix
50
```




## frogix.display.enable



sddm + the niri session, and the session plumbing its config hard-references



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.emeet-linux.enable



emeet-linux webcam control panel with hotplug preset replay



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.emeet-linux.applyPreset.enable



Re-apply a saved emeet-linux preset when the camera is plugged in.



*Type:*
boolean



*Default:*

```nix
true
```




## frogix.emeet-linux.applyPreset.preset



Name of the preset to replay, as saved in the app’s Presets tab.
Single word: it ends up in a systemd ExecStart line.



*Type:*
string



*Default:*

```nix
"default"
```




## frogix.emeet-linux.applyPreset.presetFile



JSON file the app writes its presets to.



*Type:*
string



*Default:*

```nix
"${config.users.users.${cfg.applyPreset.user}.home}/.config/emeet-linux/presets.json"
```




## frogix.emeet-linux.applyPreset.usbId



Vendor:product id of the camera, as ` lsusb ` prints it.



*Type:*
string matching the pattern [0-9a-f]{4}:[0-9a-f]{4}



*Default:*

```nix
"328f:00e7"
```




## frogix.emeet-linux.applyPreset.user



User whose emeet-linux presets are read.



*Type:*
string



*Default:*

```nix
"user"
```




## frogix.gaming.enable



gamemode, gpu-screen-recorder and the game package rack



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.impermanence.enable



persist only declared system and user state under persistPath using
nix-community/impermanence (NixOS bind mounts, not Home Manager
symlinks). auto-persists state for enabled frogix/system services
(including doom emacs’s cache and jerrito’s downloaded model store),
redirects sops-nix’s age key and sshd host keys into persistPath, and
caps journald/coredump usage. host disk mounts (/, /persist, /nix) stay
in hosts/<name>/



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.impermanence.coredumpMaxUse



systemd-coredump storage cap under /var/lib/systemd/coredump



*Type:*
string



*Default:*

```nix
"500M"
```




## frogix.impermanence.extraDirectories



additional system directories to persist under persistPath (strings or impermanence directory attrsets)



*Type:*
list of (string or (attribute set))



*Default:*

```nix
[ ]
```




## frogix.impermanence.extraFiles



additional system files to persist under persistPath (strings or impermanence file attrsets)



*Type:*
list of (string or (attribute set))



*Default:*

```nix
[ ]
```




## frogix.impermanence.hideMounts



pass x-gvfs-hide to bind mounts so file managers do not list every persisted path as a separate volume



*Type:*
boolean



*Default:*

```nix
true
```




## frogix.impermanence.journalMaxUse



systemd-journald storage cap (SystemMaxUse when persistLogs is on, RuntimeMaxUse when off)



*Type:*
string



*Default:*

```nix
"500M"
```




## frogix.impermanence.persistLogs



persist /var/log across reboots (journald is capped by journalMaxUse so logs cannot fill the persistent disk)



*Type:*
boolean



*Default:*

```nix
true
```




## frogix.impermanence.persistPath



mountpoint of the persistent filesystem (must have neededForBoot = true in the host’s fileSystems)



*Type:*
string



*Default:*

```nix
"/persist"
```




## frogix.impermanence.user.directories



directories relative to frogix.user’s home directory to persist via
NixOS bind mounts (environment.persistence.<persistPath>.users.<user>)
so apps doing atomic writes do not break



*Type:*
list of (string or (attribute set))



*Default:*

```nix
[ ]
```




## frogix.impermanence.user.files



files relative to frogix.user’s home directory to persist via NixOS bind mounts



*Type:*
list of (string or (attribute set))



*Default:*

```nix
[ ]
```




## frogix.input.enable



libinput defaults: flat mouse accel, no middle emulation



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.musicMaking.enable



musnix realtime audio tweaks + the plugin rack (LV2/LADSPA/VST)



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.networkd.enable



NetworkManager network stack



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.networkd.firewall



enable the NixOS firewall (defaults on; hosts that need open ports can disable it or open specific ports)



*Type:*
boolean



*Default:*

```nix
true
```




## frogix.networkd.interfaces



wired interfaces NetworkManager is allowed to manage (empty = all of them; wireless ones are always managed)



*Type:*
list of string



*Default:*

```nix
[ ]
```




## frogix.nix.enable



nix daemon settings, caches and nix tooling defaults (also sets nixpkgs.config.allowUnfree)



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.nix.caches



extra binary caches: substituter url -> signing key



*Type:*
attribute set of string



*Default:*

```nix
{ }
```




## frogix.nix.comma.enable



comma on top of the nix-index database



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.nix.documentation



enable the NixOS documentation (slows generations down)



*Type:*
boolean



*Default:*

```nix
true
```




## frogix.nix.experimentalFeatures



nix experimental-features to enable



*Type:*
list of string



*Default:*

```nix
[
  "nix-command"
  "flakes"
]
```




## frogix.nix.gc.automatic



run nix-collect-garbage on a schedule



*Type:*
boolean



*Default:*

```nix
true
```




## frogix.nix.gc.dates



systemd calendar for the gc timer



*Type:*
string



*Default:*

```nix
"weekly"
```




## frogix.nix.gc.options



extra flags passed to nix-collect-garbage



*Type:*
string



*Default:*

```nix
"--delete-older-than 3d"
```




## frogix.nix.ld.enable



programs.nix-ld for prebuilt binaries



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.nix.optimise.automatic



run nix-store --optimise on a schedule



*Type:*
boolean



*Default:*

```nix
true
```




## frogix.nix.optimise.dates



systemd calendar for the optimise timer



*Type:*
list of string



*Default:*

```nix
[
  "weekly"
]
```




## frogix.nix.permittedInsecurePackages



nixpkgs.config.permittedInsecurePackages



*Type:*
list of string



*Default:*

```nix
[ ]
```




## frogix.nix.trustedUsers



nix trusted-users



*Type:*
list of string



*Default:*

```nix
[
  "root"
  "@wheel"
]
```




## frogix.nvidia.enable



nvidia graphics stack: driver + vaapi env (firefox hw-accel prefs apply if a host enables firefox)



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.perch.enable



install the Perch AI terminal agent (` perch `) from its published npm
tarball (not in nixpkgs, proprietary). sign in with ` perch login `.
impermanence persists ~/.perch when enabled so the login survives
reboots



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.pi.enable



pi coding agent with its shared setup and binary cache



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.pi.cache.enable



add pi.nix’s cachix substituters and signing keys to nix.settings.
upstream ships them only as flake nixConfig, which nix ignores
without --accept-flake-config — declared here the agent builds from
the cache with no flags on any host that imports frogix



*Type:*
boolean



*Default:*

```nix
true
```




## frogix.pi.env



extra literal environment variables exported before pi launches
(merged with envFile/secrets). values land in the nix store, so only
put non-secret settings here — secrets belong in the secrets knob or
the envFile dotenv



*Type:*
attribute set of string



*Default:*

```nix
{
  PI_BG_HANDOFF_CONFIG = "/nix/store/31ammy1l85skr2h8wjl99a285gdav9fc-pi-bg-handoff.json";
  PI_SKIP_VERSION_CHECK = "1";
}
```




## frogix.pi.envFile



name of a sops secret holding a KEY=VALUE dotenv that is sourced
(set -a) into pi’s environment on every launch. defaults to
hermes_env, which carries SURPLUS_API_KEY — the key the surplus
provider extension interpolates at request time — along with other
now-retired hermes vars that pi simply ignores. the module declares
the secret owned by frogix.user so the invoking user can read it;
exclusive with the secrets knob



*Type:*
null or string



*Default:*

```nix
"hermes_env"
```




## frogix.pi.extensions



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
task wakes/notifications in the pi-polish row style, keep Herdr’s
OSC 7501 status at ` working ` during host-side waits instead of letting
a yielding turn settle as done/idle, and run the lean local automode
guardrail whose single System One decision-model call sees the policy
prompt, last user prompt, bounded recent conversation, capped
AGENTS.md, working directory and tool call. the Token
Plan provider itself is pi’s
built-in qwen-token-plan. pricing is key-scoped: the
calling key’s provider allow/deny list and trust preference (read via
/v1/keys by secret prefix) filter the live /api/markets order book, so
/model shows what this key can actually pay, and /models-by-price ranks
models by blended 9:1 in:out $/1M



*Type:*
list of (absolute path or string)



*Default:*

```nix
[
        ./pi/surplus-provider.ts
        ./pi/default-model.ts
        ./pi/autocompact.ts
        ./pi/bg-notify.ts
        ./pi/ui.ts
        ./pi/herdr-ask-user-blocked.ts
        ./pi/automode.ts
      ]
```




## frogix.pi.mcp



contents of pi’s mcp.json — remote MCP servers and their exposure,
recursively merged into ~/.pi/agent/mcp.json on each invocation (the
wrapper merges declarative entries over the file; unmanaged entries
are kept). defaults to the ransack.tools server, which gives pi its
web search and page-fetch tools; its bearer key is read from the
RANSACK_API_KEY environment variable, so put the key in
frogix.pi.envFile or frogix.pi.secrets, never inline here



*Type:*
attribute set



*Default:*

```nix
{
  mcpServers = {
    ransack = {
      description = "Search, fetch and read the live web (metasearch fanout + page extraction ladder)";
      exposure = "direct";
      headers = {
        Authorization = "Bearer ${RANSACK_API_KEY}";
      };
      toolExposure = {
        fetch = "hidden";
        get_report = "hidden";
        ransack_permit_search = "hidden";
        search = "hidden";
        search_memory = "hidden";
      };
      url = "https://ransack.tools/mcp";
    };
  };
}
```




## frogix.pi.models



optional extra models.json installed into ~/.pi/agent/models.json
(contents 0600; user-owned state wins once written — delete the file
to re-seed). not needed for surplus: that provider and its live
model/pricing discovery come from the bundled extension
(frogix.pi.extensions), so catalogue entries never go stale here



*Type:*
null or absolute path



*Default:*

```nix
null
```




## frogix.pi.promptTemplates



shared prompt templates passed to pi via --prompt-template on every invocation



*Type:*
list of absolute path



*Default:*

```nix
[ ]
```




## frogix.pi.rules



shared instructions appended to pi’s system prompt on every machine
(upstream passes them via --append-system-prompt). edit here to
change pi everywhere; a host may override with its own text or a
path to a rules file



*Type:*
null or strings concatenated with “\n” or absolute path



*Default:*

```nix
"Verify work before declaring it working or done. Never 'recall', investigate using your tools."
```




## frogix.pi.secrets



environment variable -> sops secret name. the module declares each
secret (owned by frogix.user: the pi wrapper runs as the invoking
user, root-owned 0400 secrets would be unreadable) and exports it
into pi’s environment at launch — pi.nix cats the file at runtime,
so nothing secret-shaped lands in the store. the keys must exist in
the shared secrets.yaml; requires frogix.sops



*Type:*
attribute set of string



*Default:*

```nix
{ }
```



*Example:*

```nix
{ OPENAI_API_KEY = "openai_api_key"; }
```




## frogix.pi.settings



shared contents of pi’s settings.json, recursively merged into
~/.pi/agent/settings.json on each invocation. defaults to starting
every machine on pi’s built-in qwen-token-plan provider with
deepseek-v4.1-flash-1214 — the provider ships its own live catalog
discovery and upstream thinking levels, with its key read from
frogix.pi.envFile as QWEN_TOKEN_PLAN_TEAM_API_KEY. the surplus
intelligence provider remains registered and selectable, with live
catalog discovery and its key also from frogix.pi.envFile

the subagents.* defaults keep pi-subagents’ children on the current
session’s model and attach the surplus provider inside background
children, which otherwise start without the parent’s --extension flags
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
to the active model’s context window, and bg-notify.ts steers completed
background-task notifications into the active run as they finish while
skipping tasks the agent already read



*Type:*
attribute set



*Default:*

```nix
{
  defaultModel = "deepseek-v4.1-flash-1214";
  defaultProvider = "qwen-token-plan";
  packages = [
    "npm:pi-subagents"
    "npm:@getpipher/vision"
    "npm:@agent-sh/computer-use-linux"
    "npm:pi-bg-handoff"
    "npm:pi-openui"
    "npm:@juicesharp/rpiv-ask-user-question"
    "npm:pi-polish"
    "npm:@shelken/pi-co-authored-by"
    "npm:pi-goal-x"
  ];
  quietStartup = true;
  subagents = {
    defaultModel = "inherit";
    defaultSubagentOnlyExtensions = [
      "/nix/store/v4x4c8g24k945pp5n5809i423vi3i93w-surplus-provider.ts"
      "/nix/store/yh2z4g6a7fr7zfvqg2lnkypq3slbf60b-bg-notify.ts"
    ];
  };
  theme = "system";
}
```




## frogix.pi.skills



shared skill directories passed to pi via --skill on every
invocation (paths into this repo, e.g. ./skills/nixpkgs). defaults to
anthropics/skills’ frontend-design skill, which pushes pi toward
deliberate, non-templated visual design when building web UI



*Type:*
list of absolute path



*Default:*

```nix
[ frontendDesignSkill ]
```




## frogix.pi.themes



shared themes passed to pi via --theme on every invocation



*Type:*
list of absolute path



*Default:*

```nix
[ ]
```




## frogix.romm.enable



RomM game library + nginx vhost, with its postgres/redis backing services



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.romm.biosDir



host BIOS collection bind-mounted into the container path



*Type:*
null or string



*Default:*

```nix
null
```




## frogix.romm.libraryDir



host ROM collection bind-mounted into the container path



*Type:*
null or string



*Default:*

```nix
null
```




## frogix.romm.listenAddress



address the RomM API binds



*Type:*
string



*Default:*

```nix
"0.0.0.0"
```




## frogix.romm.port



port the RomM API listens on



*Type:*
16 bit unsigned integer; between 0 and 65535 (both inclusive)



*Default:*

```nix
8080
```




## frogix.romm.resourcesDir



host path for scraped media (covers, screenshots); keeps multi-GB scraper output off the root fs



*Type:*
null or string



*Default:*

```nix
null
```




## frogix.romm.useTosec



deploy the bundled config.yml mapping TOSEC-named library folders to RomM platform slugs



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.romm.virtualHost



nginx vhost serving RomM



*Type:*
string



*Default:*

```nix
"romm.localhost"
```




## frogix.services.enable



desktop service stack: navidrome, syncthing, pipewire, sunshine,
tailscale, dbus, sshd, udev rules, gnome-keyring, fstrim,
earlyoom, input-remapper, mysql



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.services.navidrome.address



navidrome listen address (0.0.0.0 exposes it to the network)



*Type:*
string



*Default:*

```nix
"127.0.0.1"
```




## frogix.services.navidrome.musicFolder



navidrome library root (null = nixpkgs default)



*Type:*
null or string



*Default:*

```nix
null
```




## frogix.services.syncthing.configDir



syncthing config dir



*Type:*
string



*Default:*

```nix
"/home/user/.config/syncthing"
```




## frogix.services.syncthing.dataDir



syncthing default sync dir



*Type:*
string



*Default:*

```nix
"/home/user/Documents"
```




## frogix.services.syncthing.devices



syncthing device name -> device id



*Type:*
attribute set of string



*Default:*

```nix
{ }
```




## frogix.services.syncthing.folders



syncthing folder label -> path



*Type:*
attribute set of string



*Default:*

```nix
{ }
```




## frogix.shell.enable



fish shell, direnv and the core session environment



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.shell.browser



BROWSER in the session environment (null = unset, xdg-open/MIME decides; the browser is an opt-out area, so the module does not presume one)



*Type:*
null or string



*Default:*

```nix
null
```




## frogix.shell.editor



EDITOR/VISUAL in the session environment (null = unset; the editor is an opt-out area, so the module does not presume one)



*Type:*
null or string



*Default:*

```nix
null
```




## frogix.sops.enable



sops-nix with the frogix secret set (age key generated on demand)



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.sops.ageKeyFile



path to the age private key used by sops-nix during early activation.
frogix.impermanence redirects this automatically under persistPath so
decryption runs before user bind mounts exist



*Type:*
string



*Default:*

```nix
"/home/user/.config/sops/age/keys.txt"
```




## frogix.splash.enable



an animation while the computer starts and shuts down, in the colours of
the last wallpaper theme. Press Escape during it to see what is going on



*Type:*
boolean



*Default:*

```nix
config.frogix.display.enable
```




## frogix.steam.enable



steam, steam hardware, gamescope session and the steam chroot libs



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.torbox.enable



TorBox WebDAV rclone mount



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.torbox.mountPoint

where the webdav remote is mounted



*Type:*
string



*Default:*

```nix
"/mnt/torbox"
```




## frogix.torbox-music-sync.enable



weekly TorBox -> beets music sync



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.torbox-music-sync.musicDir



beets library root the sync imports into



*Type:*
string



*Default:*

```nix
"/home/user/Music"
```




## frogix.torbox-music-sync.remotePath



path inside the torbox remote to sync from



*Type:*
string



*Default:*

```nix
"nebula"
```




## frogix.updater.enable



install updates and go back to earlier versions from the Settings app, after asking for the password



*Type:*
boolean



*Default:*

```nix
config.frogix.display.enable
```




## frogix.user



the primary user the frogix modules configure (no default: set it in your host)



*Type:*
string




## frogix.users.enable



define the frogix.user account (password is set with passwd unless hashedPasswordSecret / hashedPasswordFile is configured)



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.users.extraGroups



groups the primary user is a member of (“gamemode” is added
automatically when frogix.gaming is enabled)



*Type:*
list of string



*Default:*

```nix
[ "wheel" "input" "uinput" "audio" "bluetooth" ] ++ lib.optional config.frogix.gaming.enable "gamemode"
```




## frogix.users.hashedPasswordFile



path to a file containing the salted password hash for frogix.user
(alternative to hashedPasswordSecret for hosts not storing the hash in
sops). exclusive with hashedPasswordSecret



*Type:*
null or string



*Default:*

```nix
null
```




## frogix.users.hashedPasswordSecret



name of a sops-nix secret holding the salted password hash for
frogix.user (generate with ` mkpasswd -m yescrypt `). declared with
neededForUsers = true and wired into users.users.<user>.hashedPasswordFile
so /etc/shadow is populated declaratively on every boot (required when
running an ephemeral/tmpfs root). requires frogix.sops; exclusive with
hashedPasswordFile



*Type:*
null or string



*Default:*

```nix
null
```




## frogix.vial.enable



Vial keyboard configurator (GUI plus the hidraw rule that lets it reach the keyboard)



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.vial.serial



serial fragment matched by the Vial udev rule. The default is the magic
serial stock Vial firmware advertises; override it only for a build that
sets its own VIAL_SERIAL. Check yours with ` udevadm info /dev/hidraw* `
or ` lsusb -v `.



*Type:*
string



*Default:*

```nix
"vial:f64c2b3c"
```




## frogix.vitrina-agent.enable



ask Bluetooth pairing questions, and Wi-Fi and VPN passwords, in vitrina.
Without something to ask, devices that want a code do not pair and
vitrina cannot join a secured network it has no password for. Turn it off
to use other agents such as blueman or nm-applet. Needs vitrina.



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.vitrina-portal.enable



draw the “Open with” window and the permission questions (camera,
microphone, running in the background and so on) that apps put to the
desktop portal in vitrina instead of GNOME’s and GTK’s dialogs. Needs the
niri session and vitrina. Apps with dialogs of their own keep them.



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.wine.enable



wine (wow64) + winetricks



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.xodus-nexus.enable



Xodus Nexus (PC Game Pass) AppImage wrapper



*Type:*
boolean



*Default:*

```nix
false
```




# home-manager modules (set under home-manager.users.<user>.frogix.*)

## frogix.enable



Whether to enable frogix home-manager modules.



*Type:*
boolean



*Default:*

```nix
false
```



*Example:*

```nix
true
```




## frogix.audio.enable

hardware mixer path so ACP binds the DAC’s analog volume



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.audio.mixerElement



ALSA simple element the mixer path binds hardware volume to (null = do not write override)



*Type:*
null or string



*Default:*

```nix
"Emotiva Little Ego"
```




## frogix.beets.enable



beets music tagger config



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.beets.convertDest



beets convert plugin destination



*Type:*
string



*Default:*

```nix
"/home/user/Music-lossy"
```




## frogix.beets.libraryDir



beets library directory



*Type:*
string



*Default:*

```nix
"/home/user/Music"
```




## frogix.bottom.enable



bottom system monitor with gpu + fast refresh



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.daylight.latitude



latitude used to work out sunrise and sunset for the auto appearance
and auto night light modes, and for vitrina’s weather readout; set
together with longitude. When unset, the fixed sunrise and sunset times
below apply and weather is hidden



*Type:*
null or integer or floating point number between -90 and 90 (both inclusive)



*Default:*

```nix
null
```



*Example:*

```nix
51.5
```




## frogix.daylight.longitude



longitude (east positive) paired with frogix.daylight.latitude



*Type:*
null or integer or floating point number between -180 and 180 (both inclusive)



*Default:*

```nix
null
```



*Example:*

```nix
-0.13
```




## frogix.daylight.nightLight



warmer screen colours: always, or from sunset to sunrise with auto



*Type:*
one of “off”, “on”, “auto”



*Default:*

```nix
"off"
```




## frogix.daylight.sunrise



local HH:MM the auto modes switch to day when no location is set



*Type:*
string matching the pattern ([01][0-9]|2[0-3]):[0-5][0-9]



*Default:*

```nix
"07:00"
```




## frogix.daylight.sunset



local HH:MM the auto modes switch to night when no location is set



*Type:*
string matching the pattern ([01][0-9]|2[0-3]):[0-5][0-9]



*Default:*

```nix
"19:00"
```




## frogix.daylight.warmth



colour temperature of the night light in kelvin; lower is warmer



*Type:*
integer between 2500 and 6000 (both inclusive)



*Default:*

```nix
4000
```




## frogix.desktop.enable



user desktop entries



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.emacs.enable



doom emacs + emacs server



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.emacs.orgDirectory



org directory injected into the doom config (org, org-roam and the roam db live here)



*Type:*
null or string



*Default:*

```nix
null
```




## frogix.git.enable



git with frogix defaults



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.git.email



git user.email (null = don’t set)



*Type:*
null or string



*Default:*

```nix
null
```




## frogix.git.name



git user.name (null = don’t set)



*Type:*
null or string



*Default:*

```nix
null
```




## frogix.gtk.enable



gtk/qt theme stack and cursor (rice pins stay module defaults)



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.hermes.enable



hermes-desktop client with the patched pm-package seam



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.home.enable



home-manager identity for the frogix user (username and homeDirectory come from the wrapper)



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.home.stateVersion



home-manager stateVersion: the NixOS release this machine was FIRST
installed on. never bump it afterwards



*Type:*
string




## frogix.iamb.enable



iamb matrix client config



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.iamb.matrixId



matrix account iamb logs into (null = no profile block)



*Type:*
null or string



*Default:*

```nix
null
```




## frogix.idle.lock



minutes without input until the screen locks; 0 for never



*Type:*
unsigned integer, meaning >=0



*Default:*

```nix
8
```




## frogix.idle.screenOff



minutes without input until the screens turn off; 0 for never



*Type:*
unsigned integer, meaning >=0



*Default:*

```nix
25
```




## frogix.idle.sleep



minutes without input until the computer goes to sleep; 0 for never



*Type:*
unsigned integer, meaning >=0



*Default:*

```nix
0
```




## frogix.input.focusFollowsMouse



the window under the pointer is the active one, without a click



*Type:*
boolean



*Default:*

```nix
true
```




## frogix.input.keyboard.capsLock



what the Caps Lock key does



*Type:*
one of “normal”, “ctrl”, “escape”



*Default:*

```nix
"normal"
```




## frogix.input.keyboard.layout



XKB keyboard layout; several, separated by commas, can be switched between



*Type:*
string



*Default:*

```nix
"us"
```



*Example:*

```nix
"us,es"
```




## frogix.input.keyboard.repeatDelay



milliseconds a key is held before it repeats



*Type:*
integer between 100 and 2000 (both inclusive)



*Default:*

```nix
180
```




## frogix.input.keyboard.repeatRate



how many times a second a held key repeats



*Type:*
integer between 1 and 200 (both inclusive)



*Default:*

```nix
60
```




## frogix.input.mouse.acceleration



move further when the mouse moves faster. Off suits games, which often ignore it anyway



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.input.mouse.leftHanded



swap the left and right buttons



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.input.mouse.naturalScroll



scroll the content instead of the view, like on a phone



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.input.mouse.speed



pointer speed, from -1 (slow) to 1 (fast)



*Type:*
integer or floating point number between -1 and 1 (both inclusive)



*Default:*

```nix
0
```




## frogix.input.remaps



keys and buttons that do something else, per device, through Input Remapper (needs ` services.input-remapper.enable `). Device names are the ones the Settings app shows; keys are Linux names like ` KEY_A ` and ` BTN_SIDE `, or ` WHEEL_UP `, ` WHEEL_DOWN `, ` WHEEL_LEFT ` and ` WHEEL_RIGHT `. A device listed here is locked in the Settings app, the others can be changed there



*Type:*
attribute set of attribute set of string



*Default:*

```nix
{ }
```



*Example:*

```nix
{
  "Logitech G305" = {
    BTN_SIDE = "KEY_LEFTCTRL + KEY_C";
    KEY_F13 = "disable";
    WHEEL_LEFT = "KEY_VOLUMEDOWN";
  };
}
```




## frogix.input.touchpad.ignoreWhileTyping



ignore the touchpad while typing



*Type:*
boolean



*Default:*

```nix
true
```




## frogix.input.touchpad.naturalScroll



scroll the content instead of the view, like on a phone



*Type:*
boolean



*Default:*

```nix
true
```




## frogix.input.touchpad.speed



pointer speed, from -1 (slow) to 1 (fast)



*Type:*
integer or floating point number between -1 and 1 (both inclusive)



*Default:*

```nix
0
```




## frogix.input.touchpad.tap



tap the touchpad to click



*Type:*
boolean



*Default:*

```nix
true
```




## frogix.kitty.enable



kitty terminal wired to the pywal palette



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.look.barHeight



height of the bar



*Type:*
unsigned integer, meaning >=0



*Default:*
from ` frogix.look.density `




## frogix.look.boldFont



Font for bold labels, clocks and Vesktop emphasis. Install the family through frogix.core.fonts.



*Type:*
string



*Default:*

```nix
config.frogix.look.uiFont
```




## frogix.look.density



how much space the desktop gives itself: compact keeps the bar
and the gaps thin, roomy makes them larger and easier to hit



*Type:*
one of “compact”, “roomy”



*Default:*

```nix
"compact"
```




## frogix.look.floatingBar



Show the Vitrina bar as separate rounded pills with transparent gaps. Toggle it in Settings under Appearance.



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.look.gap



space around and between windows



*Type:*
unsigned integer, meaning >=0



*Default:*
from ` frogix.look.density `




## frogix.look.idleMotion



Small animations while nothing is happening: a light crossing whatever
is selected (workspaces, Settings, Discord, GTK lists), a cursor that
keeps breathing (kitty, Emacs), and a slow drift on the lock and login
screens. ` reduceMotion ` turns them off too. The Settings switch acts
on the desktop shell at once; other apps and the login screen follow
the configuration.



*Type:*
boolean



*Default:*

```nix
true
```




## frogix.look.monoFont



font for the terminal and code; add the package to ` frogix.core.fonts ` if you change it



*Type:*
string



*Default:*

```nix
"Maple Mono NF"
```




## frogix.look.padding



space between a window’s edge and its text



*Type:*
unsigned integer, meaning >=0



*Default:*
from ` frogix.look.density `




## frogix.look.radius.card



corners of blocks inside a panel



*Type:*
unsigned integer, meaning >=0



*Default:*
20 times ` frogix.look.roundness `




## frogix.look.radius.control



corners of buttons, rows and inputs



*Type:*
unsigned integer, meaning >=0



*Default:*
14 times ` frogix.look.roundness `




## frogix.look.radius.panel



corners of popups that float on their own



*Type:*
unsigned integer, meaning >=0



*Default:*
28 times ` frogix.look.roundness `




## frogix.look.radius.window



corners of windows



*Type:*
unsigned integer, meaning >=0



*Default:*
16 times ` frogix.look.roundness `




## frogix.look.reduceMotion



fades instead of movement, in the desktop and between windows



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.look.roundness



scales every corner in every app at once: 0 is square, 1 is the normal look



*Type:*
integer or floating point number between 0 and 1.5 (both inclusive)



*Default:*

```nix
1.0
```




## frogix.look.uiFont



font for interfaces; add the package to ` frogix.core.fonts ` if you change it



*Type:*
string



*Default:*

```nix
"Nunito"
```




## frogix.niri.enable



the full niri rice: compositor config, keybinds, hypridle/hyprlock



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.niri.keepOnOutputs



declared screens hypridle must not DPMS-blank at its timeout. every
other declared screen (main, left, right) is powered off and back on
with the rest. a host whose monitor cannot be blanked — it returns in
the wrong mode, or the output drop reflows the layout — lists it here;
the lock screen’s black then covers that screen instead of
blanking it.



*Type:*
list of string



*Default:*

```nix
[ ]
```




## frogix.pywal.enable



pywal16 rice engine: set-wal, light mode and every consumer template



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.pywal.cycleInterval



minutes between wallpaper shuffles (0 = pick one at login and stay on it)



*Type:*
signed integer



*Default:*

```nix
15
```




## frogix.pywal.darkBackend



Backend pywal uses to extract dark-mode palettes.

The frogix engine keeps backgrounds dark with a hint of the wallpaper’s
shadow colour. It samples six colours from the wallpaper and adjusts
their lightness for contrast. Each colour goes into the closest available
terminal slot, so a blue wallpaper can give every slot a shade of blue.
Status indicators keep their usual colours.

The others follow the wallpaper more literally. The k-means ones, such as
colorz, keep the background near black; wal can turn murky on bright or
pastel wallpapers.

Must name a backend pywal16-full ships: wal, colorthief, fast_colorthief,
modern_colorthief, haishoku, colorz or frogix.



*Type:*
string



*Default:*

```nix
"frogix"
```




## frogix.pywal.lightBackend



Backend pywal uses to extract light-mode palettes. Takes the same names as
` frogix.pywal.darkBackend `. Accents from every backend but frogix are
darkened afterwards until they are readable on the light background.



*Type:*
string



*Default:*

```nix
"frogix"
```




## frogix.pywal.matchMode



shuffle to wallpapers that suit the current mode: darker pictures in dark
mode, brighter ones in light mode. Wallpapers you pick yourself are never
affected



*Type:*
boolean



*Default:*

```nix
true
```




## frogix.pywal.mode



dark or light, or light during the day and dark at night with auto



*Type:*
one of “dark”, “light”, “auto”



*Default:*

```nix
"dark"
```




## frogix.qutebrowser.enable



qutebrowser with the pywal rice: palette colors, ricecdp live light/dark, qute-darkreader, containers, sponsorblock, and qute-ublock



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.qutebrowser.backForwardCache.enable



Keep recently left pages in memory, so going back or forward shows them
at once, with scroll position and form contents intact, instead of
loading them again. Uses some extra RAM. Pages can opt out, in which
case they reload as before.



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.qutebrowser.darkreader.enable



Fast Dark Reader-like website themer that remaps websites to the
active pywal colorscheme in both dark and light modes, updating open
tabs live on wallpaper and mode changes without reloading. Exposes a
floating per-site panel (` <Space>td `), quick site toggle
(` <Space>tD `), and
` :darkreader-{panel,toggle,global-toggle,mode,accent,status,reload} `.



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.qutebrowser.darkreader.accentTint



Tint website primary links and blue UI accents with the active pywal
` accent ` role. When disabled, keeps a contrast-adjusted palette blue
instead. Can be toggled per site at runtime.



*Type:*
boolean



*Default:*

```nix
true
```




## frogix.qutebrowser.darkreader.mode



Default website theming engine: ` dynamic ` rewrites page CSS rules and
custom properties to live pywal CSS variables (zero flash, <1 ms
palette swaps, preserves images/video); ` filter ` applies a GPU SVG
colour matrix tuned to the active palette. Can be switched per site at
runtime.



*Type:*
one of “dynamic”, “filter”



*Default:*

```nix
"dynamic"
```




## frogix.qutebrowser.hardwareVideo.enable



Decode video on the GPU through VA-API, which QtWebEngine ships
turned off. Needs a working VA-API driver. Tested with
nvidia-vaapi-driver on an RTX 2060; if videos stay black, turn it
off again.



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.qutebrowser.hardwareVideo.blockAv1



Make YouTube send VP9 or H.264 instead of AV1. For GPUs that cannot
decode AV1, such as NVIDIA cards older than the RTX 30 series.



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.qutebrowser.scrollFactor



How far scrolling moves in qutebrowser, as a multiple of normal. niri
applies it to every wheel and touchpad scroll sent to the window,
high-resolution wheels included. Needs ` frogix.niri `.



*Type:*
integer or floating point number between 0.1 and 10 (both inclusive)



*Default:*

```nix
1.0
```



*Example:*

```nix
2.0
```




## frogix.qutebrowser.sponsorblock.skipCategories



SponsorBlock categories skipped automatically on YouTube. Each skip shows
a notice with an Undo button. The other categories are only marked on
the seekbar, except ` filler `, which is hidden unless listed here.



*Type:*
list of (one of “sponsor”, “selfpromo”, “interaction”, “intro”, “outro”, “preview”, “hook”, “music_offtopic”, “filler”)



*Default:*

```nix
[
  "sponsor"
]
```



*Example:*

```nix
[
  "sponsor"
  "selfpromo"
  "interaction"
]
```




## frogix.qutebrowser.ublock.enable



uBlock Origin-like engine layered on top of qutebrowser’s native Rust
Brave adblocker: $redirect surrogates, per-URL DocumentCreation cosmetic
CSS + native :has() + ##+js() scriptlets, incremental QWebChannel/Rust
generic cosmetic filtering (skipped when generichide is active),
budgeted procedural filters, and :ublock-{status,toggle,cosmetic-toggle,zap,reload}.



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.screens



monitor names as niri/wlpicker see them



*Type:*
submodule




## frogix.screens.autoLayout



compute niri output positions from screen widths — niri
auto-placement sorts unpositioned outputs by name, so the
physical left -> main -> right arrangement must be explicit



*Type:*
null or (submodule)



*Default:*

```nix
null
```




## frogix.screens.autoLayout.widths



logical (post-scale/transform) width per role — niri computes
x offsets cumulatively in left -> main -> right order and
top-aligns (y = 0); a position the host wrote still wins



*Type:*
attribute set of signed integer



*Default:*

```nix
{ }
```




## frogix.screens.left



the left monitor — niri/pywal use it; rules referencing an unset screen are omitted



*Type:*
null or string



*Default:*

```nix
null
```




## frogix.screens.main



the main monitor — mandatory; niri/pywal/vitrina reference it directly



*Type:*
string




## frogix.screens.outputs



niri monitor rules (mode, scale, position, transform, per-screen layout) — host hardware layout



*Type:*
list of (attribute set)



*Default:*

```nix
[ ]
```




## frogix.screens.right



the right monitor — niri/pywal use it; rules referencing an unset screen are omitted



*Type:*
null or string



*Default:*

```nix
null
```




## frogix.shell.enable



fish + starship + tmux autostart shell stack



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.sunshine.enable



sunshine game streaming with the gamescope launcher on PATH (sunshine owns conf + apps.json, not managed)



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.sunshine.output



monitor sunshine captures (null = sunshine auto-detects)



*Type:*
null or string



*Default:*

```nix
null
```




## frogix.tmux.enable



tmux with the pywal status theme



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.updateNotifier.enable



periodically check upstream frogix for new commits and surface unread
CHANGELOG.md entries fetched from upstream (desktop notifications,
terminal shell hook, and the frogix-update / frogix-update-check /
frogix-changelog commands)



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.updateNotifier.branch



branch on repoUrl to watch and merge



*Type:*
string



*Default:*

```nix
"main"
```




## frogix.updateNotifier.desktopNotifications



send a desktop notification via notify-send when a new upstream commit is detected



*Type:*
boolean



*Default:*

```nix
true
```




## frogix.updateNotifier.interval



systemd OnCalendar schedule for checking upstream updates



*Type:*
string



*Default:*

```nix
"daily"
```




## frogix.updateNotifier.repoUrl



git URL of upstream frogix: polled for new commits, merged by frogix-update, and the changelog is fetched from it. Leave it alone on a fork; it is not the address of your own repository



*Type:*
string



*Default:*

```nix
"https://github.com/thesmallteaboi/frogix.git"
```




## frogix.updateNotifier.shellHook



print pending update and unread changelog reminders when opening a new interactive shell



*Type:*
boolean



*Default:*

```nix
true
```




## frogix.updateNotifier.updatePackages



offer to update flake.lock, and with it every package, in the Settings
app. Only for whoever maintains the repository: packages normally arrive
with frogix updates, and frogix-update puts the shared ones back to
upstream’s versions. With this on it refuses to merge over your
flake.nix and flake.lock commits instead



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.user



the primary user (inherited from the NixOS side by default)



*Type:*
string




## frogix.vesktop.enable



vesktop with hw accel and arRPC



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.vesktop.switcher.enable



Replace Discord’s Ctrl+K with the frogix switcher (and Ctrl+T with the
current server’s channel view, disabled outside servers): unread channels
grouped by server, your most visited channels, and Tab to browse a server’s
channels by category. It also fills Discord’s home page in place of
the friends list (still one click away), with a home button at the
left of every channel header. It is a Vencord plugin, so enabling it builds
Vencord from source and pins it to the nixpkgs version instead of
letting Vesktop download updates. It also carries the small script that
curves the joins between chat bubbles of different widths.



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.vitrina.enable



quickshell shell packages + config, including the lock screen (vitrina-lock)



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.vitrina.extraLyrics



When lrclib.net has no word-by-word timing for a song, also ask
NetEase, Kugou, the AMLL TTML database (on GitHub) and BetterLyrics.
Each is sent the song’s title and artist. Turn it off to use lrclib
only.



*Type:*
boolean



*Default:*

```nix
true
```




## frogix.vitrina.workspaceIcons



the icon a workspace gets on the bar for what is on it: the first entry
naming one of its windows wins, so their order is their priority.
workspaces with only other windows get a plain window icon



*Type:*
list of (submodule)



*Default:*
icons for games, code, chat, video, music, mail, documents, pictures, web, terminals and files




## frogix.vitrina.workspaceIcons.*.apps

app ids, where * stands for anything, or title:text for a window title containing text



*Type:*
list of string



*Default:*

```nix
[ ]
```




## frogix.vitrina.workspaceIcons.*.icon



a glyph of Maple Mono NF



*Type:*
string




## frogix.wallpapersDir



directory wallpapers are shuffled from; seeded with the bundled
wallpaper.png while it holds no files



*Type:*
string



*Default:*

```nix
"/home/user/Pictures/Wallpapers"
```




## frogix.xdg.enable



mime default applications



*Type:*
boolean



*Default:*

```nix
false
```




## frogix.xdg.apps.archives



app that opens archives, as the name of its desktop file. null leaves it to other settings



*Type:*
null or string



*Default:*
the app frogix installs for it, if that area is enabled



*Example:*

```nix
"firefox.desktop"
```




## frogix.xdg.apps.documents



app that opens PDF documents, as the name of its desktop file. null leaves it to other settings



*Type:*
null or string



*Default:*
the app frogix installs for it, if that area is enabled



*Example:*

```nix
"firefox.desktop"
```




## frogix.xdg.apps.files



app that opens folders, as the name of its desktop file. null leaves it to other settings



*Type:*
null or string



*Default:*
the app frogix installs for it, if that area is enabled



*Example:*

```nix
"firefox.desktop"
```




## frogix.xdg.apps.images



app that opens pictures, as the name of its desktop file. null leaves it to other settings



*Type:*
null or string



*Default:*
the app frogix installs for it, if that area is enabled



*Example:*

```nix
"firefox.desktop"
```




## frogix.xdg.apps.music



app that opens music, as the name of its desktop file. null leaves it to other settings



*Type:*
null or string



*Default:*
the app frogix installs for it, if that area is enabled



*Example:*

```nix
"firefox.desktop"
```




## frogix.xdg.apps.text



app that opens text and code, as the name of its desktop file. null leaves it to other settings



*Type:*
null or string



*Default:*
the app frogix installs for it, if that area is enabled



*Example:*

```nix
"firefox.desktop"
```




## frogix.xdg.apps.video



app that opens videos, as the name of its desktop file. null leaves it to other settings



*Type:*
null or string



*Default:*
the app frogix installs for it, if that area is enabled



*Example:*

```nix
"firefox.desktop"
```




## frogix.xdg.apps.web



app that opens links and web pages, as the name of its desktop file. null leaves it to other settings



*Type:*
null or string



*Default:*
the app frogix installs for it, if that area is enabled



*Example:*

```nix
"firefox.desktop"
```



