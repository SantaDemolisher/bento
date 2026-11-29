# Bento: agent guide

Bento is Sachin's personal all-in-one Mac menu bar app: a fork of Vorssaint
(GPL-3.0-or-later) that absorbs every menu bar / background utility on this Mac
into one app with one menu bar icon. Quality bar: if the typical utility is a
7/10, every Bento feature is a 9.5. The launcher (Raycast-class, `CommandBar`)
must be better than Raycast itself.

`PLAN.md` lists the workstreams. Do only the workstream you were given.

## Build, run, test

- Build your own Developer variant: `BENTO_DEV_SUFFIX=<ws> ./build.sh --dev`
  → `build/stage.noindex/Bento (Dev <ws>).app`, bundle id
  `com.sachinmitra.bento.dev.<ws>`. Clean build ≈ 90 s.
- Health check: `./build/BentoDeveloper --selftest` must print `SELFTEST OK`.
- Tests: `./build.sh --test`, one suite with `./build.sh --test-suite=NAME`,
  list with `./build.sh --list-tests`. The test executable compiles an explicit
  source list in `build.sh` (search `Sources/Vorssaint/Core/Defaults.swift` there);
  add new pure-logic sources and new test files to it. Tests passing does not
  prove the app builds: build the app too.
- Add no new compiler warnings (a few pre-existing test warnings are known).
- Look at what you built. The Mac is locked overnight, so screenshots come back
  black; render views offscreen instead: list your views in
  `Sources/Vorssaint/Support/Snapshots/Snapshots+<ws>.swift` (only you edit that file),
  build, then run `./build/BentoDeveloper --render-snapshots /tmp/bento-<ws>-snaps [name-filter]`
  and Read the PNGs (light and dark). Feed views realistic sample data. Materials and
  Liquid Glass draw flat offscreen; judge layout, type, spacing, colour and states as a
  demanding designer would. When the screen is unlocked, `screencapture -l <id>` with
  ids from `swift Tools/WindowIDs.swift "Bento (Dev <ws>)"` also works.

## Shipping updates

- The public repo is github.com/SantaDemolisher/bento (`origin`, branch `main`).
  Installed copies check its GitHub Releases and install updates signed by team
  QGS5WC3XA6. To ship: commit on `main`, then `Tools/release.sh` (patch bump; or
  `minor`, `major`, an exact version, plus optional notes). It tests, builds,
  signs a DMG, tags, pushes and publishes the release.
- Never publish personal data: no emails, keys, IP addresses or account names in
  code, docs or commit metadata (commits use the GitHub no-reply address).

## Hard rules

- Never pass `--install`, never write to /Applications, never run `sudo`, never
  touch ~/Library/LaunchAgents or system settings, never quit or kill any app or
  process except your own `Bento (Dev <ws>)` build. Other agents run in parallel.
- The owner is asleep: permission prompts (Accessibility, Screen Recording,
  Location, Bluetooth, admin password for the privileged helper) cannot be
  granted tonight. Build the feature fully anyway: clear permission UI, graceful
  degradation, and logic covered by unit tests. Never block waiting on a grant.
- Keep code identifiers (`Vorssaint` module, `VORSSAINT_*` flags, type names). Only
  user-visible text says Bento.
- New files start with:
  `// SPDX-License-Identifier: GPL-3.0-or-later` and
  `// Copyright (C) 2026 Bento contributors`.
- New feature strings are English only. Follow the existing `FeatureStrings`
  pattern but return the English struct for every `AppLanguage`; write no
  translations. Adjust localization contract tests only as far as that requires.
- No telemetry. Network only where a feature needs it (weather, currency rates,
  Hue bridge on the LAN, local Ollama), and say so in its settings.
- Commit on your branch in small logical commits. Do not merge or rebase other
  branches.

## Architecture (inherited from Vorssaint)

- `Sources/Vorssaint/App` lifecycle and status item, `Core` catalogs, strings and
  preferences (`Defaults.swift` holds every `DefaultsKey`), `Services` behaviour,
  `UI` views, `Support` diagnostics. Keep decisions out of views so they can be
  tested.
- A feature is an `AppFeature` case in `Core/FeatureCatalog.swift` with group,
  icon, strings, availability and permission checks on every entry point. Trace an
  existing feature end to end before adding one, e.g.
  `grep -rln "portManager\|PortManager" Sources` (Defaults, FeatureCatalog,
  FeaturePresets, strings, service, panel view, settings page, SettingsDirectory,
  FeatureHubSettings, FeatureVisibilitySupport, SettingsView).
- Optional background work stops when its feature is disabled. Preferences take
  part in settings backup (`SettingsBackup.swift`); machine-specific or private
  state is excluded explicitly.
- Shared files many workstreams touch (FeatureCatalog, Defaults, SettingsView,
  SettingsDirectory, MenuPanelView, PanelLayout, FeatureHubSettings,
  CommandBarCatalog, build.sh test list): append your additions at the end of each
  list or switch, under a `// Bento: <ws>` comment, and keep those edits minimal so
  branches merge cleanly. Put everything else in new files under your own folders.
- Design language: reuse `UI/Theme.swift`, `SettingsCard`, `SharedUI.swift`, the
  menu panel sections and Liquid Glass support. New UI must look native to the
  rest of the app: same spacing, type scale, SF Symbols, motion and empty states.
- Expose every new action as a launcher (`CommandBar`) command where it makes
  sense, so the launcher can reach all of Bento.

## Before you blame yourself for a failing test

If a suite fails, check whether it also fails on the base commit before treating
it as yours (`git stash -u && ./build.sh --test-suite=NAME; git stash pop`).
Rerun timing-sensitive suites once in isolation on the working branch before comparing them with the base commit.
