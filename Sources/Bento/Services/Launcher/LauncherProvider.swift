// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit

/// A source of launcher rows that lives outside `CommandBarCatalog`: browser
/// tabs, bookmarks and history, contacts, calendar events, recent documents,
/// Raycast script commands. See `docs/LAUNCHER.md`.
///
/// The contract that keeps typing instant: `searchableEntries` is read on the
/// main thread on every keystroke and must come from memory. A provider does
/// its reading in `launcherWillOpen()`, off the main thread, and calls
/// `LauncherRegistry.shared.providerDidChange()` when new rows are ready.
protocol LauncherProvider: AnyObject {
    /// The kind of row this provider offers. Every row id starts with the
    /// source's `idPrefix`, which is how the source switch in Settings, the
    /// category chip and the ranking bias find them.
    var source: CommandBarSource { get }
    /// Rows ranked with everything else in the root search.
    var searchableEntries: [CommandBarEntry] { get }
    /// True when the rows only join a search of at least this many letters.
    /// History is deep and noisy, so it waits for a real word.
    var minimumQueryLength: Int { get }
    /// The bar is opening: refresh what is stale, in the background.
    func launcherWillOpen()
    /// The bar closed: drop whatever belongs to that one opening.
    func launcherDidClose()
    /// Whether this provider has anything worth a category chip right now.
    var hasContent: Bool { get }
}

extension LauncherProvider {
    var minimumQueryLength: Int { 0 }
    func launcherDidClose() {}
    var hasContent: Bool { !searchableEntries.isEmpty }
}

/// The one place providers and plain command builders are registered. Other
/// Bento features add rows either by appending to `CommandBarCatalog` under a
/// `// Bento: <ws>` comment (the original path, still supported) or by
/// calling `LauncherCommands.register` once at launch.
final class LauncherRegistry {
    static let shared = LauncherRegistry()

    private(set) var providers: [LauncherProvider] = []
    /// Set by the bar: re-index and re-rank when a provider's rows land.
    var onChange: (() -> Void)?
    private var changeQueued = false

    func register(_ provider: LauncherProvider) {
        guard !providers.contains(where: { $0 === provider }) else { return }
        providers.append(provider)
    }

    func provider(for source: CommandBarSource) -> LauncherProvider? {
        providers.first { $0.source == source }
    }

    func launcherWillOpen() {
        let disabled = CommandBarPreferences.disabledSources(
            from: UserDefaults.standard.string(forKey: DefaultsKey.commandBarDisabledSources) ?? "")
        providers.filter { CommandBarPreferences.isEnabled($0.source, disabled: disabled) }
            .forEach { $0.launcherWillOpen() }
    }

    func launcherDidClose() {
        providers.forEach { $0.launcherDidClose() }
    }

    /// Several providers land within a few milliseconds of each other on an
    /// opening; one re-index covers them all.
    func providerDidChange() {
        if !Thread.isMainThread {
            DispatchQueue.main.async { self.providerDidChange() }
            return
        }
        guard !changeQueued else { return }
        changeQueued = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { [weak self] in
            guard let self else { return }
            self.changeQueued = false
            self.onChange?()
        }
    }

    /// Every provider row, for the index the bar keeps for pins, names and
    /// shortcuts.
    var allEntries: [CommandBarEntry] {
        providers.flatMap(\.searchableEntries)
    }

    /// The lists a typed query ranks, minus providers whose minimum length it
    /// has not reached. Kept apart, so a keystroke never copies their rows.
    func searchEntries(queryLength: Int, isEnabled: (CommandBarSource) -> Bool)
        -> [(provider: LauncherProvider, entries: [CommandBarEntry])] {
        providers
            .filter { queryLength >= $0.minimumQueryLength && isEnabled($0.source) }
            .map { ($0, $0.searchableEntries) }
    }
}

/// The simple way for any Bento feature to put commands in the launcher
/// without editing `CommandBarCatalog`: register a builder once at launch.
/// The builder runs every time the bar opens, so titles and states are
/// always current, and it should return quickly.
///
///     LauncherCommands.register(id: "power") {
///         [CommandBarEntry(id: "action.power.chargeLimit", title: "Set Charge Limit",
///                          subtitle: "Power", icon: .symbol("battery.75"),
///                          run: { _ in PowerService.shared.showLimit() })]
///     }
///
/// Row ids without a known source prefix are Bento actions: they show in the
/// Actions category, can be pinned, named and given a global shortcut.
enum LauncherCommands {
    private static var builders: [(id: String, build: () -> [CommandBarEntry])] = []

    static func register(id: String, _ build: @escaping () -> [CommandBarEntry]) {
        builders.removeAll { $0.id == id }
        builders.append((id, build))
    }

    static func unregister(id: String) {
        builders.removeAll { $0.id == id }
    }

    static func entries() -> [CommandBarEntry] {
        builders.flatMap { $0.build() }
    }
}
