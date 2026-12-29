// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import CoreGraphics
import Foundation

// Every frame is in Accessibility coordinates: down from the main display's top left corner.

struct DeskDisplay: Codable, Equatable {
    var id: String
    /// Maker and model. Two identical displays share it.
    var model: String
    var frame: CGRect
    var visible: CGRect

    /// A resolution is part of a setup; which side a display stands on is not.
    var setupKey: String { "\(id) \(sizeKey)" }
    var sizeKey: String { "\(model) \(Int(frame.width))x\(Int(frame.height))" }
}

struct DeskWindow: Codable, Equatable {
    var key: WindowLayoutWindowKey
    var app: String
    var title: String
    var frame: CGRect
}

/// The windows of one display setup, or of a named desk.
struct DeskLayout: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String?
    var displays: [DeskDisplay]
    var windows: [DeskWindow]
}

struct DeskMove: Equatable {
    /// The window with the frame it has now. Anywhere else, someone has moved it since.
    let window: DeskWindow
    let target: CGRect
}

/// A window that could not be put back: where it belongs, and where it was
/// left, once seen. Until it leaves there, its good place stays saved.
struct DeskHold: Equatable {
    let wanted: CGRect
    var left: CGRect?
}

/// When saving stops and starts. It stops at the first change of displays,
/// sleep, lock or switch of user, and starts again some quiet seconds after
/// the last one, with someone there to see it.
struct DeskGuard {
    enum Sleeper { case computer, displays }

    enum Event {
        case displays([DeskDisplay])
        case sleep(Sleeper), wake(Sleeper)
        /// The screen locked or unlocked, or another user came or went.
        case away
        /// A click: whoever clicks is awake.
        case input
    }

    enum Decision: Equatable {
        case saving
        /// Look again after this long.
        case wait(TimeInterval)
        /// Nothing happens until the next event.
        case blocked
        case finished(restore: Bool, before: [DeskDisplay])

        var isFinished: Bool { if case .finished = self { return true } else { return false } }
    }

    /// macOS moves windows itself for a few seconds after a change.
    static let quiet: TimeInterval = 5
    /// While a display that was here before may still be on its way.
    static let patient: TimeInterval = 15

    /// The setup being saved, or the one from before things changed.
    private(set) var displays: [DeskDisplay]
    private var seen: [DeskDisplay]
    private var changedAt: TimeInterval?
    private var asleep: Set<Sleeper> = []
    private var disturbed = false
    /// Displays came or went since saving last stopped, so macOS may have moved windows.
    private(set) var rearranged = false
    private var mayGrow = false

    init(displays: [DeskDisplay], at now: TimeInterval) {
        self.displays = displays
        seen = displays
        changedAt = now
    }

    var isFrozen: Bool { changedAt != nil }

    mutating func note(_ event: Event, at now: TimeInterval) {
        if changedAt == nil { rearranged = false }
        switch event {
        case .displays(let current):
            disturbed = true
            rearranged = true
            if current.contains(where: { new in !seen.contains { $0.id == new.id } }) { mayGrow = true }
            seen = current
        case .sleep(let part):
            asleep.insert(part)
            disturbed = true
            mayGrow = true
        case .wake(let part): asleep.remove(part)
        case .away: break
        case .input:
            guard !asleep.isEmpty else { return }
            asleep = []
        }
        changedAt = now
    }

    mutating func decide(displays current: [DeskDisplay], isAway: Bool, isDragging: Bool,
                         remembered: [[DeskDisplay]], at now: TimeInterval) -> Decision {
        if !DeskRules.sameArrangement(current, seen) { note(.displays(current), at: now) }
        guard let changedAt else { return .saving }
        guard asleep.isEmpty, !isAway, !current.isEmpty else { return .blocked }
        let ids = Set(current.map(\.id))
        let isPart = mayGrow && remembered.contains { ids.isStrictSubset(of: $0.map(\.id)) }
        let left = changedAt + (isPart ? Self.patient : Self.quiet) - now
        guard left <= 0 else { return .wait(left) }
        guard !isDragging else { return .wait(0.5) }
        let result = Decision.finished(restore: disturbed, before: displays)
        let rearranged = rearranged
        self = DeskGuard(displays: current, at: now)
        self.changedAt = nil
        self.rearranged = rearranged
        return result
    }
}

/// A window as the window server lists it.
struct DeskShown {
    let id: CGWindowID, pid: pid_t
    var frame: CGRect
}

enum DeskRules {
    static func sameArrangement(_ a: [DeskDisplay], _ b: [DeskDisplay]) -> Bool {
        func key(_ displays: [DeskDisplay]) -> [String] { displays.map { "\($0.id) \($0.frame)" }.sorted() }
        return key(a) == key(b)
    }

    static func sameSetup(_ a: [DeskDisplay], _ b: [DeskDisplay]) -> Bool {
        a.map(\.setupKey).sorted() == b.map(\.setupKey).sorted()
    }

    /// The arrangement for these displays, newest last in `layouts`. A
    /// resolution changed by hand is a new setup and moves nothing.
    static func pick(_ layouts: [DeskLayout], for displays: [DeskDisplay], before: [DeskDisplay]) -> DeskLayout? {
        func ids(_ displays: [DeskDisplay]) -> [String] { displays.map(\.id).sorted() }
        func sizes(_ displays: [DeskDisplay]) -> [String] { displays.map(\.sizeKey).sorted() }
        if let exact = layouts.last(where: { sameSetup($0.displays, displays) }) { return exact }
        guard ids(displays) != ids(before) else { return nil }
        return layouts.last { ids($0.displays) == ids(displays) } ?? layouts.last { sizes($0.displays) == sizes(displays) }
    }

    // MARK: Places

    /// Which current display stands for each saved one: by id, then by model
    /// and resolution, identical ones from left to right. Nil when it is missing.
    static func counterparts(of saved: [DeskDisplay], in current: [DeskDisplay]) -> [Int?] {
        var result = [Int?](repeating: nil, count: saved.count)
        func fromLeft(_ displays: [DeskDisplay]) -> [Int] {
            displays.indices.sorted { (displays[$0].frame.minX, displays[$0].frame.minY) < (displays[$1].frame.minX, displays[$1].frame.minY) }
        }
        var free = fromLeft(current)
        for name in [\DeskDisplay.id, \.sizeKey] {
            for index in fromLeft(saved) where result[index] == nil {
                guard let match = free.firstIndex(where: { current[$0][keyPath: name] == saved[index][keyPath: name] }) else { continue }
                result[index] = free.remove(at: match)
            }
        }
        return result
    }

    static func moved(_ frame: CGRect, from saved: [DeskDisplay], to current: [DeskDisplay]) -> CGRect {
        guard let index = WindowLayoutGeometry.bestDisplayIndex(for: frame, frames: saved.map(\.frame)),
              let main = current.first(where: { $0.frame.origin == .zero }) ?? current.first else { return frame }
        let old = saved[index], new = counterparts(of: saved, in: current)[index].map { current[$0] } ?? main
        // At the same resolution the Dock may have come or gone, but nothing needs scaling.
        if old.frame.size == new.frame.size {
            return frame.offsetBy(dx: new.frame.minX - old.frame.minX, dy: new.frame.minY - old.frame.minY)
        }
        guard old.visible.width > 0, old.visible.height > 0 else { return frame }
        let x = new.visible.width / old.visible.width, y = new.visible.height / old.visible.height
        return CGRect(x: (new.visible.minX + (frame.minX - old.visible.minX) * x).rounded(),
                      y: (new.visible.minY + (frame.minY - old.visible.minY) * y).rounded(),
                      width: (frame.width * x).rounded(), height: (frame.height * y).rounded())
    }

    static func isClose(_ a: CGRect, _ b: CGRect) -> Bool {
        WindowLayoutFrame(origin: a.origin, size: a.size)
            .isClose(to: WindowLayoutFrame(origin: b.origin, size: b.size), tolerance: WindowLayoutGeometry.frameTolerance)
    }

    /// Some windows have a size of their own. Those are back once they are in their place.
    static func landed(_ frame: CGRect, at target: CGRect) -> Bool {
        isClose(CGRect(origin: frame.origin, size: target.size), target)
    }

    /// The window someone dragged between a press and its release. macOS may
    /// have moved others meanwhile, so only the one under the pointer counts.
    static func dragged(at point: CGPoint, down: [DeskShown], up: [DeskShown]) -> CGWindowID? {
        guard let pressed = down.first(where: { $0.frame.insetBy(dx: -6, dy: -6).contains(point) }),
              let now = up.first(where: { $0.id == pressed.id }), now.frame != pressed.frame else { return nil }
        return pressed.id
    }

    // MARK: Windows

    static func owners(_ windows: [DeskWindow]) -> [CGWindowID: pid_t] {
        Dictionary(windows.map { ($0.key.windowID, $0.key.processID) }, uniquingKeysWith: { first, _ in first })
    }

    /// Pairs by window, then by title, then by order, each within one app. A
    /// window that still exists but isn't in view gives its place to no other.
    static func pairs(_ saved: [DeskWindow], _ live: [DeskWindow], alive: [CGWindowID: pid_t]) -> [Int: Int] {
        var result: [Int: Int] = [:]
        var free = live.indices.sorted { live[$0].key.windowID < live[$1].key.windowID }
        let order = saved.indices.sorted { saved[$0].key.windowID < saved[$1].key.windowID }
        let rules: [(DeskWindow, DeskWindow) -> Bool] = [
            { $0.key == $1.key }, { !$0.title.isEmpty && $0.title == $1.title }, { _, _ in true },
        ]
        let elsewhere = Set(saved.map(\.key).filter { key in
            alive[key.windowID] == key.processID && !live.contains { $0.key.windowID == key.windowID }
        })
        for rule in rules {
            for index in order where result[index] == nil && !elsewhere.contains(saved[index].key) {
                guard let match = free.firstIndex(where: { live[$0].app == saved[index].app && rule(saved[index], live[$0]) })
                else { continue }
                result[index] = free.remove(at: match)
            }
        }
        return result
    }

    /// What to move, and the arrangement to remember once that is done.
    static func plan(_ layout: DeskLayout, live: [DeskWindow], alive: [CGWindowID: pid_t],
                     on displays: [DeskDisplay], claimed: Set<CGWindowID>) -> (moves: [DeskMove], layout: DeskLayout) {
        let pairs = pairs(layout.windows, live, alive: alive)
        var result = layout
        var moves: [DeskMove] = []
        result.displays = displays
        for index in layout.windows.indices {
            let target = moved(layout.windows[index].frame, from: layout.displays, to: displays)
            result.windows[index].frame = target
            guard let window = pairs[index].map({ live[$0] }) else { continue }
            result.windows[index] = window
            guard !claimed.contains(window.key.windowID) else { continue }
            result.windows[index].frame = target
            if !isClose(window.frame, target) { moves.append(DeskMove(window: window, target: target)) }
        }
        return (moves, result)
    }

    /// What was saved, brought up to date. `live` is only what is in view, so
    /// a window that exists elsewhere, and any window of an app that isn't
    /// running, keeps its place.
    static func merged(_ old: [DeskWindow], live: [DeskWindow], alive: [CGWindowID: pid_t], running: Set<String>,
                       held: inout [CGWindowID: DeskHold]) -> [DeskWindow] {
        held = held.filter { alive[$0.key] != nil }
        let seen = Set(live.map(\.key.windowID))
        let unseen = old.filter {
            running.contains($0.app) ? alive[$0.key.windowID] == $0.key.processID && !seen.contains($0.key.windowID)
                : !live.contains($0.app)
        }
        return live.map { window in
            guard let hold = held[window.key.windowID] else { return window }
            guard isClose(hold.left ?? window.frame, window.frame) else {
                held[window.key.windowID] = nil
                return window
            }
            held[window.key.windowID]?.left = hold.left ?? window.frame
            var kept = window
            kept.frame = hold.wanted
            return kept
        } + unseen
    }
}

private extension [DeskWindow] {
    func contains(_ app: String) -> Bool { contains { $0.app == app } }
}
