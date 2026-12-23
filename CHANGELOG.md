# frogix changelog

User-facing changes, new modules, option renames, and breaking changes.
Newest entries first. Each entry starts with a `## YYYY-MM-DD — <title>`
heading; `frogix-changelog` uses those headings to track what you have read.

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
