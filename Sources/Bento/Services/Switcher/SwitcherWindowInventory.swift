// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit

/// Keeps the list of switchable windows ready while the switcher is on, so a
/// shortcut never waits for a scan. One instance covers one start to stop.
final class SwitcherWindowInventory {
    /// Group selection can finish before the source app's announced windows arrive.
    final class GroupedSource {
        let request: WindowFocusHistory.Request
        let representative: SwitcherItem
        fileprivate(set) var confirmed: SwitcherItem?
        fileprivate(set) var observedWindowID: CGWindowID?
        fileprivate var discoveries: [UUID: CGWindowID]
        /// Whether an announced window may still turn out to be the source.
        var awaitsDiscovery: Bool { !discoveries.isEmpty }
        var pendingRequest: WindowFocusHistory.Request? {
            awaitsDiscovery || observedWindowID != nil ? request : nil
        }

        fileprivate init(representative: SwitcherItem, frontmostPID: pid_t, discoveries: [UUID: CGWindowID]) {
            request = .init(pid: representative.pid, focusPID: frontmostPID)
            self.representative = representative
            self.discoveries = discoveries
        }

        fileprivate func confirm(in items: [SwitcherItem], axFocus: CGWindowID?, tickets: Set<UUID>) {
            let discoveredFocus = axFocus.flatMap { id in tickets.contains { discoveries[$0] == id } ? id : nil }
            for id in [observedWindowID, discoveredFocus].compactMap({ $0 }) {
                guard let focus = items.first(where: {
                    $0.windowID == id && $0.pid == request.pid && $0.isOnScreen && !$0.isMinimized
                }), let previous = representative.windowID else { continue }
                WindowUseTracker.shared.confirmSwitchSource(id, replacing: previous, for: request)
                confirmed = focus
                observedWindowID = nil
                discoveries = [:]
                return
            }
        }
    }

    enum Removal: Hashable {
        case window(CGWindowID)
        case process(pid_t)

        func removes(_ item: SwitcherItem) -> Bool {
            switch self {
            case .window(let id): return item.windowID == id
            case .process(let exited): return item.pid == exited || item.windowOwnerPID == exited
            }
        }
    }

    private struct EmptySelectionRefresh: Equatable {
        let generation: UInt64
        let isFollowup: Bool
        var discoveries: Set<CGWindowID>
        var completed = false
    }

    private struct FocusProbe: Equatable {
        let frontmostPID: pid_t
        let confirmation: UUID
        let spaceRevision: Int
    }

    var onReady: (([SwitcherItem]) -> Void)?
    var onRemoval: ((Removal) -> Void)?
    private(set) var isReady = false
    private(set) var remembered = WindowEnumerator.WindowList()

    private var visibleSpaces: Set<UInt64>?
    private(set) var spaceRevision = 0

    // Scans.
    private var needsFullRefresh = true
    private var pendingPIDs: Set<pid_t> = []
    private var pendingRefresh: UUID?
    private var refreshInFlight = false
    private var emptySelectionRefresh: EmptySelectionRefresh?
    private var destroyedDuringRefresh: Set<CGWindowID> = []
    private var terminatedDuringRefresh: Set<pid_t> = []

    // Windows announced before any scan listed them.
    private var pendingWindowIDs: [CGWindowID: UUID] = [:]
    private var discoveriesForRefresh: [UUID: CGWindowID] = [:]
    private var unlistedFocus: (ticket: UUID, frontmostPID: pid_t, observation: UUID?)?
    private var lastFocusProbe: FocusProbe?
    private var groupedSources: [pid_t: GroupedSource] = [:]
    private var discoveryWait: (tickets: Set<UUID>, isPending: () -> Bool, resume: () -> Void)?

    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var fallbackTimer: Timer?
    private var listens = false
    private var observesWindowEvents = false
    private let titles = SwitcherWindowTitles()
    private let lock = NSLock()
    private var isStopped = false

    // MARK: - Lifecycle

    /// `events` stands in for the system's announcements in tests.
    func start(events: Bool = true) {
        titles.onChange = { [weak self] pid in self?.invalidate(pid: pid) }
        _ = visibleSpacesChanged(notified: false)
        listens = events
        if events {
            observesWindowEvents = SwitcherWindowEvents.shared.start { [weak self] event in self?.receive(event) }
            setFallbackPolling(!observesWindowEvents)
            observeWorkspace()
            observeScreens()
        }
        refresh()
    }

    func stop() {
        lock.withLock { isStopped = true }
        setFallbackPolling(false)
        for (center, observer) in observers { center.removeObserver(observer) }
        SwitcherWindowEvents.shared.stop()
        titles.stop()
        onReady = nil
        onRemoval = nil
    }

    private var hasStopped: Bool { lock.withLock { isStopped } }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name,
                         _ handler: @escaping (Notification) -> Void) {
        observers.append((center, center.addObserver(forName: name, object: nil, queue: .main, using: handler)))
    }

    private func observeWorkspace() {
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
                     NSWorkspace.didActivateApplicationNotification, NSWorkspace.didHideApplicationNotification,
                     NSWorkspace.didUnhideApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification,
                     NSWorkspace.didWakeNotification] {
            observe(NSWorkspace.shared.notificationCenter, name) { [weak self] note in
                guard let self else { return }
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                switch (name, app?.processIdentifier) {
                case (NSWorkspace.didTerminateApplicationNotification, let pid?): appTerminated(pid)
                case (NSWorkspace.didActivateApplicationNotification, let pid?): appActivated(pid)
                case (NSWorkspace.activeSpaceDidChangeNotification, nil): checkSpaces(notified: true)
                case (_, let pid): invalidate(pid: pid)
                }
            }
        }
    }

    func observeScreens(in center: NotificationCenter = .default) {
        observe(center, NSApplication.didChangeScreenParametersNotification) { [weak self] _ in self?.invalidate() }
        // Displays can share a Space, and receive(_:) ignores WindowServer moves for our own windows.
        observe(center, NSWindow.didChangeScreenNotification) { [weak self] note in
            if let window = note.object as? NSWindow { self?.ownWindowChangedScreen(window) }
        }
    }

    private func ownWindowChangedScreen(_ window: NSWindow) {
        guard window.level == .normal, WindowEnumerator.ownWindowID(for: window) != nil else { return }
        invalidate(pid: WindowActivator.ownPID)
    }

    private func setFallbackPolling(_ needed: Bool) {
        if !needed {
            fallbackTimer?.invalidate()
            fallbackTimer = nil
        } else if fallbackTimer == nil {
            fallbackTimer = .scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.invalidate() }
        }
    }

    // MARK: - Selections

    var knownWindowIDs: Set<CGWindowID> { Set(remembered.items.compactMap(\.windowID)) }

    func selection(for generation: UInt64, scope: SwitcherSessionScope, frontmostPID: pid_t,
                   displayScope: SwitcherWindowSelection.DisplayScope?, confirmedFocus: CGWindowID? = nil)
        -> (list: WindowEnumerator.WindowList, focusedWindowID: CGWindowID?)? {
        // An older scan may publish while this shortcut's confirmation is queued.
        if let request = emptySelectionRefresh, request.generation == generation, !request.completed { return nil }
        let appPID = SwitcherSupport.appPID(forFrontmost: frontmostPID, items: remembered.items)
        let focused = confirmedFocus ?? WindowUseTracker.shared.windows.first { id in
            remembered.items.contains { $0.windowID == id && $0.pid == appPID && $0.isOnScreen && !$0.isMinimized }
        }
        let list = SwitcherWindowSelection.select(remembered: remembered, scope: scope, frontmostPID: frontmostPID,
                                                  focusedWindowID: focused, displayScope: displayScope)
        if list.items.isEmpty, !confirmedEmptySelection(for: generation) { return nil }
        emptySelectionRefresh = nil
        if AccessibilityPort.current.isGranted() { titles.refreshUnobserved(in: list.items) }
        return (list, focused)
    }

    private func confirmedEmptySelection(for generation: UInt64) -> Bool {
        let isFollowup = emptySelectionRefresh?.generation == generation
        // If a window event overtook the scan, include the work already known
        // at its return. Later background traffic cannot prolong this request.
        if isFollowup, emptySelectionRefresh?.isFollowup == true
            || (pendingWindowIDs.isEmpty && pendingPIDs.isEmpty && !needsFullRefresh) { return true }
        // The shortcut can beat even the notification that introduces a new window.
        let discoveries = isFollowup ? Set(pendingWindowIDs.keys) : []
        emptySelectionRefresh = .init(generation: generation, isFollowup: isFollowup, discoveries: discoveries)
        if discoveries.isEmpty { invalidate() }
        return false
    }

    func groupedSource(frontmostPID: pid_t, representative: SwitcherItem) -> GroupedSource? {
        guard let fallback = representative.windowID else { return nil }
        let tracker = WindowUseTracker.shared
        guard hasDiscoveries || tracker.windows.first != fallback else { return nil }
        let discoveries = discoveriesForRefresh.merging(pendingWindowIDs.map { ($1, $0) }) { _, pending in pending }
        let focus = tracker.frontAppFocus(for: frontmostPID, appPID: representative.pid)
        let source = GroupedSource(representative: representative, frontmostPID: frontmostPID, discoveries: discoveries)
        if let unlistedFocus, unlistedFocus.frontmostPID == frontmostPID,
           focus.latest?.confirmation == unlistedFocus.observation {
            source.observedWindowID = discoveries[unlistedFocus.ticket]
        } else if let observed = focus.latest, observed.wasObserved, observed.windowID != fallback,
                  focus.windowID == observed.windowID || discoveries.values.contains(observed.windowID) {
            // An unrelated discovery can still be pending when AX has already observed the source.
            source.observedWindowID = observed.windowID
        }
        guard source.pendingRequest != nil else { return nil }
        // onReady can open the session inside the scan that first lists the source.
        source.confirm(in: remembered.items, axFocus: remembered.focusedWindowIDsByOwner[frontmostPID],
                       tickets: Set(discoveriesForRefresh.keys))
        if source.pendingRequest != nil { groupedSources[frontmostPID] = source }
        return source
    }

    /// The shortcut can precede the workspace notification for its new Space.
    func readyForSession(currentSpaceOnly: Bool) -> Bool {
        if currentSpaceOnly { checkSpaces(notified: false) }
        return isReady
    }

    // MARK: - Announced windows

    private var hasDiscoveries: Bool { !pendingWindowIDs.isEmpty || !discoveriesForRefresh.isEmpty }

    /// Wait only for discoveries known at the key press, including a window AX
    /// has already observed. Later notifications cannot extend this wait.
    func afterAnnouncedWindows(frontmostPID: pid_t, isPending: @escaping () -> Bool,
                               resume: @escaping (_ needsFocus: Bool) -> Void) -> Bool {
        // onReady will retry against the first snapshot if there is no discovery to wait for yet.
        guard isReady || hasDiscoveries else { return false }
        let appPID = remembered.items.first { $0.windowOwnerPID == frontmostPID || $0.pid == frontmostPID }?.pid
        let focus = WindowUseTracker.shared.frontAppFocus(for: frontmostPID, appPID: appPID)
        if let observed = focus.latest, observed.wasObserved, !knownWindowIDs.contains(observed.windowID),
           pendingWindowIDs[observed.windowID] == nil, !discoveriesForRefresh.values.contains(observed.windowID) {
            // An excluded inspector can remain focused across shortcut presses.
            let probe = FocusProbe(frontmostPID: frontmostPID, confirmation: observed.confirmation,
                                   spaceRevision: spaceRevision)
            if lastFocusProbe != probe {
                lastFocusProbe = probe
                discoveriesForRefresh[UUID()] = observed.windowID
                invalidate(pid: appPID)
            }
        }
        guard hasDiscoveries else { return false }
        let ids = Set(pendingWindowIDs.keys).union(discoveriesForRefresh.values)
        let tickets = Set(pendingWindowIDs.values).union(discoveriesForRefresh.keys)
        discoveryWait = (tickets, isPending, { [weak self] in
            guard let items = self?.remembered.items else { return }
            let pid = SwitcherSupport.appPID(forFrontmost: frontmostPID, items: items)
            let listsNewSource = items.contains {
                $0.pid == pid && $0.isOnScreen && !$0.isMinimized && $0.windowID.map(ids.contains) == true
            }
            resume(listsNewSource && SwitcherSupport.needsFocusedWindowLookup(frontmostPID: frontmostPID, items: items))
        })
        if pendingRefresh != nil { scheduleRefresh() }
        return true
    }

    private func finishDiscoveries(_ tickets: Set<UUID>) {
        if let focus = unlistedFocus, tickets.contains(focus.ticket) { unlistedFocus = nil }
        for source in groupedSources.values {
            source.discoveries = source.discoveries.filter { !tickets.contains($0.key) }
        }
        groupedSources = groupedSources.filter { $0.value.pendingRequest != nil }
        discoveryWait?.tickets.subtract(tickets)
        if let wait = discoveryWait, wait.tickets.isEmpty {
            discoveryWait = nil
            wait.resume()
        }
    }

    /// Finds out whether an announced window can be switched to at all.
    private func discover(_ windowID: CGWindowID) {
        guard !hasStopped, pendingWindowIDs[windowID] == nil else { return }
        let ticket = UUID()
        pendingWindowIDs[windowID] = ticket
        DesktopPort.current.run(.discovery) { [weak self] in
            guard let self, !hasStopped else { return }
            let desktop = DesktopPort.current
            let window = desktop.windowList(.optionIncludingWindow, windowID)?.first.map(WindowServerWindow.init)
            let isRegular = window?.ownerPID.flatMap(desktop.app)?.isRegular == true
            desktop.run(.main) { [weak self] in
                guard let self, !hasStopped else { return }
                pendingWindowIDs.removeValue(forKey: windowID)
                if emptySelectionRefresh?.discoveries.remove(windowID) != nil,
                   emptySelectionRefresh?.discoveries.isEmpty == true { invalidate() }
                guard window?.layer == 0, let owner = window?.ownerPID, owner != WindowActivator.ownPID else {
                    return finishDiscoveries([ticket])
                }
                discoveriesForRefresh[ticket] = windowID
                invalidate(pid: isRegular ? owner : nil)
            }
        }
    }

    // MARK: - Changes

    private func visibleSpacesChanged(notified: Bool) -> Bool {
        let now = SpaceWindowBridge.topology()?.visibleSpaces
        guard now != visibleSpaces || (notified && now == nil) else { return false }
        visibleSpaces = now
        spaceRevision += 1
        return true
    }

    func checkSpaces(notified: Bool) {
        guard !hasStopped, visibleSpacesChanged(notified: notified) else { return }
        isReady = false
        needsFullRefresh = true
        refresh()
    }

    func invalidate(pid: pid_t? = nil) {
        guard !hasStopped else { return }
        if let pid {
            pendingPIDs.insert(remembered.items.first { $0.windowOwnerPID == pid }?.pid ?? pid)
        } else {
            needsFullRefresh = true
        }
        scheduleRefresh()
    }

    func receive(_ event: SwitcherWindowEvents.Event) {
        switch event {
        case .spacesChanged: checkSpaces(notified: true)
        case .membershipChanged: invalidate()
        case .changed(let id):
            guard !isOwn(id) else { return }
            if let item = item(id) { invalidate(pid: item.pid) } else { discover(id) }
        case .destroyed(let id):
            WindowUseTracker.shared.recordDestroyedWindow(id)
            for source in groupedSources.values where source.observedWindowID == id { source.observedWindowID = nil }
            onRemoval?(.window(id))
            guard !isOwn(id) else { return }
            let item = item(id)
            forget([id])
            if let item { invalidate(pid: item.pid) }
        case .focused(let id):
            guard !isOwn(id) else { return }
            unlistedFocus = nil
            let frontmost = DesktopPort.current.frontmostPID()
            if let item = item(id) {
                guard let frontmost, item.pid == frontmost || item.windowOwnerPID == frontmost else { return }
                WindowUseTracker.shared.recordObservedFocus(windowID: id, pid: frontmost)
            } else {
                discover(id)
                if let ticket = pendingWindowIDs[id], let frontmost {
                    let observation = WindowUseTracker.shared.frontAppFocus(for: frontmost).latest?.confirmation
                    unlistedFocus = (ticket, frontmost, observation)
                }
            }
        }
    }

    private func item(_ id: CGWindowID) -> SwitcherItem? { remembered.items.first { $0.windowID == id } }

    private func isOwn(_ id: CGWindowID) -> Bool { id != 0 && WindowActivator.ownWindow(id) != nil }

    /// Removes closed windows, also from a scan that may still list them.
    private func forget(_ ids: Set<CGWindowID>) {
        destroyedDuringRefresh.formUnion(ids)
        remembered.observedWindowIDs.subtract(ids)
        remembered.items.removeAll { $0.windowID.map(ids.contains) == true }
    }

    func appActivated(_ pid: pid_t) {
        unlistedFocus = nil
        groupedSources.removeValue(forKey: pid)
        invalidate(pid: pid)
    }

    func appTerminated(_ pid: pid_t) {
        groupedSources = groupedSources.filter { !$0.value.request.involves(pid) }
        onRemoval?(.process(pid))
        terminatedDuringRefresh.insert(pid)
        recordTerminatedWindows(of: pid, in: remembered)
        let removed = remembered.items.filter(Removal.process(pid).removes)
        remembered.items.removeAll(where: Removal.process(pid).removes)
        forget(Set(removed.compactMap(\.windowID)))
        for affected in Set(removed.map(\.pid)).union([pid]) { invalidate(pid: affected) }
    }

    private func recordTerminatedWindows(of pid: pid_t, in list: WindowEnumerator.WindowList) {
        // CG may already know the owner before AX lists its window. AX-only windows live in items.
        let ids = (list.activationSnapshot?.windowIDsByOwner[pid] ?? [])
            .union(list.items.filter { $0.windowOwnerPID == pid }.compactMap(\.windowID))
        for id in ids { WindowUseTracker.shared.recordDestroyedWindow(id) }
    }

    // MARK: - Scans

    private func scheduleRefresh() {
        guard !hasStopped, !refreshInFlight else { return }
        // A press waiting on this scan need not pay the background coalescing delay.
        if let wait = discoveryWait, wait.tickets.isDisjoint(with: pendingWindowIDs.values),
           !wait.tickets.isDisjoint(with: discoveriesForRefresh.keys), wait.isPending() { return refresh() }
        guard pendingRefresh == nil else { return }
        let request = UUID()
        pendingRefresh = request
        DesktopPort.current.after(0.15) { [weak self] in
            if let self, pendingRefresh == request { refresh() }
        }
    }

    private func refresh() {
        pendingRefresh = nil
        guard !hasStopped, !refreshInFlight, needsFullRefresh || !pendingPIDs.isEmpty else { return }
        let revision = spaceRevision
        let sessionRefresh = emptySelectionRefresh
        let discoveries = Set(discoveriesForRefresh.keys)
        let pids = needsFullRefresh ? nil : pendingPIDs
        needsFullRefresh = false
        pendingPIDs = []
        destroyedDuringRefresh = []
        terminatedDuringRefresh = []
        refreshInFlight = true
        var snapshot = WindowEnumerator.snapshot(includingRunningApps: false)
        let isCancelled: () -> Bool = { [weak self] in self?.hasStopped ?? true }
        DesktopPort.current.run(.inventory) { [weak self] in
            guard !isCancelled() else { return }
            snapshot.runningApps = DesktopPort.current.runningApps()
            let result = Self.scan(pids, snapshot: snapshot, isCancelled: isCancelled)
            DesktopPort.current.run(.main) { [weak self] in
                guard let self, !isCancelled() else { return }
                refreshInFlight = false
                for pid in terminatedDuringRefresh { recordTerminatedWindows(of: pid, in: result) }
                guard spaceRevision == revision else { return refresh() }
                if pids == nil, sessionRefresh?.discoveries.isEmpty == true, emptySelectionRefresh == sessionRefresh {
                    emptySelectionRefresh?.completed = true
                }
                // onReady can be the shortcut's first turn on main, before its queued key handler.
                adopt(result, replacing: pids, discoveries: discoveries)
                for ticket in discoveries { discoveriesForRefresh.removeValue(forKey: ticket) }
                finishDiscoveries(discoveries)
                if needsFullRefresh || !pendingPIDs.isEmpty { scheduleRefresh() }
            }
        }
    }

    private static func scan(_ pids: Set<pid_t>?, snapshot: WindowEnumerator.Snapshot,
                             isCancelled: @escaping () -> Bool) -> WindowEnumerator.WindowList {
        guard let pids
        else { return WindowEnumerator.rememberSwitcherWindows(snapshot: snapshot, isCancelled: isCancelled) }
        var combined = WindowEnumerator.WindowList()
        for pid in pids where !isCancelled() {
            let part = WindowEnumerator.rememberSwitcherWindows(snapshot: snapshot, filterPID: pid,
                                                                isCancelled: isCancelled)
            combined.items += part.items.filter { $0.pid == pid }
            combined.bundleIdentifiers.merge(part.bundleIdentifiers) { _, new in new }
            combined.nativeFullscreenWindowIDs.formUnion(part.nativeFullscreenWindowIDs)
            combined.observedWindowIDs.formUnion(part.observedWindowIDs)
            combined.accessibilityElements.merge(part.accessibilityElements) { _, new in new }
            combined.focusedWindowIDsByOwner.merge(part.focusedWindowIDsByOwner) { _, new in new }
            combined.activationSnapshot = part.activationSnapshot
        }
        return combined
    }

    private func adopt(_ result: WindowEnumerator.WindowList, replacing pids: Set<pid_t>?, discoveries: Set<UUID>) {
        var updated = result
        updated.items.removeAll { item in
            terminatedDuringRefresh.contains(item.pid) || terminatedDuringRefresh.contains(item.windowOwnerPID)
                || item.windowID.map(destroyedDuringRefresh.contains) == true
        }
        let refreshedItems = updated.items
        if let pids {
            let retained = remembered.items.filter { !pids.contains($0.pid) }
            let retainedIDs = Set(retained.compactMap(\.windowID))
            updated.items = retained + updated.items
            updated.bundleIdentifiers = remembered.bundleIdentifiers.merging(updated.bundleIdentifiers) { _, new in
                new
            }
            updated.observedWindowIDs.formUnion(retainedIDs)
            updated.nativeFullscreenWindowIDs.formUnion(remembered.nativeFullscreenWindowIDs.intersection(retainedIDs))
            updated.accessibilityElements.merge(
                remembered.accessibilityElements.filter { retainedIDs.contains($0.key) }) { new, _ in
                new
            }
        }
        let currentIDs = Set(updated.items.compactMap(\.windowID))
        updated.accessibilityElements = updated.accessibilityElements.filter { currentIDs.contains($0.key) }
        updated.focusedWindowIDsByOwner = updated.focusedWindowIDsByOwner.filter { currentIDs.contains($0.value) }
        for (pid, source) in groupedSources {
            source.confirm(in: refreshedItems, axFocus: updated.focusedWindowIDsByOwner[pid], tickets: discoveries)
            if let observed = source.observedWindowID, pids?.contains(source.request.pid) != false,
               result.observedWindowIDs.contains(observed)
                || discoveries.contains(where: { source.discoveries[$0] == observed }) {
                source.observedWindowID = nil
            }
        }
        remembered = updated
        if listens {
            let isWatching = SwitcherWindowEvents.shared.watch(
                updated.observedWindowIDs.subtracting(destroyedDuringRefresh))
            setFallbackPolling(!observesWindowEvents || !isWatching)
        }
        titles.update(updated.accessibilityElements)
        isReady = true
        onReady?(refreshedItems)
    }
}
