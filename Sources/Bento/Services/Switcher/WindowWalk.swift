// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import ApplicationServices

/// One pass over the window server's windows, checked against what each app's
/// Accessibility says about them.
final class WindowWalk {
    private let snapshot: WindowEnumerator.Snapshot
    private let filterPID: pid_t?
    private let windowlessApps: SwitcherWindowlessApps
    /// Leaves windows on other desktops out, native fullscreen ones included.
    private let currentSpaceOnly: Bool
    private let forFrontAppSession: Bool
    private let isCancelled: () -> Bool

    private let ownPID = ProcessInfo.processInfo.processIdentifier
    private var rows: [WindowServerWindow] = []
    private var apps = Apps()
    private var answers: [pid_t: AppWindowAnswer] = [:]
    private var items: [SwitcherItem] = []
    private var seen: Set<CGWindowID> = []
    /// Apps whose windows exist but were left out on purpose.
    private var withheldPIDs: Set<pid_t> = []

    init(snapshot: WindowEnumerator.Snapshot, filterPID: pid_t? = nil, windowlessApps: SwitcherWindowlessApps,
         currentSpaceOnly: Bool = false, forFrontAppSession: Bool = false,
         isCancelled: @escaping () -> Bool = { false }) {
        self.snapshot = snapshot
        self.filterPID = filterPID
        self.windowlessApps = windowlessApps
        self.currentSpaceOnly = currentSpaceOnly
        self.forFrontAppSession = forFrontAppSession
        self.isCancelled = isCancelled
    }

    /// The windows most recently used first, with what the walk learned about them.
    func list() -> WindowEnumerator.WindowList {
        let tracker = WindowUseTracker.shared
        // Focus recorded while the window server answers must outlive this walk.
        let historyRevision = tracker.historyRevision
        guard let rows = Self.windowServerRows(isCancelled: isCancelled) else { return .init() }
        self.rows = rows
        let server = SwitcherWindowServerSnapshot(rows)
        apps = Apps(snapshot.runningApps, windowOwners: server.normalLevelOwnerPIDs, ownPID: ownPID,
                    helpersOf: forFrontAppSession ? filterPID : nil)
        // Bring the use history up to date before ordering by it: windows that
        // are gone leave, and any window that appeared without ever taking
        // focus is filed by the window server's front-to-back order. A front-app
        // session samples its live z-order after all the candidates are available.
        var frontToBack: [CGWindowID] = []
        if !forFrontAppSession {
            let order = WindowUseTracker.frontToBack()
            frontToBack = order.windows
            tracker.reconcile(existingWindows: server.windowIDs, frontToBack: order,
                              running: Set(apps.all.map(\.pid)), revision: historyRevision)
        }
        guard !isCancelled() else { return .init() }
        if snapshot.accessibilityGranted {
            answers = AppWindowAnswer.readAll(
                apps.asked(for: filterPID, ownPID: ownPID),
                normalLevelWindowIDs: server.normalLevelWindowIDs, snapshot: snapshot, isCancelled: isCancelled)
        }
        guard !isCancelled() else { return .init() }

        // No cap here: the raw window-server order is not "visible first"
        // (windows parked on other Spaces can come before the frontmost app),
        // so truncating would silently drop whole apps on busy Macs (issue #172).
        for row in rows where row.layer == 0 { addWindowServerWindow(row) }
        addAccessibilityOnlyWindows()
        addWindowlessApps()

        var list = WindowEnumerator.WindowList(items: WindowEnumerator.orderByUse(items, frontToBack: frontToBack))
        list.activationSnapshot = server
        list.bundleIdentifiers = apps.byPID.compactMapValues(\.bundleIdentifier)
        list.observedWindowIDs = server.normalLevelWindowIDs
        for item in list.items {
            guard let id = item.windowID else { continue }
            let answer = answers[item.windowOwnerPID]
            if id == answer?.focusedWindowID { list.focusedWindowIDsByOwner[item.windowOwnerPID] = id }
            list.accessibilityElements[id] = answer?.byID[id]?.element
            if answer?.byID[id]?.isNativeFullscreen == true || isOnFullscreenSpace(id) {
                list.nativeFullscreenWindowIDs.insert(id)
            }
        }
        if forFrontAppSession {
            for answer in answers.values { list.rejectedWindowIDs.formUnion(answer.rejectedWindowIDs) }
            list.capturedVisibleSpaces = topology?.visibleSpaces
        }
        return list
    }

    // MARK: - The window server's list

    // Two in-flight calls allow a fresh session past one cancelled system call.
    private static let rowQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "com.sachinmitra.bento.switcher.window-server-metadata"
        queue.qualityOfService = .userInitiated
        queue.maxConcurrentOperationCount = 2
        return queue
    }()

    private static func windowServerRows(isCancelled: @escaping () -> Bool) -> [WindowServerWindow]? {
        let group = DispatchGroup()
        var rows: [WindowServerWindow] = []
        group.enter()
        rowQueue.addOperation {
            defer { group.leave() }
            guard !isCancelled() else { return }
            let desktop = DesktopPort.current
            guard let ids = desktop.windowIDs() else {
                rows = desktop.windows(.optionAll)
                return
            }
            if !isCancelled() { rows = desktop.describe(ids).map(WindowServerWindow.init) }
        }
        return group.wait(isCancelled: isCancelled) ? rows : nil
    }

    // MARK: - Apps

    /// The apps one walk can map windows to.
    private struct Apps {
        var all: [WindowEnumerator.AppSnapshot] = []
        var byPID: [pid_t: WindowEnumerator.AppSnapshot] = [:]
        /// Names of the apps that own switchable windows themselves.
        private var names: [pid_t: String] = [:]
        private var hostPIDs: [pid_t: pid_t] = [:]

        init() {}

        /// Window owners missing from the running-apps snapshot are looked up
        /// again: a confirmation for `helpersOf` can precede workspace
        /// registration of that app's new helper.
        init(_ running: [WindowEnumerator.AppSnapshot], windowOwners: [pid_t], ownPID: pid_t, helpersOf front: pid_t?) {
            all = running.filter { $0.pid > 0 }
            var known = Set(all.map(\.pid))
            lazy var knownHosts = WindowEnumerator.EmbeddedHosts(running)
            for owner in windowOwners where owner > 0 && known.insert(owner).inserted {
                if let app = DesktopPort.current.app(owner),
                   app.isRegular || (front != nil && knownHosts.pid(for: app) == front) { all.append(app) }
            }
            byPID = Dictionary(all.map { ($0.pid, $0) }) { first, _ in first }
            let hosts = WindowEnumerator.EmbeddedHosts(all)
            for app in all {
                if app.isRegular || app.isCompatibilityLayer {
                    names[app.pid] = app.localizedName ?? ""
                } else if let host = hosts.pid(for: app) {
                    hostPIDs[app.pid] = host
                }
            }
            names[ownPID] = AppInfo.name
        }

        /// The app a window owner's windows are listed under.
        func listed(for owner: pid_t) -> (pid: pid_t, name: String)? {
            let pid = names[owner] == nil ? hostPIDs[owner] : owner
            return pid.flatMap { pid in names[pid].map { (pid, $0) } }
        }

        /// The processes asked through Accessibility.
        func asked(for filterPID: pid_t?, ownPID: pid_t) -> [WindowEnumerator.AppSnapshot] {
            let pids: Set<pid_t>
            if let filterPID {
                pids = Set(hostPIDs.filter { $0.value == filterPID }.keys).union([filterPID])
            } else {
                pids = Set(names.keys).union(hostPIDs.keys).subtracting([ownPID])
            }
            return pids.sorted().map { byPID[$0] ?? .init(pid: $0) }
        }
    }

    // MARK: - Spaces

    private lazy var topology = SpaceWindowBridge.topology(displayIDsByUUID: snapshot.displayIDsByUUID)
    private var spacesByWindow: [CGWindowID: [UInt64]] = [:]
    /// Asked once, and only when a hidden app's surface needs it.
    private lazy var hiddenWithApp = SpaceWindowBridge.windowsHiddenWithApp(
        among: rows.filter { $0.layer == 0 }.compactMap(\.id))

    private func spaces(of id: CGWindowID) -> [UInt64] {
        if let known = spacesByWindow[id] { return known }
        let spaces = SpaceWindowBridge.spaces(of: id)
        spacesByWindow[id] = spaces
        return spaces
    }

    private func isOnHiddenSpace(_ id: CGWindowID) -> Bool {
        guard let visible = topology?.visibleSpaces else { return false }
        return SpaceHopSupport.isParkedOnHiddenSpace(windowSpaces: spaces(of: id), visibleSpaces: visible)
    }

    private func isOnFullscreenSpace(_ id: CGWindowID) -> Bool {
        guard let fullscreen = topology?.fullscreenSpaces, !fullscreen.isEmpty else { return false }
        return !fullscreen.isDisjoint(with: spaces(of: id))
    }

    /// Whether the desktop scope leaves this window out.
    private func withholds(_ id: CGWindowID, of appPID: pid_t) -> Bool {
        guard currentSpaceOnly, isOnHiddenSpace(id) else { return false }
        withheldPIDs.insert(appPID)
        return true
    }

    // MARK: - Windows

    private func addWindowServerWindow(_ row: WindowServerWindow) {
        guard let id = row.id, !seen.contains(id), let owner = row.ownerPID, let serverFrame = row.frame,
              let app = apps.listed(for: owner), filterPID == nil || app.pid == filterPID,
              !withholds(id, of: app.pid) else { return }
        let window = answers[owner]?.byID[id]
        let isAppHidden = apps.byPID[app.pid]?.isHidden ?? false
        // When Accessibility does not match a hidden app's surface, its Space
        // assignment distinguishes a real window from a leftover.
        let wasHiddenWithApp = isAppHidden && !spaces(of: id).isEmpty && hiddenWithApp?.contains(id) != false
        let isElsewhere = isOnHiddenSpace(id)
        guard keeps(row, id: id, answer: answers[owner], isElsewhere: isElsewhere, wasHiddenWithApp: wasHiddenWithApp)
        else { return }
        let isMinimized = window?.isMinimized ?? false
        guard let frame = switchableFrame([serverFrame, window?.frame], isMinimized: isMinimized) else { return }
        if row.alpha == 0, !isMinimized, !wasHiddenWithApp { return }

        let title: String
        if owner == ownPID {
            guard let own = snapshot.ownWindowTitles[id] else { return }
            title = own
        } else if row.title.isEmpty, let window {
            title = window.title
        } else if row.title.isEmpty, isElsewhere, snapshot.accessibilityGranted {
            title = hiddenSpaceTitle(of: id, ownerPID: owner)
        } else {
            title = row.title
        }
        // Off-screen *and* untitled windows are usually invisible helpers
        // (web pickers, framework shells), not something to switch to.
        if !row.isOnScreen, title.isEmpty, window == nil, !isElsewhere, !wasHiddenWithApp { return }

        seen.insert(id)
        let isFullscreen = (window?.isFullscreen ?? isOnFullscreenSpace(id)) || snapshot.fillsScreen(serverFrame)
        items.append(.window(id: id, title: title, appName: app.name, pid: app.pid, windowOwnerPID: owner,
                             isOnScreen: row.isOnScreen, isAppHidden: isAppHidden, isMinimized: isMinimized,
                             isFullscreen: isFullscreen, isOnHiddenSpace: isElsewhere, frame: frame))
    }

    /// Whether a window server surface survives the Accessibility cross-check.
    private func keeps(_ row: WindowServerWindow, id: CGWindowID, answer: AppWindowAnswer?,
                       isElsewhere: Bool, wasHiddenWithApp: Bool) -> Bool {
        // On no Space at all and off screen: a stale leftover (issue #807).
        func isLeftover() -> Bool {
            !row.isOnScreen && SpaceWindowBridge.canResolveSpaces && spaces(of: id).isEmpty
        }
        // The owner was too busy to answer or is shutting down.
        guard let answer else { return !isLeftover() }
        if answer.byID[id] != nil { return true }
        guard !SpaceWindowBridge.isExcludedFromWindowCycle(id) else { return false }
        if answer.isUnanswered(id) { return !isLeftover() }
        // Hiding an app orders its windows out without closing them.
        if wasHiddenWithApp { return true }
        // Accessibility cannot describe windows parked on a Space that is not
        // visible, so a partial list cannot veto them. Without any described
        // window, or in fullscreen, ordered out can also mean minimized.
        return isElsewhere && (answer.windows.isEmpty || isOnFullscreenSpace(id)
            || SpaceWindowBridge.isWindowOrderedIn(id) == true)
    }

    private func switchableFrame(_ frames: [CGRect?], isMinimized: Bool) -> CGRect? {
        frames.lazy.compactMap { $0 }.first(where: WindowEnumerator.frameIsSwitchable)
            ?? (isMinimized ? CGRect(x: 0, y: 0, width: 80, height: 60) : nil)
    }

    private func addAccessibilityOnlyWindows() {
        // The rank keeps apps never brought to the front in a settled order.
        let tracker = WindowUseTracker.shared
        let owners = answers.keys.filter { $0 != ownPID }.compactMap { owner in
            apps.listed(for: owner).map { (owner: owner, app: $0, rank: tracker.rank(of: $0.pid)) }
        }.sorted { ($0.rank, $0.owner) < ($1.rank, $1.owner) }
        for (owner, app, _) in owners where filterPID == nil || app.pid == filterPID {
            for window in answers[owner]?.windows ?? [] {
                guard !seen.contains(window.id), !withholds(window.id, of: app.pid),
                      let frame = switchableFrame([window.frame], isMinimized: window.isMinimized) else { continue }
                seen.insert(window.id)
                items.append(.window(id: window.id, title: window.title, appName: app.name, pid: app.pid,
                                     windowOwnerPID: owner, isOnScreen: false,
                                     isAppHidden: apps.byPID[app.pid]?.isHidden ?? false,
                                     isMinimized: window.isMinimized, isFullscreen: window.isFullscreen,
                                     isOnHiddenSpace: isOnHiddenSpace(window.id), frame: frame))
            }
        }
    }

    /// Adds the apps that are running with no window to switch to, so the list
    /// can offer what the system switcher offers.
    private func addWindowlessApps() {
        let represented = withheldPIDs.union(items.map(\.pid))
        for app in apps.all where app.isRegular && app.pid != ownPID && !represented.contains(app.pid)
            && windowlessApps.lists(app.bundleIdentifier) && answers[app.pid]?.showsNoWindow == true {
            guard let name = app.localizedName, !name.isEmpty else { continue }
            items.append(.appOnly(appName: name, pid: app.pid, isAppHidden: app.isHidden))
        }
    }

    // MARK: - Titles from other desktops

    private var hiddenSpaceTitles: [pid_t: [CGWindowID: String]] = [:]
    private lazy var titleDeadline = AccessibilityPort.current.uptime() + AXWindowResolver.remoteLookupBudget

    /// Accessibility leaves windows on a hidden Space out of the app's list,
    /// so without Screen Recording they have no title and show only the
    /// app's name. Every app shares one short lookup budget.
    private func hiddenSpaceTitle(of id: CGWindowID, ownerPID: pid_t) -> String {
        if let known = hiddenSpaceTitles[ownerPID] { return known[id] ?? "" }
        var titles: [CGWindowID: String] = [:]
        let remaining = titleDeadline - AccessibilityPort.current.uptime()
        if remaining > 0 {
            let parked = Set(rows.filter { $0.ownerPID == ownerPID && $0.layer == 0 }.compactMap(\.id)
                .filter(isOnHiddenSpace))
            for (id, element) in AXWindowResolver.elementsOnHiddenSpace(windowIDs: parked, pid: ownerPID,
                                                                        budget: remaining,
                                                                        isCancelled: isCancelled) {
                guard !isCancelled() else { break }
                if AXWindowResolver.prepareForRequest(element, deadline: titleDeadline) {
                    titles[id] = element.axValue(kAXTitleAttribute) as? String
                }
            }
        }
        hiddenSpaceTitles[ownerPID] = titles
        return titles[id] ?? ""
    }
}

/// Metadata from one complete WindowServer snapshot, before filtering or caps.
struct SwitcherWindowServerSnapshot: Sendable {
    let windowIDs: Set<CGWindowID>
    let normalLevelWindowIDs: Set<CGWindowID>
    let normalLevelOwnerPIDs: [pid_t]
    let windowIDsByOwner: [pid_t: Set<CGWindowID>]
    private let namesEveryOwner: Bool

    init(_ rows: [WindowServerWindow]) {
        let normal = rows.filter { $0.layer == 0 }
        windowIDs = Set(rows.compactMap(\.id))
        normalLevelWindowIDs = Set(normal.compactMap(\.id))
        normalLevelOwnerPIDs = normal.compactMap(\.ownerPID)
        namesEveryOwner = rows.allSatisfy { $0.id != nil && $0.ownerPID != nil }
        windowIDsByOwner = rows.reduce(into: [:]) { owners, row in
            if let id = row.id, let owner = row.ownerPID { owners[owner, default: []].insert(id) }
        }
    }

    /// The owner's windows before an activation, or nil when a window opened
    /// since makes the snapshot too old to tell which ones are new.
    func activationWindowIDs(for target: WindowActivator.Target,
                             currentWindowIDs: Set<CGWindowID>) -> Set<CGWindowID>? {
        guard namesEveryOwner, currentWindowIDs.contains(target.windowID), currentWindowIDs.isSubset(of: windowIDs),
              let known = windowIDsByOwner[target.ownerPID], known.contains(target.windowID) else { return nil }
        return known.intersection(currentWindowIDs)
    }
}
