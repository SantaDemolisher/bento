// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import CoreGraphics
import Foundation

/// Activation is useful evidence even before Accessibility can name a window.
struct WindowFocusHistory {
    struct Request: Equatable {
        let pid: pid_t
        // A switch to a host's window may keep the keyboard in its embedded helper.
        let focusPID: pid_t
        let id = UUID()

        init(pid: pid_t, focusPID: pid_t? = nil) {
            self.pid = pid
            self.focusPID = focusPID ?? pid
        }

        func involves(_ pid: pid_t) -> Bool { self.pid == pid || focusPID == pid }
    }

    struct Observation {
        let windowID: CGWindowID
        let previousWindowID: CGWindowID?
        let confirmation: UUID
        let wasObserved: Bool
        fileprivate let switchedAt: TimeInterval?

        fileprivate func includes(_ id: CGWindowID) -> Bool { windowID == id || previousWindowID == id }
    }

    struct FrontAppFocus {
        let windowID: CGWindowID?
        let observedWindows: [CGWindowID]
        let latest: Observation?
        let recentSwitch: (windowID: CGWindowID, previousWindowID: CGWindowID)?
    }

    /// The first focus retry marks the end of the immediate switch handoff.
    static let switchConfirmationInterval: TimeInterval = 0.12

    private enum Use: Equatable {
        case app(Request)
        case window(CGWindowID, Request? = nil)

        var windowID: CGWindowID? {
            if case .window(let id, _) = self { return id }
            return nil
        }
        var request: Request? {
            switch self {
            case .app(let request): return request
            case .window(_, let request): return request
            }
        }
    }

    private var recent: [Use] = []
    private(set) var current: Request?
    private(set) var revision = UUID()
    private var lastFocus: Observation?
    // Only the watcher's current AX call needs removals. Its reply may name a window for the first time.
    private var destroyedDuringFocusRead: Set<CGWindowID>?

    func frontAppFocus(for pid: pid_t, appPID: pid_t? = nil,
                       now: TimeInterval = AccessibilityPort.current.uptime()) -> FrontAppFocus {
        let observed = recent.compactMap(\.windowID)
        guard let current, current.focusPID == pid || current.pid == (appPID ?? pid), let lastFocus else {
            return FrontAppFocus(windowID: nil, observedWindows: observed, latest: nil, recentSwitch: nil)
        }
        // Reconciliation can omit a newly focused window.
        let present = recent.first == .window(lastFocus.windowID, current)
        var recentSwitch: (CGWindowID, CGWindowID)?
        if present, let switchedAt = lastFocus.switchedAt, let previous = lastFocus.previousWindowID,
           now >= switchedAt, now < switchedAt + Self.switchConfirmationInterval {
            recentSwitch = (lastFocus.windowID, previous)
        }
        return FrontAppFocus(windowID: present ? lastFocus.windowID : nil, observedWindows: observed,
                             latest: lastFocus, recentSwitch: recentSwitch)
    }

    mutating func activate(_ pid: pid_t, recording: Bool = true) -> Request? {
        if !recording, let current { invalidate(current.pid, keepingActivation: true) }
        invalidate(pid)
        current = recording ? Request(pid: pid) : nil
        lastFocus = nil
        if let current {
            promote(.app(current))
        }
        return current
    }

    @discardableResult
    mutating func beginFocusRead(for request: Request) -> Bool {
        guard current == request, destroyedDuringFocusRead == nil else { return false }
        destroyedDuringFocusRead = []
        return true
    }

    mutating func finishFocusRead(_ window: CGWindowID?, for request: Request) -> Bool {
        defer { destroyedDuringFocusRead = nil }
        guard let window, destroyedDuringFocusRead?.contains(window) == false else { return false }
        return focus(window, for: request)
    }

    @discardableResult
    mutating func focus(_ window: CGWindowID, for request: Request) -> Bool {
        if current == request {
            recent.removeAll { $0.windowID == nil && $0.request?.pid == request.pid }
            promote(.window(window, request))
            let sameWindow = lastFocus?.windowID == window
            let previous = sameWindow ? lastFocus?.previousWindowID : lastFocus?.windowID
            lastFocus = Observation(windowID: window, previousWindowID: previous,
                                    confirmation: revision, wasObserved: true, switchedAt: sameWindow
                                        ? lastFocus?.switchedAt : nil)
            return true
        }
        // Keep the activation identity after its first answer, so an in-flight
        // focus change can still land at that activation's latest window.
        guard let anchor = recent.firstIndex(where: { $0.request == request }) else { return false }
        // Never move a window behind a newer confirmed use.
        recent.insert(.window(window, request), at: anchor)
        var seen = Set<CGWindowID>()
        recent = recent.filter { use in
            use.windowID.map { seen.insert($0).inserted } ?? (use.request != request)
        }
        if recent.count > WindowUseOrder.limit { recent.removeLast() }
        revision = UUID()
        return true
    }

    mutating func switched(to window: CGWindowID?, pid: pid_t, previous: CGWindowID?, focusPID: pid_t? = nil,
                           sourceRequest: Request? = nil,
                           now: TimeInterval = AccessibilityPort.current.uptime()) {
        // Cross-app source windows belong in global history, outside the target app's focus pair.
        let sameApp = focusPID != nil || current?.involves(pid) == true
        // Invalidate an AX read already in flight before the explicit switch.
        if let current { invalidate(current.pid, keepingActivation: previous == nil) }
        invalidate(pid)
        if let focusPID, focusPID != pid { invalidate(focusPID) }
        let request = Request(pid: pid, focusPID: focusPID)
        current = request
        if let previous { promote(.window(previous, sourceRequest)) }
        if let window {
            promote(.window(window, request))
            lastFocus = Observation(windowID: window, previousWindowID: sameApp && previous != window ? previous : nil,
                                    confirmation: revision, wasObserved: false, switchedAt: now)
        } else {
            promote(.app(request))
            lastFocus = nil
        }
    }

    mutating func reconcile(windows: Set<CGWindowID>, revision capturedRevision: UUID) {
        // A WindowServer query must not erase focus recorded while it ran.
        guard revision == capturedRevision else { return }
        // Apps stay: the running-app snapshot can predate a launch notification.
        recent.removeAll { $0.windowID.map(windows.contains) == false }
    }

    /// Unlike omission from a scan, destruction also retires the last observation of this ID.
    mutating func destroyed(_ windowID: CGWindowID, wasRanked: Bool = false) {
        destroyedDuringFocusRead?.insert(windowID)
        let position = recent.firstIndex { $0.windowID == windowID }
        guard wasRanked || position != nil || lastFocus?.includes(windowID) == true else { return }
        if let position { recent.remove(at: position) }
        revision = UUID()
        if lastFocus?.windowID == windowID {
            lastFocus = nil
        } else if let focus = lastFocus, focus.previousWindowID == windowID {
            lastFocus = Observation(windowID: focus.windowID, previousWindowID: nil,
                                    confirmation: revision, wasObserved: focus.wasObserved, switchedAt: nil)
        }
    }

    mutating func terminated(_ pid: pid_t) {
        invalidate(pid)
        if current?.involves(pid) == true { current = nil }
        revision = UUID()
    }

    /// Resolve an unresolved activation to that app's best available entry.
    func order(_ entries: [WindowUseOrder.Entry], baseline: [Int]) -> [Int] {
        var result: [Int] = []
        var seen = Set<Int>()
        for use in recent {
            let index = baseline.first { index in
                use.windowID.map { entries[index].windowID == $0 } ?? (entries[index].pid == use.request?.pid)
            }
            if let index, seen.insert(index).inserted { result.append(index) }
        }
        result += baseline.filter { seen.insert($0).inserted }
        return result
    }

    /// Superseded requests lose their anchors, but confirmed history remains.
    private mutating func invalidate(_ pid: pid_t, keepingActivation: Bool = false) {
        recent = recent.compactMap { use in
            switch use {
            case .app(let request):
                guard request.involves(pid) else { return use }
                return keepingActivation ? .app(Request(pid: request.pid, focusPID: request.focusPID)) : nil
            case .window(let id, let request):
                return request?.involves(pid) == true ? .window(id) : use
            }
        }
    }

    private mutating func promote(_ use: Use) {
        revision = UUID()
        recent.removeAll { $0 == use || use.windowID != nil && $0.windowID == use.windowID }
        recent.insert(use, at: 0)
        if recent.count > WindowUseOrder.limit { recent.removeLast() }
    }
}

/// The rules that turn "what the user used, and when" into the order the
/// switcher shows.
enum WindowUseOrder {
    /// How many windows are remembered.
    static let limit = 256

    struct Entry: Equatable {
        let windowID: CGWindowID?
        let pid: pid_t
    }

    /// Positions for `entries`, most recently used first: windows with a
    /// history, then the rest by how recently their app was used and by depth.
    static func order(_ entries: [Entry], windowHistory: [CGWindowID], appHistory: [pid_t],
                      frontToBack: [CGWindowID]) -> [Int] {
        let windowRank = ranks(windowHistory), appRank = ranks(appHistory), depth = ranks(frontToBack)
        let keys = entries.enumerated().map { index, entry -> (Int, Int, Int, Int) in
            if let rank = entry.windowID.flatMap({ windowRank[$0] }) { return (0, rank, 0, index) }
            return (1, appRank[entry.pid] ?? .max, entry.windowID.flatMap { depth[$0] } ?? .max, index)
        }
        return entries.indices.sorted { keys[$0] < keys[$1] }
    }

    private static func ranks<ID: Hashable>(_ list: [ID]) -> [ID: Int] {
        Dictionary(list.enumerated().map { ($1, $0) }) { first, _ in first }
    }

    /// Moves a window or an application to the front of its history.
    static func promoting<ID: Equatable>(_ id: ID, in history: [ID], limit: Int = limit) -> [ID] {
        Array(([id] + history.filter { $0 != id }).prefix(limit))
    }

    /// Drops what no longer exists and files whatever was never focused by how
    /// deep it sits, so a session that starts with nothing remembered is still
    /// ordered by something real.
    static func reconciled<ID: Hashable>(_ history: [ID], existing: Set<ID>, frontToBack: [ID],
                                         limit: Int = limit) -> [ID] {
        var known = Set<ID>()
        let ordered = (history + frontToBack).filter { existing.contains($0) && known.insert($0).inserted }
        return Array(ordered.prefix(limit))
    }
}
