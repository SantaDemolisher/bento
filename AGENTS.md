# Bento: agent guide

Bento is an all-in-one Mac menu bar app: a fork of Vorssaint
(GPL-3.0-or-later) that puts the small utilities people keep in their menu bar
into one app behind one icon. The bar for every feature is "better than the
standalone app it replaces"; the launcher (`CommandBar`) aims past Raycast.

## Build, run, test

- Build your own Developer variant: `BENTO_DEV_SUFFIX=<ws> ./build.sh --dev`
  → `build/stage.noindex/Bento (Dev <ws>).app`, bundle id
  `com.sachinmitra.bento.dev.<ws>`. Clean build ≈ 90 s.
- Health check: `./build/BentoDeveloper --selftest` must print `SELFTEST OK`.
- Tests: `./build.sh --test`, one suite with `./build.sh --test-suite=NAME`,
  list with `./build.sh --list-tests`. Suites run side by side, each in its own
  process (`BENTO_TEST_JOBS=N` sets how many at once); one whose checks fail is
  tried once more alone, except in a release. Tests link the real app module
  (`@testable`), so new sources and test files are picked up on their own.
  `-enable-testing` stays off in release builds.
- Add no new compiler warnings (a few pre-existing test warnings are known).
- Look at what you built. The Mac is locked overnight, so screenshots come back
  black; render views offscreen instead: list your views in
  `Sources/Bento/Support/Snapshots/Snapshots+<ws>.swift` (only you edit that file),
  build, then run `./build/BentoDeveloper --render-snapshots /tmp/bento-<ws>-snaps [name-filter]`
  and Read the PNGs (light and dark). Feed views realistic sample data. Materials and
  Liquid Glass draw flat offscreen; judge layout, type, spacing, colour and states as a
  demanding designer would. When the screen is unlocked, `screencapture -l <id>` with
  ids from `swift Tools/WindowIDs.swift "Bento (Dev <ws>)"` also works.

## Shipping updates

- Ship completed user-facing fixes and features as public Bento updates once verified.

- The public repo is github.com/SantaDemolisher/bento (`origin`, branch `main`).
  Installed copies check its GitHub Releases and offer new ones. Nothing installs
  until someone clicks, and only updates signed by team QGS5WC3XA6 are accepted.
  To ship: commit on `main`, then `Tools/release.sh` (patch bump; or `minor`,
  `major`, an exact version, plus optional notes). It tests, builds, signs a DMG,
  tags, pushes and publishes the release. Any test failure stops it, so keep the
  screen unlocked and awake while it runs.
- Releases test the committed diff from the previous release tag. Preview the selected suites with `python3 Tools/release_tests.py v<previous-version>`; for a push, use its base commit. Shared infrastructure and unknown changes run the full suite. Use `Tools/release.sh --full-tests` to force it.
- Release symbols are private unstripped executables kept under
  `~/Library/Application Support/Bento/Release Symbols/<version>/<build>/<UUID>/Bento`.
  Match the crash report's Bento image UUID, then run
  `atos -arch arm64 -o "<saved Bento>" -l <load address> <crash address>`
  to recover function names.
- Never publish personal data: no emails, keys, IP addresses or account names in
  code, docs or commit metadata (commits use the GitHub no-reply address).

## Hard rules

- Agents: don't pass `--install`, write to /Applications, run `sudo`, touch
  ~/Library/LaunchAgents or system settings, or quit/kill any app except your own
  `Bento (Dev <ws>)` build, unless the owner asks. Their copy of Bento may be running.
- Permission prompts can't be answered by an agent. Build features so they work
  fully once granted: clear permission UI, graceful degradation, and logic covered
  by unit tests. Never block waiting on a grant.
- Everything is named Bento: the `Bento` module (`BentoTests` in tests), `BENTO_*`
  flags, `bento_*` C symbols. `Tests/UpstreamSeparationTests.swift` fails if
  "vorssaint" comes back in code, build files, tools or paths, except for its short
  list. Leave what's on that list:
  - Copyright notices and visible credit. The GPL requires its legal notices to stay.
  - `/var/run/vorssaint-fan-control.{lock,active}`. Vorssaint's helper uses the same
    files, so this keeps the two apps from controlling the fans at once.
  - `VORSSAINT_DEVELOPMENT` in `FanControlXPC.swift`. The reviewed fan helper
    compiles that file, so Developer builds set this flag as well as
    `BENTO_DEVELOPMENT`.
  - Names 3.5.0 saved or documented, which Bento still reads or sets.
  - Checks for Vorssaint, a separate app people may also have. Never change, remove
    or take over its app, data or files, or treat it as Bento.
- To rename something saved or shared, write the new name, keep reading the old one,
  and test it with data in the old format (`Tests/SavedNamesTests.swift`). Never
  rename bundle or helper IDs, `UserDefaults` keys, status item names or signing
  identities. Updates, settings and permissions depend on them.
- New files start with:
  `// SPDX-License-Identifier: GPL-3.0-or-later` and
  `// Copyright (C) 2026 Bento contributors`.
- Bento is English only. Write a text where it is read. Only texts read in
  several places, long ones and ones with placeholders go into the feature's
  `…Strings` struct (`let name = "Text"`, one line in the `FeatureStrings`
  table); a placeholder text also goes into `formats` in `LocalizationTests`.
- Declare a saved setting once, in `Core/SavedSettings.swift`: `portable` ones
  take part in settings backup, `local` ones stay on this Mac.
- No telemetry. Network only where a feature needs it (weather, currency rates,
  Hue bridge on the LAN, local Ollama), and say so in its settings.
- Commit on your branch in small logical commits. Do not merge or rebase other
  branches.

## Architecture (inherited from Vorssaint)

- `Sources/Bento/App` lifecycle and status item, `Core` catalogs, strings and
  preferences (`Defaults.swift` holds every `DefaultsKey`), `Services` behaviour,
  `UI` views, `Support` diagnostics. Keep decisions out of views so they can be
  tested.
- A feature is an `AppFeature` case with one row in `Core/FeatureTable.swift`
  (name, icon, group, availability, settings page) and permission checks on every
  entry point. Trace an existing feature end to end before adding one, e.g.
  `grep -rln "portManager\|PortManager" Sources` (SavedSettings, FeatureTable,
  FeaturePresets, service, panel view, settings page, SettingsDirectory,
  FeatureHubSettings, FeatureVisibilitySupport, SettingsView).
- Optional background work stops when its feature is disabled. Preferences take
  part in settings backup (`SettingsBackup.swift`); machine-specific or private
  state is excluded explicitly.
- Shared files many workstreams touch (FeatureCatalog, Defaults, SettingsView,
  SettingsDirectory, MenuPanelView, PanelLayout, FeatureHubSettings,
  CommandBarCatalog): append your additions at the end of each
  list or switch, under a `// Bento: <ws>` comment, and keep those edits minimal so
  branches merge cleanly. Put everything else in new files under your own folders.
- Design language: reuse `UI/Theme.swift`, `SettingsCard`, `SharedUI.swift`, the
  menu panel sections and Liquid Glass support. New UI must look native to the
  rest of the app: same spacing, type scale, SF Symbols, motion and empty states.
- Expose every new action as a launcher (`CommandBar`) command where it makes
  sense, so the launcher can reach all of Bento.

| Rule | Enforcement |
| --- | --- |
| An App Panel opening replaces an open dropdown only on user request. | `BentoSurfacePresenter.willOpenAppPanel` owns dismissal, and the `notch` and `switcher-model` suites check the panel hosts. |

## Before you blame yourself for a failing test

If a suite fails, check whether it also fails on the base commit before treating
it as yours (`git stash -u && ./build.sh --test-suite=NAME; git stash pop`).
Rerun timing-sensitive suites once in isolation on the working branch before comparing them with the base commit.
