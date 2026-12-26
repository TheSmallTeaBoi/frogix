# frogix changelog

User-facing changes, new modules, option renames, and breaking changes.
Newest entries first. Each entry starts with a `## YYYY-MM-DD — <title>`
heading; `frogix-changelog` uses those headings to track what you have read.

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
