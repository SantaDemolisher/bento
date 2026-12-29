# Contributing to Bento

Bento aims to stay small, native and readable. It is built on Vorssaint, so much of the code comes from there. Contributions are accepted
under GPL-3.0-or-later unless stated otherwise.

## Getting started

You need macOS 14 or newer, Apple Silicon and the Xcode Command Line Tools.
The project builds with `build.sh`, without an Xcode project or external package
dependencies. `Package.swift` supports editor indexing; it does not assemble or
sign the app bundle.

```sh
git clone https://github.com/SantaDemolisher/bento.git
cd bento
./build.sh --dev
./build/BentoDeveloper --selftest
./build.sh --test
```

To install and launch the separate Developer app, use `./build.sh --dev --install`.
It has its own preferences and permissions and does not replace the official app.
A plain `./build.sh` builds the optimized variant used by CI; its health check is
`./build/Bento --selftest`.

### Stable signing

Developer and install builds automatically try to create a stable local signing
identity when none is available. You can also run `./Tools/setup-signing.sh`.
Keep that identity across rebuilds: ad-hoc signatures change with the binary and
can invalidate macOS permission grants. Check the build output for signing
failures. For stale grants, see [troubleshooting](docs/TROUBLESHOOTING.md#resetting-permissions).

Official releases use Developer ID signing and notarization through the protected
release workflow. Local signing does not produce an official release.

## Scope and implementation

Before a substantial feature, search existing issues and PRs and discuss the
direction in an issue. Explain the user need, required permissions, dependencies
and ongoing maintenance. Prefer existing macOS capabilities and repository code
over a new subsystem. Keep each PR focused on one independently useful change.

- App lifecycle lives in `Sources/Bento/App`, shared catalogs and preferences
  in `Core`, behavior in `Services`, views in `UI`, and diagnostics in `Support`.
  Keep reusable decisions outside views where they can be tested.
- Check other callers and the upgrade path when fixing shared behavior.
- New features belong in the feature catalog, with availability and permission
  checks on every entry point. Optional background work should stop when disabled.
- User preferences must participate in settings backup. Machine-specific state
  and private content need an explicit exclusion.
- Update every locale in `AppLanguage.allCases`, including feature-specific
  string catalogs. A new language also needs its locale registration, localized
  permission prompts where applicable, and coverage tests.
- New source files retain the project's SPDX license and copyright headers.

Sensor changes should include a dump from `./build/Bento --sensors` and the
Mac model. Selection logic lives in `TemperatureSensorSelector` and `SystemMonitor`.

### Adding a Home routine step

1. Append a case to `HomeRoutine.Action` in
   `Sources/Bento/Services/Home/HomeRoutine.swift`, after the existing ones,
   and give it a `title`. Never rename or reorder existing cases: their raw values
   are stored in saved routines. A step that drives one specific accessory returns
   it from `device`, so the editor offers it only when that accessory is connected
   (`HomeDevicePresence`, filled in by `HomeRoutineService.refreshDevices`).
2. Extra settings go in `HomeRoutine.Step` as optional properties, so routines
   saved earlier still decode; set editor defaults in `Step.new(_:)`.
3. Run the step in `HomeRoutineService.perform(_:)`. Keep it cancellable and
   bounded in time (`runBounded` for child processes) and throw an error with a
   short message on failure. Pure logic such as request building belongs in
   `Services/Home/HomeAutomation.swift`, which the tests compile.
4. Add its fields and a one-line caption in `HomeRoutineEditor.actionRow` in
   `Sources/Bento/UI/Settings/HomeRoutineSettings.swift`, a snapshot entry in
   `Support/Snapshots/Snapshots+home.swift`, and tests in
   `Tests/HomeWorkstreamTests.swift`.

## Validation

Documentation-only changes need a diff and link check. For code changes, run the
relevant tests; `./build.sh --list-tests` lists suites and
`./build.sh --test-suite=NAME` selects one. Behavior tests should fail without the
fix and preserve legitimate use, rather than pinning private implementation text.
`Tools/plant_bugs.py SUITE FILE...` breaks a file in many small ways and lists what no
check noticed.

The test executable compiles a selected set of sources, so passing tests does not
prove the app builds. Build the app and run its selftest for runtime, UI or bundled
resource changes. CI also checks the optimized build, selftest, tests and packaging.
Builds should finish without warnings.

For behavior involving windows, permissions or hardware, describe what you actually
verified and on which Mac and macOS version. Include display, Spaces or language
details when relevant, and state what remains untested. Compilation and static
inspection alone do not demonstrate an interaction on a real Mac.

## Pull requests

Explain the behavior before and after, the scope and validation. Use
`type(scope): lowercase imperative phrase` for the title and reuse an existing
scope where possible. Open unfinished work as a draft and name what is missing.
The [template](.github/PULL_REQUEST_TEMPLATE.md) is a prompt, not a form.

Leave version bumps and `CHANGELOG.md` to the maintainer. Describe the user-visible
effect in the PR so it can become a release note with your credit.

When an issue exists, include one reference per line:

```text
Refs #123
Refs #456
```

Avoid `Closes` or `Fixes`: those close the issue at merge, before users receive
the fix. The fix-status workflow tracks the reference, notifies the reporter when
a stable release carries the fix, and can close the issue after two weeks without
a response. If the PR addresses only part of an issue, say exactly which part.

For agent-assisted work, see [contributing with an agent](docs/AI-CONTRIBUTIONS.md).
Bug reports and feature requests use the [issue forms](https://github.com/SantaDemolisher/bento/issues/new/choose).
Report vulnerabilities through [private security reporting](SECURITY.md).

## Releases (maintainers)

Integrating into `main`, pushing a branch and opening a PR do not publish a release.
Publication requires an explicit release decision, including beta or stable.

Before sending a version tag, validate the final commit on `main`, confirm its
verified signature, and match `Resources/Info.plist` and the release notes to the
chosen version. Use a signed tag such as `vX.Y.Z-beta.N` or `vX.Y.Z`.
Sending the tag starts [the release workflow](.github/workflows/release.yml).

The protected `release-signing` environment holds the signing and notarization
credentials. The workflow builds, signs and notarizes the app and DMG, then
publishes an immutable release. Confirm publication succeeded; a pushed tag alone
is not a published version. Beta releases remain prereleases and do not replace
the latest stable release or its Homebrew cask. Do not move published tags or
replace published artifacts.
