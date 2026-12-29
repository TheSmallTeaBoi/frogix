# AGENTS.md

**frogix** is a public modular NixOS flake/distro. Everything is declarative;
the whole system is one `frogix.*` option tree.

## First: whose machine is this?

If `git config user.name` is `TheSmallTeaBoi`, or the change is meant for
upstream frogix, skip to *Developing frogix*. Otherwise the user **runs** frogix
on their own machine: follow only this section.

- **Work only in `hosts/<their host>/`** (`hostname`, `ls hosts/`).
  `frogix-update` refuses to run once other files have changed, except their own
  flake inputs (`docs/faq.md`). No host yet: `docs/getting-started.md`.
  `template`, `vm` and `ratholomew` are examples, not to be edited.
- Read `hosts/<their host>/AGENTS.md` if it exists: the user's own instructions,
  which win over this section. Save lasting preferences there, not here.
- Look for a `frogix.*` option in `docs/options.md` first, then use plain NixOS
  or home-manager options. `docs/hosts.md` shows which go under
  `home-manager.users.<user>`.
- Bigger things go in a new `.nix` file imported from the host's `default.nix`.
  Override modules from the host (`lib.mkForce` if needed), never edit them.
- A value set in the host locks its row in Settings; `lib.mkDefault` doesn't.
- Never change an existing `stateVersion`. Never put secrets in a `.nix` file:
  the Nix store is world-readable.
- `git add` new files, check with
  `nixos-rebuild build --flake ~/frogix#<their host>`, then let the user apply
  it with `nixb`.
- If a fix belongs in `modules/`, suggest an upstream issue or PR.

# Developing frogix

Read `docs/architecture.md`, `docs/hosts.md` and `docs/getting-started.md`
before structural changes.

## Where code goes

- **Hardware facts** (monitors, disks, kernel modules, interfaces, GPU vendor,
  timezone, hostname, stateVersion) go in `hosts/<name>/`.
- **Hardware workarounds** (patched packages, AppImage wrappers, udev rules, env
  hacks) are opt-in modules, default **off** unless the baseline desktop assumes
  that hardware. `frogix.enable = true` must never break a fresh host.
- **Everything else** is a module knob with a universal-sensible default.

## Everything feels like the same app

A change to the look, motion or visible behaviour (colours, fonts, radii,
animation, hover and selection states) applies to **every** surface that can
show it: Vitrina (bar, launcher, Settings, lock), login and boot screens, niri,
terminal, editor, browser, Vesktop, GTK and Qt apps. Shared settings live in
`frogix.look`. If a surface cannot do it, say so.

## Non-negotiables

- **Declarative only.** No setup scripts or "run this once" steps; runtime work
  is a systemd unit, udev rule or activation script inside a module.
- **Module defaults are never machine-specific.** Hosts override them.
- **Every `enable` defaults to `config.frogix.enable`.** Exceptions default
  `false` with a comment saying why.
- **No enable passthroughs.** If a module would only set another `enable`, hosts
  use the plain `programs.*` / `services.*` option instead.
- **Never bump `system.stateVersion` or `frogix.home.stateVersion`.** It breaks
  application data.
- **`git add -A` before rebuilding.** Flakes only see tracked files.
- **Secrets never land in the store.** Use sops (`modules/system/secrets/`;
  patterns in `modules/system/sops.nix` and `pi.nix`).
- Leave `modules/unfree` alone: gitignored personal content.

## Layout

- `hosts/<name>/`: one machine each, auto-discovered by `flake.nix`.
- `modules/system/<area>.nix` (NixOS) and `modules/home-manager/<area>.nix`
  (HM, set under `home-manager.users.<user>.frogix.*`): one area per file,
  registered in that tree's `default.nix`. `modules/default.nix` passes
  `frogix.enable` and `frogix.user` from NixOS to HM.
- Flake inputs providing a NixOS module go in `hostModules` in `flake.nix`, HM
  ones in `modules/home-manager/default.nix`. Never put one between the "your
  own inputs" comments: that spot is for forks.

## Options

Declare `options.frogix.<area>` with an `enable`, and put the config under
`lib.mkIf cfg.enable`.

- Every option carries Settings frontmatter:
  `lib.mkOption { ... } // { ui = { displayName = "..."; summary = "..."; }; }`.
  `summary` is one short line; `hidden = true` keeps it out of the app. `input`
  (`dir`, `file`, `monitor`, `font`, `timezone`, `app`, `time`, `icons`) picks a
  picker, `unit` labels a number. `area` and `category` go once per area, on
  `enable` if it has one; areas sharing both share a dropdown, so small features
  should join an existing one.
- `description` is the only module prose, rendered into `docs/options.md`. Write
  it for users.
- Identity values (git email, paths, matrix id) are `nullOr str`, default
  `null`; write nothing when unset.
- Paths a module installs itself derive from `config.home.homeDirectory` or
  `config.frogix.user`; they are not knobs.
- A value a module cannot work without has **no default**. Add a placeholder for
  it to `nixosDocModule` / `hmDocModule` in `flake.nix`, or the docs eval fails.
- Quote dashed areas: `frogix."emeet-linux"`.
- Coupled features use `assertions` naming the modules that travel together
  (see `modules/system/services.nix`).

## Recipes

**Workaround module:** one file, sources pinned by hash. The header comment and
description say why it exists, the upstream behaviour, how to bump it and when
to delete it. Match `vial.nix`, `xodus-nexus.nix`, `hermes.nix`.

**New host:** `docs/getting-started.md`.

**Changelog:** add an entry at the top of `CHANGELOG.md` for user-facing changes
(features, fixes, renamed options, changed defaults, required host edits), and
at least one before every push. Heading: `## YYYY-MM-DD — <short title>`. Never
edit or delete published headings; `frogix-changelog` tracks them by exact line.

**pi `surplus` provider** (`modules/system/pi/surplus-provider.ts`): edits do
nothing until a rebuild. Test with
`pi --extension ./modules/system/pi/surplus-provider.ts -p --model … "hi"`.
Sellers differ per request, so keep the request shape conservative (`COMPAT`
pins the instruction role to `system`; some sellers reject `developer`).

## Before you are done

```bash
nix eval --raw .#docs.optionsMd > docs/options.md  # after touching options
nix fmt                                            # always
nix build --no-link .#checks.x86_64-linux.frontmatter
nixos-rebuild build-vm --flake .#vm                # smoke test; there is no CI
```

The frontmatter check is also a pre-commit hook, enabled per clone with
`git config core.hooksPath .githooks`.

## Style

- Comments explain *why*. Date temporary hacks and state when to remove them.
- `mkDefault` lets a host win; `mkForce` only when overriding upstream.
- `pkgs.writeShellApplication` with `runtimeInputs` over `writeShellScript`;
  `lib.getExe` / `lib.getExe'` for binaries.
- Keep the repo warning-free: fix deprecated options, don't suppress them.
