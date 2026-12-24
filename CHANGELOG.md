# frogix changelog

User-facing changes, new modules, option renames, and breaking changes.
Newest entries first. Each entry starts with a `## YYYY-MM-DD — <title>`
heading; `frogix-changelog` uses those headings to track what you have read.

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
