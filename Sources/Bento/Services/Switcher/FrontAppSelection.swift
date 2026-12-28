// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit

/// A front-app shortcut reads its own candidates and z-order, because the app
/// can focus a new window before the shared inventory catches up. The list is
/// empty when the evidence disagrees, so the caller can read once more.
struct FrontAppSelection {
    var list = WindowEnumerator.WindowList()
    var focusedWindowID: CGWindowID?
    /// Whether focus observed since the read still agrees with it.
    var focusStillCurrent: () -> Bool = { false }

    static func read(
        snapshot: WindowEnumerator.Snapshot, frontmostPID: pid_t, displayScope: SwitcherWindowSelection.DisplayScope?,
        knownWindowIDs: Set<CGWindowID>, isRetry: Bool = false,
        confirmsFocusBehindFront: (CGWindowID, CGWindowID) -> Bool = { _, _ in false },
        isCancelled: @escaping () -> Bool
    ) -> FrontAppSelection {
        let undecided = FrontAppSelection()
        guard !isCancelled() else { return undecided }
        let appPID = snapshot.appPID(forWindowOwner: frontmostPID) ?? frontmostPID
        let tracker = WindowUseTracker.shared
        let observed = tracker.frontAppFocus(for: frontmostPID, appPID: appPID)
        let captured = WindowEnumerator.rememberSwitcherWindows(
            snapshot: snapshot, filterPID: appPID, forFrontAppSession: true, isCancelled: isCancelled)
        guard !isCancelled() else { return undecided }
        let windows = captured.items.filter { $0.pid == appPID && $0.windowID != nil }
        let capturedIDs = Set(windows.compactMap(\.windowID))
        let rejectedIDs = captured.rejectedWindowIDs.subtracting(capturedIDs)
        func eligible(_ id: CGWindowID?) -> CGWindowID? { id.flatMap { rejectedIDs.contains($0) ? nil : $0 } }
        let visible = windows.filter { $0.isOnScreen && !$0.isMinimized }
        let visibleIDs = Set(visible.compactMap(\.windowID))
        let stack = windowStack(appPID: appPID, snapshot: snapshot, captured: captured)
        let top = stack.first
        // The candidate capture can predate the new window while AX still names its predecessor.
        if let top, !visibleIDs.contains(top) { return undecided }

        // MARK: The window the session starts from

        let axFocus = snapshot.accessibilityGranted ? WindowActivator.focusedWindowID(for: frontmostPID) : nil
        let ax = eligible(axFocus)
        let inspectorFocused = axFocus != nil && ax == nil
        let hint = eligible(observed.windowID)
        let observedDocument = eligible(observed.latest?.windowID)
        // On an immediate repeat, AX and z-order can be at different stages of our own switch.
        let laggingSwitch = observed.recentSwitch.flatMap { last in
            let pair: Set = [last.windowID, last.previousWindowID]
            let reports = Set([ax, top].compactMap { $0 })
            return pair.isSubset(of: visibleIDs) && reports.contains(last.previousWindowID)
                && reports.isSubset(of: pair) ? last : nil
        }
        if laggingSwitch == nil, let top {
            if let ax, ax != top {
                // A hover can focus a document without raising it.
                guard visibleIDs.contains(ax), knownWindowIDs.isSuperset(of: [ax, top]), hint == nil || hint == ax,
                      confirmsFocusBehindFront(ax, top) else { return undecided }
            }
            // A window can be ordered to the front without taking keyboard focus.
            if axFocus == nil, let hint, visibleIDs.contains(hint), top != hint { return undecided }
        }
        // Even matching old history and z-order can describe an inventory that missed a new AX window.
        if let reported = ax ?? observedDocument, !capturedIDs.contains(reported) { return undecided }
        if let hint, !visibleIDs.contains(hint), stack.contains(hint) { return undecided }
        // An inspector can hold keyboard focus above the document the user is looking at.
        let reportedSource = laggingSwitch?.windowID ?? ax ?? top ?? (inspectorFocused ? visible.first?.windowID : hint)
        let source = visible.first { $0.windowID == reportedSource }
        // A background scan can prune the latest observation before this shortcut starts.
        if observed.windowID == nil, let last = observedDocument, last != reportedSource,
           !((inspectorFocused || visible.isEmpty) && capturedIDs.contains(last)) { return undecided }
        guard !isCancelled(), source != nil || visible.isEmpty else { return undecided }

        let sourceID = source?.windowID
        var list = SwitcherWindowSelection.select(remembered: captured, scope: .frontmostApp, frontmostPID: appPID,
                                                  focusedWindowID: sourceID, displayScope: displayScope)
        if source == nil {
            // A parked or minimized window can remain a destination without becoming an invented source.
            list.sourceItems = []
        } else if let source, !list.sourceItems.contains(where: { $0.windowID == sourceID }) {
            list.sourceItems.insert(source, at: 0)
        }
        list.capturedVisibleSpaces = captured.capturedVisibleSpaces

        // MARK: The window the user came from

        var previousCandidates: Set<CGWindowID> = []
        var predecessor: CGWindowID?
        if let source, let sourceID, !list.items.isEmpty {
            let preferences = SwitcherPreferences.current
            let setsAside = preferences.minimizedPlacement == .end
            let hiddenAsMinimized = preferences.treatsHiddenAppsLikeMinimized
            let destinations = list.sourceItems.filter {
                $0.windowID != nil && $0.windowID != sourceID && displayScope?.contains($0) != false
            }
            let primary = destinations.filter {
                !setsAside || !$0.isMinimizedForPlacement(treatHiddenAppsLikeMinimized: hiddenAsMinimized)
            }
            let choices = primary.isEmpty ? destinations : primary
            previousCandidates = Set(choices.compactMap(\.windowID))
            if let last = observed.latest, last.windowID == sourceID || (inspectorFocused && last.windowID == axFocus) {
                predecessor = eligible(last.previousWindowID)
            }
            // A missing predecessor may appear on the second read. A listed but ineligible one is already ruled out.
            var previousID = predecessor.flatMap { id in
                previousCandidates.contains(id) || !capturedIDs.contains(id) ? id : nil
            } ?? observed.observedWindows.first(where: previousCandidates.contains)
            if previousID == nil, top == sourceID,
               let next = stack.dropFirst().first(where: {
                    !visibleIDs.contains($0) || previousCandidates.contains($0)
                }) {
                previousID = next
                if knownWindowIDs.contains(sourceID), !knownWindowIDs.contains(next) {
                    // A new background window need not displace the already known previous window.
                    previousID = tracker.windows.first(where: previousCandidates.intersection(knownWindowIDs).contains)
                        ?? next
                }
            }
            if let previousID, let previous = choices.first(where: { $0.windowID == previousID }) {
                // The ordinary MRU cap may have omitted this previously unknown window.
                if !list.items.contains(where: { $0.id == previous.id }) {
                    list.items[list.items.count - 1] = previous
                }
                for id in [previous.id, source.id] {
                    list.items = SwitcherSupport.orderedForSession(list.items, currentID: id)
                }
            } else if previousID != nil {
                // With the source confirmed, keep the ordinary session order among surviving destinations.
                guard isRetry, !choices.isEmpty else { return undecided }
            }
        }

        let expectedPrevious = list.items.first { $0.windowID != sourceID }?.windowID
        return FrontAppSelection(list: list, focusedWindowID: sourceID) { [previousCandidates, predecessor] in
            // A different app taking focus clears this app's hint (#4393).
            let latest = tracker.frontAppFocus(for: frontmostPID, appPID: appPID)
            guard let change = latest.latest, change.confirmation != observed.latest?.confirmation else { return true }
            let focus = eligible(change.windowID)
            if let focus, focus != sourceID { return false }
            if let previous = eligible(change.previousWindowID) {
                if !capturedIDs.contains(previous) {
                    return isRetry && previous == predecessor && change.windowID == observed.latest?.windowID
                }
                // A different document can take focus before the inspector.
                if focus == nil, previous != sourceID { return false }
                if focus != nil, previousCandidates.contains(previous) { return previous == expectedPrevious }
            }
            let latestPrevious = latest.observedWindows.first(where: previousCandidates.contains)
            return latestPrevious == nil || latestPrevious == expectedPrevious
        }
    }

    /// Keep the real app's on-screen stack, including a plausible new surface absent from the
    /// candidate capture. A foreign owner's window or an overlay cannot invalidate this request.
    private static func windowStack(appPID: pid_t, snapshot: WindowEnumerator.Snapshot,
                                    captured: WindowEnumerator.WindowList) -> [CGWindowID] {
        let appItems = captured.items.filter { $0.pid == appPID }
        let candidateIDs = Set(appItems.compactMap(\.windowID))
        var owners = Dictionary(appItems.map { ($0.windowOwnerPID, true) }) { first, _ in first }
        owners[appPID] = true
        return WindowServerWindow.onScreen().compactMap { row in
            guard row.layer == 0, row.alpha != 0, let owner = row.ownerPID, let id = row.id else { return nil }
            let isCandidate = candidateIDs.contains(id)
            // AX can omit a new CG window while still describing its siblings.
            if !isCandidate, captured.rejectedWindowIDs.contains(id) { return nil }
            if owners[owner] == nil { owners[owner] = snapshot.appPID(forWindowOwner: owner) == appPID }
            guard owners[owner] == true else { return nil }
            if isCandidate { return id }
            guard let frame = row.frame, WindowEnumerator.frameIsSwitchable(frame),
                  !SpaceWindowBridge.isExcludedFromWindowCycle(id) else { return nil }
            return id
        }
    }
}
