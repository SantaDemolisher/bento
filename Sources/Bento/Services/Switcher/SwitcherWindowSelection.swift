// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit

/// Narrows the remembered windows to the ones a session shows.
enum SwitcherWindowSelection {
    /// The display a session is limited to. Windows belong to the display
    /// containing most of their frame.
    struct DisplayScope: Sendable {
        let bounds: [CGRect]
        let targetIndex: Int

        func contains(_ item: SwitcherItem) -> Bool {
            !item.isAppEntry
                && SwitcherSupport.displayIndex(showingMostOf: item.frame, displayBounds: bounds) == targetIndex
        }
    }

    /// Hard cap to keep the switcher readable and captures cheap.
    static let maximumCount = 48

    static func contains(_ selected: SwitcherItem, in current: [SwitcherItem]) -> Bool {
        current.contains { $0.id == selected.id || (selected.isAppEntry && $0.pid == selected.pid) }
    }

    static func excludesFrontmostApp(pid: pid_t, regularBundleIdentifier: String?,
                                     remembered: WindowEnumerator.WindowList) -> Bool {
        let rules = SwitcherPreferences.current.appRules
        guard !rules.isEmpty else { return false }
        // A regular app identifies itself even before its first window arrives.
        let bundleIdentifier = regularBundleIdentifier ?? remembered.items.first {
            $0.windowOwnerPID == pid || $0.pid == pid
        }.flatMap { remembered.bundleIdentifiers[$0.pid] }
        return bundleIdentifier.map { rules[$0] == .hidden } ?? false
    }

    static func select(remembered: WindowEnumerator.WindowList, scope: SwitcherSessionScope, frontmostPID: pid_t,
                       focusedWindowID: CGWindowID?, displayScope: DisplayScope?) -> WindowEnumerator.WindowList {
        let preferences = SwitcherPreferences.current
        let rules = preferences.appRules
        let windowless = preferences.windowlessApps
        let currentSpaceOnly = preferences.currentSpaceOnly
        let showsFullscreen = preferences.showsFullscreenWindows
        let pidsWithWindows = Set(remembered.items.filter { !$0.isAppEntry }.map(\.pid))
        let listed = remembered.items.filter { item in
            let bundleIdentifier = remembered.bundleIdentifiers[item.pid]
            let rule = bundleIdentifier.flatMap { rules[$0] }
            if rule == .hidden { return false }
            guard let windowID = item.windowID else {
                return !pidsWithWindows.contains(item.pid) && rule != .windowsOnly
                    && (rule == .showWithoutWindows || windowless.lists(bundleIdentifier))
            }
            // Native fullscreen creates a separate Space, so the current
            // desktop still offers those windows.
            return !currentSpaceOnly || !item.isOnHiddenSpace
                || (showsFullscreen && remembered.nativeFullscreenWindowIDs.contains(windowID))
        }
        let session = SwitcherSupport.windowsForSession(listed, scope: scope, frontmostPID: frontmostPID)
        var list = arrange(session, frontToBack: session.compactMap(\.windowID), scope: scope,
                           groupByApp: scope == .allApps && preferences.mergesWindowsByApp,
                           displayScope: displayScope) { items in
            SwitcherSupport.sessionSourceItem(frontmostPID: frontmostPID, focusedWindowID: focusedWindowID,
                                              items: items)
        }
        list.activationSnapshot = remembered.activationSnapshot
        return list
    }

    /// Orders and caps a list the way the settings ask for, with the window
    /// the session starts from in front.
    static func arrange(_ windows: [SwitcherItem], frontToBack: [CGWindowID], scope: SwitcherSessionScope? = nil,
                        groupByApp: Bool = false, displayScope: DisplayScope? = nil,
                        source resolveSource: ([SwitcherItem]) -> SwitcherItem? = { _ in nil })
        -> WindowEnumerator.WindowList {
        let preferences = SwitcherPreferences.current
        let currentSpaceOnly = preferences.currentSpaceOnly
        let placement = preferences.minimizedPlacement
        let hiddenAsMinimized = preferences.treatsHiddenAppsLikeMinimized
        func isSetAside(_ item: SwitcherItem) -> Bool {
            placement != .normal && item.isMinimizedForPlacement(treatHiddenAppsLikeMinimized: hiddenAsMinimized)
        }
        let showsFullscreen = preferences.showsFullscreenWindows
        let filtered = windows.filter { item in
            (showsFullscreen || !item.isFullscreen) && !(placement == .hidden && isSetAside(item))
        }
        let scoped = displayScope.map { filtered.filter($0.contains) } ?? filtered
        // Each part keeps its own order, with the set-aside windows last.
        let parts = [scoped.filter { !isSetAside($0) }, scoped.filter(isSetAside)].map {
            WindowEnumerator.orderByUse($0, frontToBack: frontToBack)
        }
        var entries = parts.flatMap { part in
            groupByApp ? SwitcherSupport.groupWindowsByApp(part, prefersCurrentSpace: currentSpaceOnly) : part
        }
        // The grouped simple row still needs every backing window for its title
        // chips and window shortcut, while its visible app cap remains grouped.
        let backing = groupByApp && preferences.simpleMode ? Array(parts.joined()) : []
        func expanded(_ entries: [SwitcherItem]) -> [SwitcherItem] {
            backing.isEmpty ? entries
                : SwitcherSupport.expandGroupedWindows(orderedWindows: backing, representatives: entries)
        }
        let sourceItems = displayScope == nil ? expanded(entries)
            : WindowEnumerator.orderByUse(filtered, frontToBack: frontToBack)
        // Focus observation runs independently of the use history.
        let source = entries.isEmpty ? nil : resolveSource(sourceItems)
        entries = SwitcherSupport.orderedForSession(entries, currentID: source?.id)
        if entries.count > maximumCount {
            // One entry per app first, then the remaining slots: an app with
            // many windows must never push another app off the list entirely
            // (issue #172). A session with one app spends every slot on it.
            var kept = scope == .frontmostApp ? Array(entries.prefix(maximumCount))
                : SwitcherSupport.visibleSelectionIndices(appPIDs: entries.map(\.pid), limit: maximumCount).map {
                    entries[$0]
                }
            // Asking for the desktop app alone names one entry, so that entry must
            // not vanish just because the list happens to be full.
            if preferences.windowlessApps == .finder, !kept.contains(where: \.isAppEntry),
               let desktop = entries.first(where: \.isAppEntry) {
                kept.append(desktop)
            }
            entries = kept
        }
        return .init(items: expanded(entries), sourceItems: sourceItems)
    }
}
