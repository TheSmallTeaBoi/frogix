# frogix changelog

User-facing changes, new modules, option renames, and breaking changes.
Newest entries first.

## 2026-12-30 — Vitrina launcher survives monitor disconnects

- The Vitrina launcher now recreates its Wayland layer surface after a monitor
  disconnects and reconnects (such as power-cycling a display after idle),
  instead of staying unmapped until Vitrina is restarted.

## 2026-12-29 — Ctrl+T opens the current server in Vesktop's switcher

- Pressing `Ctrl+T` in Vesktop now opens the frogix quick switcher directly in
  the current server's channel view, and is disabled when you are not in a
  server.

## 2026-12-29 — qutebrowser matches Vitrina

- Tabs are now rounded pills on a sunken bar, with a solid accent pill that
  slides between them (and a gentle idle glint, following `frogix.look`).
- Completions, prompts, and keyhints now rise out of the status bar with
  Vitrina's concave corner fillets, a live pill search header and sliding
  accent selection pill in completions, and floating toast pills for messages.
- Downloads, hints, menus, and tooltips use Vitrina's rounded, borderless
  tonal surfaces and update live with your palette.

## 2026-12-29 — Discord's sidebar is no longer cut off on wide screens

- In landscape, the server rail and DM/channel list now always have enough
  room. Names and the user panel were squeezed, with the list running under the
  chat.
- The name above "Edit Profiles" in Discord's settings, and the selected tab on
  profiles, no longer have their letters shaved off.

## 2026-12-29 — No more white rim on sung lyrics

- Word-timed lyrics in the bar no longer show a thin white edge around the
  words already sung.

## 2026-12-29 — AI agents know how to set up your machine

- `AGENTS.md` now starts with instructions for agents working on your own
  machine: they stay in your `hosts/` directory, so `frogix-update` keeps
  working.
- Put your own instructions for them in `hosts/<name>/AGENTS.md`. Updates never
  overwrite it.

## 2026-12-29 — Songs take over the bar clock

- While a song plays, its title or current lyric line replaces the time and
  date in the bar. The clock comes back when you pause.
- Hovering the bar pill now shows the scrolling lyrics under the mini player,
  when the song has them.

## 2026-12-29 — `frogix-update` keeps your own flake inputs

- Add your own inputs between the "your own inputs" comments in `flake.nix` and
  commit it with `flake.lock`: `frogix-update` and Settings, Updates now merge
  them instead of refusing.
- Shared packages always get the versions frogix uses, so a `nix flake update`
  committed in your fork is undone by the next update. Your own inputs move to
  their latest version; put a commit hash in the URL to hold one still.
- With `frogix.updateNotifier.updatePackages` on, it still refuses.

## 2026-12-29 — Changelog notifications fetch from upstream

- `frogix-changelog` now fetches `CHANGELOG.md` from upstream (cached locally)
  instead of only reading the copy from your current build, so new entries show
  up after the daily update check instead of after a rebuild. The shell
  reminder still reads the cache only, so opening a shell stays fast and
  offline-safe.

## 2026-12-29 — Lyrics prefer word-by-word timing

- Vitrina now reads lrclib's word timing and lights the current line word by
  word, in the bar and in the Media tab. It is used only when title, artist, version and
  length (within 2s) match and the timing agrees with other entries for the
  song; otherwise you get line timing as before.
- When lrclib has no word timing, Vitrina also asks NetEase, Kugou, AMLL TTML
  DB and BetterLyrics (without a key, so only songs it already has). **They are
  sent the song's title and artist.** Turn this off with
  `frogix.vitrina.extraLyrics` or Settings, Sound, "More lyrics sources".

## 2026-12-28 — The desktop moves a little

- Every few seconds a glint crosses whatever is selected (workspaces, Settings,
  Discord, GTK lists); a new minute rolls into the bar's clock.
- An unread notification is now a ripple across that clock instead of a dot,
  and it clears when the notification is dismissed, expires or is closed.
- The lock and login screens' wallpaper drifts slowly and their clock sways.
- The kitty and Emacs cursors keep breathing when you stop typing.
- Turn it off with `frogix.look.idleMotion` (Settings, Appearance). "Reduce
  motion" turns it off too.

## 2026-12-28 — Wait for wallpaper updates during theme changes

- `rice-apply` now waits for `awww img` (with a timeout) before exiting,
  so automatic switches from `wal-cycle` and `rice-auto` no longer kill
  the wallpaper update while still changing the colorscheme.

## 2026-12-28 — Clipboard previews

- In the Mod+R clipboard launcher, hover a row or use the arrow keys to
  preview an image or scroll through the full text before copying it.

## 2026-12-28 — Faster Vitrina launchers

- Mod+D and the other launcher shortcuts open a prepared panel without
  starting a new Qt client. Emoji search prepares its index in the background.
- Window search uses live niri updates. The clipboard and Open With pickers
  reuse search data as you type.

## 2026-12-28 — Single-line Discord names

- Compact chat in Vesktop keeps names on one line beside the timestamp.
  Names that exceed the available width end in an ellipsis.

## 2026-12-28 — Smooth Discord message hover

- Hovering a compact message in Vesktop now highlights just that message,
  with a clean edge where it meets the next bubble.

## 2026-12-28 — Wallpaper colours in the terminal

- The frogix engine samples six colours from the wallpaper for terminal text
  and their bright variants. A slot can change hue when the wallpaper has
  a limited palette.
- Vesktop uses those colours for chat participants and ANSI code blocks.

## 2026-12-28 — Tidier Discord chat bubbles

- Messages you send in Vesktop no longer show your name, and their timestamps
  sit on the right.
- In compact mode the other person's name heads each group instead of repeating
  on every message, server tags are hidden, hover times sit beside the bubble,
  wrapped lines are no longer indented, and replies are marked with a quote bar.
- Bubbles are rounded on every corner, and consecutive messages from one person
  join into a single shape. With `frogix.vesktop.switcher.enable` (the default)
  the steps between different widths are curved.

## 2026-12-28 — qutebrowser scroll speed

- New `frogix.qutebrowser.scrollFactor` (default `1.0`) makes scrolling in qutebrowser faster or slower.

## 2026-12-27 — Lyrics light up word by word

- Where the lyrics entry has word timing, the current line in the Media tab now lights up word by word as it is sung instead of flipping in whole.
- Lyrics no longer switch half a second before their timestamp.

## 2026-12-27 — Workspace icons

- A workspace on the bar gets an icon for what is on it (code, chat, video,
  games and so on) instead of its number. Empty ones keep the number.
- Edit which apps get which icon in Settings, or with
  `frogix.vitrina.workspaceIcons`.
- The two fixed niri workspaces are now named `web` and `chat`. If your host
  config refers to the old icon names, update it.

## 2026-12-27 — Perch CLI module

- New opt-in `frogix.perch.enable` installs Perch AI's `perch` command.

## 2026-12-27 — High resolution scrolling in Settings

- Lists, pages and sliders in Settings follow high resolution wheels and
  touchpads smoothly.
- Scrolling on the bar changes volume by the amount turned, and moves one
  workspace per whole notch instead of one per wheel event.

## YYYY-MM-DD — <title>`
heading; `frogix-changelog` uses those headings to track what you have read.

## 2026-12-27 — Screen edges removed

- The thin frame along the sides and bottom of the main screen is gone; only
  its rounded corners remain, also with Floating bar on.
- `frogix.look.frame` is removed. Delete it from your configuration if you set
  it.

## 2026-12-27 — Every setting in Settings

- Settings has a new Configuration page listing every `frogix.*` option, read
  from the modules and grouped by category, with a control for each kind: sliders, pickers for
  folders, monitors, fonts, time zones and apps, and editable lists. Changing one edits `hosts/<name>/configuration.nix`, so the
  file stays the only place it is kept; Apply rebuilds.
- Apply moved there from the Updates page.
- An option you set this way is locked on the other Settings pages, like any
  option in your configuration. Remove it from the file to release it.

## 2026-12-27 — Floating bar dialogs

- With Floating bar on, the launcher, password prompt and other dialogs now
  grow out of the middle pill instead of hanging below it.

## 2026-12-27 — NetworkManager, and prompts for Wi-Fi and Bluetooth

- **Breaking:** `frogix.networkd` now runs NetworkManager instead of dhcpcd and
  iwd. Saved Wi-Fi networks do not carry over, so join them again. Apply with
  `nixos-rebuild boot` and reboot, so the network is not swapped underneath you.
  `frogix.networkd.interfaces` now limits wired interfaces only.
- `iwctl` is gone; use `nmcli` or vitrina's network settings.
- vitrina now asks for Wi-Fi and VPN passwords and Bluetooth pairing codes. If
  you run your own agents (blueman, nm-applet), set
  `frogix."vitrina-agent".enable = false`.

## 2026-12-27 — "Open with" and permission questions in vitrina

- When an app asks what to open something with, or for permission to do
  something, vitrina now asks instead of GNOME's or GTK's dialog. Turn it off
  with `frogix."vitrina-portal".enable = false`.

## 2026-12-27 — Bouncy lock, unlock and login

- The lock screen is now part of vitrina and animated: a ringed circle brings it
  in, the clock and password drop into place, and unlocking closes it over your
  desktop. hyprlock takes over if it can't start.
- The login screen moves the same way, and the session opens with a matching
  round reveal. `frogix.look.reduceMotion` turns the movement into fades.
- `vitrina-lock` now takes `--instant`, `--grace <seconds>` and `--wait`. Point
  any keybind of yours that runs `hyprlock` at `vitrina-lock`.
- Rebuild, then log out and back in.

## 2026-12-27 — Floating bar spacing

- Match the space above and below floating pills to Niri's window gap,
  including when a window has a focus ring.

## 2026-12-27 — Floating bar

- Turn on Floating bar in Settings → Appearance to split the top bar into
  rounded pills. Set `frogix.look.floatingBar` in Home Manager to lock the choice.

## 2026-12-27 — Restore Vesktop participant bubbles

- The Frogix switcher now supplies missing author information for chat
  bubbles. Fully quit and reopen Vesktop after rebuilding to load the plugin.

## 2026-12-27 — Separate bold font

- Set Home Manager’s `frogix.look.boldFont` for Vitrina labels, clocks and
  Vesktop emphasis. It follows `uiFont` by default.

## 2026-12-27 — Roomier Vesktop messages

- Chat bubbles have more padding and use the desktop UI font at a medium
  weight. Cozy replies show the quoted message as a quiet line above the author.

## 2026-12-27 — Participant colours in Vesktop

- Your messages sit on the right in the wallpaper accent. Other participants
  keep a consistent tint across messages, replies and pings. Frogix enables
  Vencord's ThemeAttributes plugin for this layout.

## 2026-12-27 — Accented Discord messages

- Compact bubbles now hug short messages. Both chat layouts use a stronger
  wallpaper tint and a second accent for replies. Pings use a third
  tint and solid mention pills.

## 2026-12-27 — Vitrina chat bubbles

- Vesktop wraps Cozy messages in wallpaper-tinted bubbles and Compact
  messages in rounded rows. Portrait layouts use the full text column.

## 2026-12-27 — Vesktop follows the editor palette

- Discord code blocks now use the wallpaper colours from Emacs. Sidebar
  headings, selected channels and focused inputs share Vitrina accents.

## 2026-12-27 — Codex CLI in the coding pack

- Added OpenAI Codex CLI (`codex`) to `frogix.packages.coding`, sourced from
  `llm-agents.nix` so it tracks upstream releases daily.

## 2026-12-27 — Wallpaper colour cache pre-generation

- Added `wal-precache` (`run`, `start`, `stop`, `status`) to pre-generate
  pywal dark and light palettes in parallel for every wallpaper in
  `frogix.wallpapersDir` without touching the active theme.
- Added a **Colour cache** row to Settings → Appearance that shows how many
  wallpapers are cached and lets you pre-generate them in the background (with
  live progress in Settings and the Wallpaper island tile, matching Updates).

## 2026-12-27 — Faster Discord theme switching and switcher user controls

- Sped up live palette and light/dark switching in Vesktop/Discord: Vencord now
  applies `:root { --wal-*: ... }` updates inline on `document.documentElement`
  instead of mutating `<style>.textContent` (avoiding a ~1 s full-document Blink
  selector re-match), `vesktop-vitrina.css` defines `--vt-*` tokens once on
  `:root`, `rice-apply` writes `quickCss.css` immediately, and Vencord's watcher
  debounce is lowered from 50 ms to 10 ms.
- Stopped Vencord from unloading and re-fetching `custom.css` whenever Discord's
  `ThemeStore` flips between light and dark modes (unless `@light`/`@dark`
  online `themeLinks` are configured).
- Fixed `ThemeWave` sweeping before apps finished repainting: it now waits for
  `rice-apply` to finish plus a 180 ms settle beat (capped at 450 ms) instead of
  starting the wave 35 ms after launch, so Qt, GTK, and Electron/Discord windows
  are already recoloured behind the wave.
- Added user controls (status cycle, mute, deafen, voice disconnect when in a
  call, and User Settings) to the frogix switcher (`Ctrl+K`) and Home screen,
  both as quick buttons in the header and as searchable keyboard commands.

## 2026-12-26 — Pywal website themer for qutebrowser

- Added `qute-darkreader` (`frogix.qutebrowser.darkreader`, enabled by default),
  a fast Dark Reader-like website themer that remaps websites to your active
  pywal colorscheme in both dark and light modes with zero white flash and
  sub-millisecond live palette updates on wallpaper switches.
- Bound `<Space>td` to the floating per-site control panel (`:darkreader-panel`)
  and `<Space>tD` to quick per-site toggling (`:darkreader-toggle`), alongside
  `:darkreader-{global-toggle,mode,accent,status,reload}` for switching between
  the `dynamic` CSS-variable engine and `filter` GPU matrix mode or toggling
  accent tinting without reloading pages.

## 2026-12-26 — Cohesive cross-app theming and live theme-switch fixes

- Fixed a Quickshell 0.3.2 segfault during `ThemeWave` theme switches
  (`QtWaylandClient::QWaylandSurface::surface_enter`): patched
  `WlrScreencopyContext::OutputTransformQuery` in `display.nix` to bind
  `wl_output` with a private `wl_output_listener` instead of inheriting
  `QtWayland::wl_output` (which caused Qt's `QWaylandScreen::fromWlOutput()`
  to misidentify it as a `QWaylandScreen` and dereference a null vtable).
- Eliminated the pre-transition screen freeze on theme switches while keeping
  Vitrina's refractive circular wave transition (`ThemeWave` / `wave.frag.qsb`):
  `set-wal` pre-stages GTK/icon themes and pre-decodes static wallpapers to BMP
  off-screen, and `ThemeWave` starts the circular wave immediately (~50 ms
  after capture) instead of waiting for `awww` and background apps to finish.
  Automatic switches (shuffle timer, sunrise/sunset, login) fade live via
  `RICE_STYLE=fade` without covering the screen.
- Fixed live theme reloads across wrapped NixOS binaries and toolkits: Kitty's
  tab bar (`.kitty-wrapped`), Doom Emacs (`.emacs-*-wrapped`, plus silenced the
  first-run `emojify` download prompt), GTK3 (`frogix-a`/`frogix-b` race guard
  plus Vitrina-cohesive styling for Nemo's sidebar, pill pathbar, borderless
  toolbar, and status bar), and GTK4/libadwaita apps (`pavucontrol`, File
  Roller, Loupe, Nicotine+ with zero stray Adwaita blue tab/focus accents,
  nested double-pill search entries, or hairlines) now recolour live on
  dark-to-dark and dark-to-light switches without CSD close buttons.
- Fixed the Qt5/Qt6 theme stack: dropped `QT_STYLE_OVERRIDE=fusion` (removing
  `qt6ct`'s misconfiguration warning), selected `Fusion` with `[Interface]`
  stylesheets so `qt-style.qss` actually loads cleanly without multi-column
  rounded-cell artifacts or broken custom item delegates, and mapped link
  colours to the wallpaper accent.
- Live-recolouring terminal stack: Starship prompts, tmux status pills/borders,
  and `fzf` now use reserved OSC 4 slots (`248`–`255`) so already-printed
  prompts and tmux bars recolour instantaneously alongside Kitty; tmux blends
  seamlessly with Kitty's background (`bg=default`) and themes its menus and
  popups; `bottom`, `lazygit` (startup popups disabled), and Fish track live
  wallpaper-tinted ANSI roles cleanly in both dark and light modes.
- Qutebrowser and `qute-ublock`: shielded Qutebrowser from `qt6ct`'s global
  `qt-style.qss` in `ricelive.py` (keeping `qt6ct`'s live `QPalette` for menus
  and dialogs) so completion rows render as flat full-width bars, download bars
  keep their status backgrounds and text contrast (fixing black-on-black
  downloads), and docked panels have no rogue rounded corners; `qute://*`
  internal pages use a live pywal stylesheet instead of startup-only forced
  dark mode, insert/passthrough status bars use clean `selection`/`second_bg`
  tints, and `qute-ublock`'s floating panel matches Vitrina's borderless tonal
  cards and live-updates while open.
- Stopped Sunshine from popping up the "Share Screen" portal dialog on every
  login: on Niri hosts, Sunshine now launches with `capture=wlr` so it uses
  Niri's `zwlr_screencopy_manager_v1` directly without probing `portalgrab`,
  while keeping `~/.config/sunshine/sunshine.conf` writable for the Web UI.
- Vesktop, Firefox, Feishin, and Vitrina polish: expanded Vesktop's theme to
  cover Discord Visual Refresh / Mana tokens and all built-in theme classes
  (with clean compact and cozy message styling and non-destructive Vencord
  activation), improved Firefox tab contrast and borderless `about:` styling,
  added `frogix.look` fonts to Feishin, fixed Vitrina's light-mode off toggle
  knob, anchored Vitrina's top corner fillets and power menu flush against the
  side frame edges (preventing the bar layer from being inset by the side
  frame exclusive zones), and removed bottom-row clipping in the Launcher.

## 2026-12-26 — Updates in Settings, remapped keys, and a boot animation

- Settings can install updates: what is new, one button, progress, and a way
  back to earlier versions. It asks for your password before changing anything.
  It builds the configuration in `~/frogix`. For a button that also updates apps
  and system packages, set `frogix.updateNotifier.updatePackages = true`.
- New Settings pages: Mouse and keyboard, Apps (what opens what, and what starts
  when you log in) and Power (when to lock, turn off the screen and sleep).
  Displays can change resolution, size, rotation and placement, and goes back by
  itself if you don't confirm.
- Remapped keys and buttons are in Settings too, under Mouse and keyboard. Press
  the key, then what it should do. Your Input Remapper presets show up there and
  keep working. In a configuration, use `frogix.input.remaps`.
- What your configuration sets, Settings shows with a lock and does not change.
  To give a starting value that Settings may change, use `lib.mkDefault`.
- The new options behind it: `frogix.input`, `frogix.idle`, `frogix.xdg.apps`,
  `frogix.look.reduceMotion`, `frogix.pywal.mode`, `frogix.daylight.nightLight`
  and `frogix.daylight.warmth`.
- The computer starts and shuts down with an animation in your last colours. Turn
  it off with `frogix.splash.enable = false`.
- `frogix.display.autoLogin` is gone, and so is the lock screen that opened right
  after it. You now log in once, on the login screen. Remove the option from your
  host, or the rebuild stops and says so.
- Touchpads now tap to click and scroll naturally. Change it in Settings or with
  `frogix.input.touchpad`.
- Lock and screen times come from `frogix.idle`, in minutes. Anything you set in
  `services.hypridle.settings` is no longer read.
- Emacs buffers now share the normal window background (removing the mismatched
  border around the frame), Vesktop updates its palette in-place via
  `quickCss.css` with no reload flash plus a bubbles-lite Vitrina chat view,
  GTK3/GTK4 and Qt5/Qt6 apps gain borderless Vitrina styling (`qt-style.qss`
  and expanded `gtk-colors.css`), and automatic theme changes (shuffle /
  sunrise / sunset) recolour live without freezing the screen (manual waves
  are also snappier).

## 2026-12-26 — A Settings app, a login screen, and fewer dead ends

- New Settings app: network, Bluetooth, appearance, displays, sound,
  notifications, shortcuts and this computer. Open it with Mod+I, from the
  launcher or from the bar menu. The menu keeps only the quick switches.
- New Bluetooth devices can be paired from Settings. Wi-Fi no longer needs the
  card to be called `wlan0`.
- Vitrina asks for your password when an app needs admin rights. Before, those
  requests failed without a word unless you had set up an agent yourself. If you
  run another one, such as `polkit-gnome`, remove it.
- The login screen matches the lock screen and wears your last wallpaper and
  colours. To keep another theme, set `services.displayManager.sddm.theme`.
- USB sticks and external disks announce themselves, and can be opened and
  ejected from the bar menu.
- Laptops show their battery in the bar and warn at 20, 10 and 5%.
- The processor, memory and address line is gone from the menu. Settings has it
  under This computer, and the menu speaks up when something is wrong.
- Shuffle picks wallpapers that suit light or dark mode. Turn that off with
  `frogix.pywal.matchMode = false`. Mark favourites to see them more often, and
  hide the ones you don't want.
- `frogix` is now the default colour backend for both modes. To keep the old
  colours, set `frogix.pywal.darkBackend = "colorz"` and
  `frogix.pywal.lightBackend = "wal"`.
- Added `frogix.look`: `density` (compact or roomy), `roundness`, fonts, and
  each size on its own.
- Pictures open in Loupe instead of feh and archives in File Roller. Archives
  were set to an app that was never installed. More image, video, audio and
  archive types have a default app.
- Clearer names: Quiet, Stay awake, Sleep, Restart, Log out.

## 2026-12-26 — Wallpaper themes rebuilt

- Apps now get colours by job instead of sharing pywal's 16 terminal colours:
  cards, sidebars and popups stand out from the background, errors are red, and
  text on buttons and selections is readable. This applies to every backend.
- Your own files in `~/.config/wal/templates` can use the new names, such as
  `{raised}`, `{subtle}`, `{accent}`, `{on_accent}` and `{error}`. The full list
  is at the top of `modules/home-manager/pywal-frogix.py`.
- Added `frogix`, a pywal backend made for this setup. The background is equally
  dark for every wallpaper and only its hue changes, and the 8 bright terminal
  colours are no longer copies of the first 8.
- Added `frogix.pywal.lightBackend`. Light mode was fixed to `wal`.
- Backgrounds are nearly neutral now, with only a hint of the wallpaper. Colour
  is kept for what is active or selected.
- New look for the whole desktop. No outlines, rounder shapes, bolder text in
  Nunito, and one rule everywhere: the tab, row or workspace you are on is a
  solid accent shape.
- Vitrina's floating pills are gone. The bar is now the top of a thin frame
  around the main screen, and panels, menus and the volume popup grow out of
  its edges. Workspaces show their icon or number.
- Vitrina: a big clock and date in the island, new control tiles, and a roomier
  launcher. Tiles with options have an arrow for them; right click still works.
- Animations share the same curves in Vitrina, niri and Discord, including
  Discord's menus, channels and quick switcher.
- Changing the theme is now one movement. The new colours are worked out first,
  then a single wave carries the wallpaper and every app over together, across
  all monitors, from where you clicked. Changes you didn't ask for, like the
  wallpaper timer or sunset, fade instead. Screens with a fullscreen window
  switch without the effect. Without Vitrina, niri cross-fades the screen.
- Open GTK3 apps and Firefox now change colour without a restart. This needs
  `frogix.gtk`, which is on by default.
- The wallpaper picker shows every wallpaper instead of the first 60, and marks
  the current one.
- Fixed a workspace staying red after you had already looked at it, and the
  launcher shrinking to a leftover pill when it closed.
- Newly themed: the shell prompt, fzf, bottom, lazygit, Firefox, Herdr, Feishin,
  folder icons and a simpler lock screen. For Herdr and Feishin, pick the
  `frogix` theme once in the app's settings.
- Removed rofi and `frogix.rofi`; the Vitrina launcher replaces it. Delete any
  `frogix.rofi` settings from your host config, or it will not build.
- With lazygit enabled, `LG_CONFIG_FILE` points at the theme, so a hand-written
  `~/.config/lazygit/config.yml` is no longer read. Use
  `programs.lazygit.settings` instead.
- Log out and in after rebuilding, and restart Firefox, qutebrowser and Discord.
- Some apps still need a restart to pick up a new wallpaper's colours: bottom,
  lazygit and GTK4 apps. GTK4 apps do follow dark and light while open.

## 2026-12-26 — Lyrics match better and show in the island

- The Media tab of the open island now shows the full lyrics, following the
  song line by line.
- The lyric in the bar only appears when the song, artist and runtime all
  match, so no more lyrics from other songs or from sped-up and live versions.
  When only the words match, they show in the Media tab without timing.
- The bar lyric now clears during solos and outros.

## 2026-12-25 — Focus priority removed, scx_lavd is back

- Removed `frogix."focus-priority"`. It could break up background audio, and it
  needed the scx_lavd scheduler turned off. Delete any
  `frogix."focus-priority"` settings from your host config, or it will not
  build.
- scx_lavd runs again by default through `frogix.boot`.

## 2026-12-25 — Snappier qutebrowser

- `frogix.qutebrowser.hardwareVideo.enable = true` decodes video on the GPU.
  Off by default, tested on NVIDIA only. Add `hardwareVideo.blockAv1 = true` if
  your GPU cannot decode AV1 (NVIDIA before the RTX 30 series).
- Going back or forward now restores the page from memory, scroll position
  included, instead of loading it again. Turn it off with
  `frogix.qutebrowser.backForwardCache.enable = false`.
- Restored tabs now load when you focus them instead of all at startup. Set
  `programs.qutebrowser.settings.session.lazy_restore = false` to go back.
- If your root is tmpfs, add `.cache/qutebrowser` to
  `frogix.impermanence.user.directories` to keep the web cache across reboots.
- Restart qutebrowser after rebuilding.

## 2026-12-25 — Discord home page is now the switcher

- Vesktop's home page now shows the Ctrl+K switcher full screen instead of the
  friends list. In wide windows it hides the server and channel lists too.
- A home button at the left of every channel header takes you there.
- The friends list, requests and Add Friend are behind the Friends button at the
  top right of the home page, which also counts pending requests.
- The switcher now favours the servers, channels and DMs you visited most in
  the last two weeks, in unreads, in search, and in the "Frequent" list that
  replaces "Recent".
- Restart Vesktop after rebuilding. `frogix.vesktop.switcher.enable = false`
  turns this off along with the switcher.

## 2026-12-24 — No more stutter when the wallpaper changes

- A running qutebrowser now picks up only the changed colours instead of
  re-reading its whole config, keybindings and adblocker on every wallpaper or
  light/dark change. Restart qutebrowser once after rebuilding.
- Timed wallpaper shuffles run at idle priority, so they yield to games and
  other busy programs.
- qutebrowser's internal pages and w3schools now leave forced dark mode when the
  rice is light.

## 2026-12-24 — Auto appearance, working night light, apps follow light/dark

- Appearance in vitrina has a new Auto mode: light by day, dark by night. Also
  available as `rice-mode auto`. Picking Light or Dark (or Mod+Shift+L) leaves it.
- Fixed night light doing nothing before sunset. On now warms the screen
  immediately at any hour; the new Auto mode warms it after sunset.
- Night light has a temperature slider (2500–6000 K): right-click the Night Light
  tile in Controls. Mode and temperature survive reboots.
- The Wi-Fi and Bluetooth tiles now work the same way: click turns them on or
  off, right click opens the networks or devices.
- GTK 3/4, Qt, icons and Emacs now follow light mode instead of staying on their
  dark variants. libadwaita apps need a restart to pick up the new palette.
- Host config: set `frogix.daylight.latitude` and `frogix.daylight.longitude`
  (home-manager side) for real sunrise/sunset times. Without them the auto modes
  switch at 07:00 and 19:00 (`frogix.daylight.sunrise` / `.sunset`).

## 2026-12-24 — `frogix-update` works on forks

- `frogix-update` now merges from upstream frogix instead of `origin`, which on a
  fork is the fork itself and never had anything new. Run `git push` afterwards
  to update your fork.
- Your version of anything under `hosts/` wins conflicts, and hosts you deleted
  stay deleted. Local commits are merged instead of rebased, so no force-push.
- The update reminder now clears once you have updated a fork.
- If your installed version still says "already up to date", update once by hand,
  then rebuild:
  1. `git add hosts && git commit -m "my host"` (fine if there is nothing to
     commit)
  2. `git pull --no-rebase -X no-renames https://github.com/thesmallteaboi/frogix main`
  3. Only if you renamed or deleted `hosts/ratholomew` and git reports a conflict
     there: `git rm -r hosts/ratholomew`, then `git commit`.

## 2026-12-24 — Discord theme: Ctrl+K navigation, no top bar

- Ctrl+K in Vesktop now opens the frogix switcher: unread channels grouped by
  server, then recent ones. Type to search everything, or press Tab to browse a
  server's channels by category. Restart Vesktop after rebuilding to get it.
- In the switcher, Shift+Enter marks the selected channel or server as read, and
  "Mark all as read" (Ctrl+Shift+Enter, twice) clears everything it lists.
- Added `frogix.vesktop.switcher.enable` (on by default). It builds Vencord from
  source, so Vencord now updates with the flake instead of by itself. Set it to
  `false` to go back.
- In portrait and narrow windows, the server and channel lists are now hidden.
- Hover the line at the top edge to drop down the servers, channels (in columns
  by category), and voice panel. The line turns bright when the current server
  has unread channels, and red when you have mentions.
- Switching channels no longer triggers heavy page restyling from the theme. The
  line's unread colours now come from the switcher, so it stays dim if you turn
  that off.
- Unread channel dots are brighter in every layout.
- Removed Discord's top bar, including its back/forward, inbox, help, and window
  buttons.

## 2026-12-24 — Blueman removed, plus startup, RomM, and system tuning

- `frogix.services` no longer enables Blueman. If you use its applet or manager,
  set `services.blueman.enable = true;` in your host.
- Emacs now starts on the first `emacsclient` call instead of at every login, so
  the first window opens slower and login gets lighter.
- RomM runs one web worker, caps its Redis cache at 64 MB, and runs at low CPU
  and disk priority.
- Smaller write-back buffers so large copies no longer stall the desktop, and
  split-lock throttling and the NMI watchdog are off.

## 2026-12-24 — Leaner qutebrowser ad-block lists

- Blocking now uses only the Brave ad-blocker, with uBlock Origin's default lists
  plus Fanboy's Annoyance. The separate hosts blocklist and the overlapping
  AdGuard, regional, and adult-site lists are gone. Run `:adblock-update` after
  rebuilding.

## 2026-12-24 — Focused window gets CPU priority (opt-in)

- Added `frogix."focus-priority".enable`: when the CPU is busy, the focused
  niri window's app gets a larger share than background apps
  (`frogix."focus-priority".weight`, default 1000 against 100).
- Enabling it turns off the scx_lavd scheduler, which ignores CPU weights.
- Vitrina now starts each app in its own systemd scope instead of as a child of
  the bar, so every launched app gets its own priority.

## 2026-12-24 — SponsorBlock with visible feedback in qutebrowser

- Replaced the third-party SponsorBlock userscript with an in-tree one: skips
  show a notice with an Undo button, segments are coloured on the seekbar, and
  you are told when the SponsorBlock server cannot be reached.
- Added `frogix.qutebrowser.sponsorblock.skipCategories` (default
  `[ "sponsor" ]`, as before) to also skip intros, self-promotion, and so on.
- After rebuilding, run `:greasemonkey-reload` (or restart qutebrowser) and
  reload open YouTube tabs.

## 2026-12-24 — Respect disabled wallpaper shuffle on login, unlock, and DPMS resume

- Added `wal-restore` and persisted the active wallpaper path in
  `~/.config/rice/wallpaper`: when wallpaper shuffle is disabled in Vitrina (or
  `frogix.pywal.cycleInterval = 0`), re-logging in, unlocking `hyprlock`, and
  waking outputs from DPMS now restore/repaint the current wallpaper instead of
  picking a random one.

## 2026-12-24 — Standalone dual-orientation Discord CSS

- Replaced the `midnight`-based Discord theme with a standalone, from-scratch
  `vitrina` stylesheet (`modules/home-manager/vesktop-vitrina.css`) with zero
  external `@import`s and hash-independent selectors.
- Added automatic horizontal/vertical layout switching via CSS media queries:
  landscape screens get persistent multi-pane vitrina islands, while portrait
  and narrow windows (`<= 959px`) get the compact layout described above, with a
  hover-expandable member avatar rail.

## 2026-12-23 — Safe `frogix-update` command

- Added `frogix-update` (shipped with `frogix.updateNotifier`): refuses to run
  if anything outside `hosts/` has local changes, stashes `hosts/`, pulls
  `origin/main`, restores and stages `hosts/`, and prompts you to run `nixb`.

## 2026-12-23 — Vitrina Appearance tile icon fix

- Fixed the Appearance tile icon in Vitrina's control center, replacing the
  missing `U+F53F` glyph with `U+E22B` (`nf-fae-palette_color`) supported by
  `Maple Mono NF`.

## 2026-12-23 — Active media player tracking

- Vitrina's hover mini-player, top-bar art, and middle-click now follow the
  currently playing (or last active) MPRIS player instead of always binding to
  the first player on D-Bus.
- Niri's `XF86AudioPlay`/`Next`/`Prev` media keys now route to the currently
  playing player first and enable `services.playerctld` by default to remember
  the last active player across pauses.

## 2026-12-23 — Update notifier & changelog

- Added `frogix.updateNotifier` (on by default): checks upstream frogix daily,
  sends a desktop notification when new commits land, and prints a one-line
  reminder in new interactive shells.
- Added `CHANGELOG.md` and `frogix-changelog` so notable changes and breaking
  updates surface automatically after a rebuild.
