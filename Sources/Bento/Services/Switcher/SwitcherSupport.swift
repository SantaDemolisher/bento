// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit

/// Which running apps earn an entry of their own when they have no window the
/// switcher can show.
enum SwitcherWindowlessApps: String, CaseIterable, Equatable {
    /// Windows only.
    case off
    /// The desktop app alone, which is always running and often has no window.
    case finder
    /// Every running app, the way the system switcher lists them.
    case all

    static let fallback = SwitcherWindowlessApps.finder

    /// Preferences are stored as plain strings, so an unknown or missing value
    /// resolves to the behavior the app shipped with instead of nothing.
    static func mode(storedValue: String?, takeOverSystemShortcuts: Bool) -> SwitcherWindowlessApps {
        takeOverSystemShortcuts ? .all : storedValue.flatMap(Self.init) ?? fallback
    }

    func lists(_ bundleIdentifier: String?) -> Bool {
        self == .all || (self == .finder && bundleIdentifier == Defaults.finderBundleIdentifier)
    }

    /// The value that carries the old on/off preference over unchanged: the
    /// desktop app kept its entry, anything else stayed windows only.
    static func migrated(showsWindowlessFinder: Bool) -> SwitcherWindowlessApps {
        showsWindowlessFinder ? .finder : .off
    }
}

/// Which display the switcher panel opens on.
enum SwitcherScreenPlacement: String, CaseIterable, Equatable {
    /// The screen under the mouse pointer.
    case pointer
    /// The screen with the menu bar, the primary display in Displays settings.
    case menuBar
    /// The screen showing the window that was in front when the session began.
    case activeWindow

    static let fallback = SwitcherScreenPlacement.pointer
}

/// A per-app override for the switcher's regular window and windowless-app
/// choices. Apps without an override keep following `SwitcherWindowlessApps`.
enum SwitcherAppRule: String, CaseIterable, Equatable {
    case showWithoutWindows
    case windowsOnly
    case hidden

    static func rules(storedValue: [String: Any]?) -> [String: SwitcherAppRule] {
        let rules = (storedValue ?? [:]).sorted { $0.key < $1.key }.compactMap { bundleID, rule in
            (rule as? String).flatMap(Self.init).map { (bundleID, $0) }
        }
        return trimmingKeys(rules)
    }

    static func storedValue(_ rules: [String: SwitcherAppRule]) -> [String: String] {
        trimmingKeys(rules.map { ($0.key, $0.value.rawValue) })
    }

    private static func trimmingKeys<Value>(_ pairs: [(String, Value)]) -> [String: Value] {
        let trimmed = pairs.map { ($0.0.trimmingCharacters(in: .whitespacesAndNewlines), $0.1) }
        return Dictionary(trimmed.filter { !$0.0.isEmpty }) { _, last in last }
    }
}

struct SwitcherAppGroup: Identifiable, Equatable {
    let pid: pid_t
    /// The window the icon row steps to.
    var representativeIndex: Int
    var windowCount = 1

    var id: pid_t { pid }
}

enum SwitcherSupport {
    // MARK: - Settings

    /// How long the shortcut must be held before the panel appears.
    static let defaultAppearanceDelayMilliseconds = 100
    static let appearanceDelayMillisecondsRange: ClosedRange<Int> = 0 ... 500

    static func sanitizedAppearanceDelay(milliseconds: Int) -> Int {
        min(max(milliseconds, appearanceDelayMillisecondsRange.lowerBound), appearanceDelayMillisecondsRange.upperBound)
    }

    /// The most items a switcher row may hold before wrapping.
    static let maxColumnsRange: ClosedRange<Int> = 2 ... 10

    /// Nil means Auto: as many as the screen fits, the behavior before the cap.
    static func sanitizedMaxColumns(_ value: Int) -> Int? {
        value > 0 ? min(max(value, maxColumnsRange.lowerBound), maxColumnsRange.upperBound) : nil
    }

    /// The simple switcher captures nothing, so it needs no permission.
    static func needsScreenRecording(switcherEnabled: Bool, simpleMode: Bool, dockPreviewEnabled: Bool) -> Bool {
        dockPreviewEnabled || (switcherEnabled && !simpleMode)
    }

    // MARK: - Titles

    /// How wide a window's name is in the font a card draws it in.
    static func titleWidth(_ title: String, fontSize: CGFloat = 13, weight: NSFont.Weight = .regular) -> CGFloat {
        guard !title.isEmpty else { return 0 }
        return (title as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: fontSize, weight: weight)]).width
    }

    static func titleOverflows(_ title: String, width: CGFloat, fontSize: CGFloat = 13,
                               weight: NSFont.Weight = .regular) -> Bool {
        width > 0 && titleWidth(title, fontSize: fontSize, weight: weight) > width
    }

    // MARK: - Recognizing apps

    /// Whether a process looks like a compatibility layer hosting a program
    /// built for another platform.
    static func isCompatibilityLayerApp(bundleIdentifier: String?, executablePath: String?,
                                        localizedName: String?) -> Bool {
        guard bundleIdentifier == nil else { return false }
        if let executablePath, !executablePath.isEmpty {
            let components = executablePath.split(separator: "/")
            return components.last?.hasPrefix("wine") == true || components.contains { $0.hasPrefix("winetemp-") }
        }
        return localizedName?.hasPrefix("wine") == true
    }

    /// Some professional media apps expose their main surface as a floating or
    /// undescribed Accessibility window instead of a standard macOS window.
    static func isSupportedMediaFloatingWindow(bundleIdentifier: String?, subrole: String?) -> Bool {
        guard subrole == "AXFloatingWindow" || subrole == "AXUnknown",
              let identifier = bundleIdentifier?.lowercased() else { return false }
        return ["audition", "aftereffects", "premiere", "mediaencoder", "characteranimator"].contains {
            identifier.hasPrefix("com.adobe." + $0)
        }
    }

    // MARK: - Choosing a session's windows

    /// The regular app behind the process holding the keyboard.
    static func appPID(forFrontmost frontmostPID: pid_t, items: [SwitcherItem]) -> pid_t {
        items.first { $0.windowOwnerPID == frontmostPID }?.pid ?? frontmostPID
    }

    static func windowsForSession(_ items: [SwitcherItem], scope: SwitcherSessionScope,
                                  frontmostPID: pid_t) -> [SwitcherItem] {
        switch scope {
        case .allApps: return items
        case .allWindows: return items.filter { !$0.isAppEntry }
        case .frontmostApp:
            let appPID = appPID(forFrontmost: frontmostPID, items: items)
            return items.filter { $0.pid == appPID }
        }
    }

    /// Resolves the foreground surface a session is measured against: the
    /// window the user is looking at right now.
    static func sessionSourceItem(frontmostPID: pid_t, focusedWindowID: CGWindowID?,
                                  items: [SwitcherItem]) -> SwitcherItem? {
        let candidates = windowsForSession(items, scope: .frontmostApp, frontmostPID: frontmostPID)
        return candidates.first { $0.windowID != nil && $0.windowID == focusedWindowID }
            ?? candidates.first { $0.isOnScreen && !$0.isMinimized }
            ?? candidates.first(where: \.isAppEntry)
    }

    /// A focused-window Accessibility query is useful unless exactly one
    /// visible window already identifies the session source.
    static func needsFocusedWindowLookup(frontmostPID: pid_t, items: [SwitcherItem]) -> Bool {
        windowsForSession(items, scope: .frontmostApp, frontmostPID: frontmostPID).filter {
            $0.windowID != nil && $0.isOnScreen && !$0.isMinimized
        }.count != 1
    }

    /// Fresh focus can lead the independent use history.
    static func orderedForSession(_ items: [SwitcherItem], currentID: String?) -> [SwitcherItem] {
        guard let index = items.firstIndex(where: { $0.id == currentID }) else { return items }
        var ordered = items
        ordered.insert(ordered.remove(at: index), at: 0)
        return ordered
    }

    /// Expands only the app representatives that survived the grouped cap.
    static func expandGroupedWindows(orderedWindows: [SwitcherItem],
                                     representatives: [SwitcherItem]) -> [SwitcherItem] {
        let windowsByPID = Dictionary(grouping: orderedWindows, by: \.pid)
        return representatives.flatMap { representative in
            [representative] + (windowsByPID[representative.pid] ?? []).filter { $0.id != representative.id }
        }
    }

    /// Picks the entries that survive the visible cap, by index into `appPIDs`
    /// (the owning app of each entry, in the order the switcher will show them).
    static func visibleSelectionIndices(appPIDs: [pid_t], limit: Int) -> [Int] {
        // The window in front and the one before it lead the use order, and a
        // quick flick of the shortcut goes straight from the first to the
        // second. Then one entry per app, then whatever fits.
        var represented = Set(appPIDs.prefix(2))
        let firstOfApps = appPIDs.indices.dropFirst(2).filter { represented.insert(appPIDs[$0]).inserted }
        var chosen: Set<Int> = []
        for index in Array(appPIDs.indices.prefix(2)) + firstOfApps + Array(appPIDs.indices) where chosen.count < limit {
            chosen.insert(index)
        }
        return chosen.sorted()
    }

    /// The display showing most of a window, as an index into `displayBounds`.
    static func displayIndex(showingMostOf windowFrame: CGRect, displayBounds: [CGRect]) -> Int? {
        let areas = displayBounds.map { bounds -> CGFloat in
            let overlap = bounds.intersection(windowFrame)
            return overlap.isNull ? 0 : overlap.width * overlap.height
        }
        guard let largest = areas.max(), largest > 0 else { return nil }
        return areas.firstIndex(of: largest)
    }

    /// Collapses every window of an app into a single entry, so an app shows once
    /// in the switcher instead of once per window (or tab).
    /// Current-desktop mode keeps fullscreen windows from other desktops, so
    /// there a window here speaks for the app first.
    static func groupWindowsByApp(_ windows: [SwitcherItem], prefersCurrentSpace: Bool = false) -> [SwitcherItem] {
        var indexByPID: [pid_t: Int] = [:]
        var grouped: [SwitcherItem] = []
        for window in windows {
            guard let index = indexByPID[window.pid] else {
                indexByPID[window.pid] = grouped.count
                grouped.append(window)
                continue
            }
            let kept = grouped[index]
            let isBetter = prefersCurrentSpace && window.isOnHiddenSpace != kept.isOnHiddenSpace
                ? kept.isOnHiddenSpace
                : (window.isOnScreen && !kept.isOnScreen) || (window.isFullscreen && !kept.isFullscreen)
            if isBetter { grouped[index] = window }
        }
        return grouped
    }

    // MARK: - App groups

    /// The apps of the icon row. Current-desktop mode still lists fullscreen
    /// windows from other desktops, but steps to an app's window here.
    static func appGroups(items: [SwitcherItem], currentSpaceOnly: Bool = false) -> [SwitcherAppGroup] {
        var groups: [SwitcherAppGroup] = []
        var positions: [pid_t: Int] = [:]
        for (index, item) in items.enumerated() {
            guard let position = positions[item.pid] else {
                positions[item.pid] = groups.count
                groups.append(SwitcherAppGroup(pid: item.pid, representativeIndex: index))
                continue
            }
            groups[position].windowCount += 1
            if currentSpaceOnly, !item.isOnHiddenSpace, items[groups[position].representativeIndex].isOnHiddenSpace {
                groups[position].representativeIndex = index
            }
        }
        return groups
    }

    /// The apps that start a run with, or without, windows.
    static func windowlessAppDividerPIDs(items: [SwitcherItem]) -> Set<pid_t> {
        let groups = appGroups(items: items)
        let windowed = Set(items.filter { !$0.isAppEntry }.map(\.pid))
        return Set(zip(groups, groups.dropFirst()).filter {
            windowed.contains($0.pid) != windowed.contains($1.pid)
        }.map(\.1.pid))
    }

    // MARK: - Moving the selection

    /// Where a session starts: on the entry after the foreground one, or, when
    /// the foreground app has none listed, on the first entry of another app.
    static func initialSelectionPosition(pids: [pid_t], hasForegroundEntry: Bool, frontmostPID: pid_t?,
                                         reversed: Bool) -> Int {
        guard !pids.isEmpty else { return 0 }
        let last = pids.count - 1
        if hasForegroundEntry { return reversed ? last : min(1, last) }
        return reversed ? pids.lastIndex { $0 != frontmostPID } ?? last : pids.firstIndex { $0 != frontmostPID } ?? 0
    }

    /// ↑/↓ on a wrapped icon row steps a row of icons, not of windows: an app
    /// row lands on the target app's entry, its window here in current-desktop
    /// mode. Nil keeps the selection.
    static func iconRowSelectionIndex(after selectedIndex: Int, items: [SwitcherItem], windowRow: Bool, columns: Int,
                                      movingDown: Bool, currentSpaceOnly: Bool = false) -> Int? {
        guard items.indices.contains(selectedIndex) else { return nil }
        let icons = windowRow ? Array(items.indices)
            : appGroups(items: items, currentSpaceOnly: currentSpaceOnly).map(\.representativeIndex)
        guard let icon = windowRow ? selectedIndex : icons.firstIndex(where: { items[$0].pid == items[selectedIndex].pid })
        else { return nil }
        let target = SwitcherGrid.index(icon, of: icons.count, columns: columns, movingDown: movingDown)
        return target == icon ? nil : icons[target]
    }

    /// With wrapping off (key held on autorepeat, like the system switcher)
    /// the selection stops at either end instead of cycling around.
    static func nextAppSelectionIndex(items: [SwitcherItem], selectedIndex: Int, delta: Int, wrapping: Bool = true,
                                      currentSpaceOnly: Bool = false) -> Int {
        let groups = appGroups(items: items, currentSpaceOnly: currentSpaceOnly)
        guard items.indices.contains(selectedIndex),
              let current = groups.firstIndex(where: { $0.pid == items[selectedIndex].pid })
        else { return groups.first?.representativeIndex ?? 0 }
        let next = current + delta
        if groups.count == 1 || (!wrapping && !groups.indices.contains(next)) { return selectedIndex }
        return groups[(next + groups.count) % groups.count].representativeIndex
    }

    static func nextWindowSelectionIndexWithinApp(items: [SwitcherItem], selectedIndex: Int, delta: Int) -> Int {
        guard items.indices.contains(selectedIndex) else { return 0 }
        let siblings = items.indices.filter { items[$0].pid == items[selectedIndex].pid }
        guard let current = siblings.firstIndex(of: selectedIndex) else { return selectedIndex }
        return siblings[(current + delta + siblings.count) % siblings.count]
    }

    /// Where the highlight settles once the `gone` entries have left the list:
    /// on the entry that takes the selected one's place. Nil when none is left.
    static func selectionIndex(_ selectedIndex: Int, in itemIDs: [String], without gone: Set<String>) -> Int? {
        let remaining = itemIDs.filter { !gone.contains($0) }.count
        guard remaining > 0 else { return nil }
        let before = itemIDs.prefix(max(0, selectedIndex)).filter { !gone.contains($0) }.count
        return min(before, remaining - 1)
    }

    // MARK: - Search

    /// Every word of the query has to appear in the title or the app's name,
    /// whatever its case and accents.
    static func searchResults(_ items: [SwitcherItem], query: String) -> [SwitcherItem] {
        func normalized(_ text: String) -> String {
            text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        }
        let words = normalized(query).split(whereSeparator: \.isWhitespace)
        return items.filter { item in
            let haystack = normalized(item.title + " " + item.appName)
            return words.allSatisfy { haystack.contains($0) }
        }
    }
}
