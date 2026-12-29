// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import SwiftUI
@testable import Bento

/// The Mac the real island lives on in tests: its displays, pointer, clock,
/// queue and windows. The real `NotchService` and the real `NotchWindowHost`
/// run on it; no window reaches the screen and no neighbouring service starts.
final class NotchDesktop {
    /// A display, built-in with a camera unless `camera` is zero.
    final class Screen: NSScreen {
        let id: CGDirectDisplayID
        let builtIn: Bool
        private let camera: CGFloat
        private let place: CGRect
        init(_ id: CGDirectDisplayID, _ place: CGRect, camera: CGFloat = 0) {
            (self.id, self.place, self.camera, builtIn) = (id, place, camera, camera > 0)
            super.init()
        }
        override var frame: NSRect { place }
        override var visibleFrame: NSRect {
            CGRect(x: place.minX, y: place.minY, width: place.width, height: place.height - 38)
        }
        override var backingScaleFactor: CGFloat { 2 }
        override var safeAreaInsets: NSEdgeInsets {
            NSEdgeInsets(top: camera > 0 ? 38 : 0, left: 0, bottom: 0, right: 0)
        }
        override var __auxiliaryTopLeftArea: NSRect { camera > 0 ? side(place.minX) : .zero }
        override var __auxiliaryTopRightArea: NSRect { camera > 0 ? side(place.midX + camera / 2) : .zero }
        override var deviceDescription: [NSDeviceDescriptionKey: Any] { [.init("NSScreenNumber"): NSNumber(value: id)] }
        private func side(_ x: CGFloat) -> CGRect {
            CGRect(x: x, y: place.maxY - 38, width: (place.width - camera) / 2, height: 38)
        }
    }

    /// Keeps the window's life to itself and writes it down.
    final class Panel: NotchPanel {
        var note: (String) -> Void = { _ in }
        private var shown = false, key = false
        /// Runs in the middle of a frame change, as AppKit's own layout can.
        var onFrame: () -> Void = {}
        override var isVisible: Bool { shown }
        override var isKeyWindow: Bool { key }
        override func animator() -> Self { self }
        override func orderFrontRegardless() { order("front") }
        override func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
            order(place == .below ? "below" : "above")
        }
        private func order(_ place: String) {
            shown = true
            note(place)
            visibilityDidChange?()
        }
        override func orderOut(_ sender: Any?) {
            if shown { note("out") }
            (shown, key) = (false, false)
            visibilityDidChange?()
        }
        override func makeKey() {
            guard canBecomeKey, shown else { return }
            key = true
            note("key")
        }
        override func resignKey() {
            if key { note("resign") }
            key = false
        }
        override func setFrame(_ frame: NSRect, display: Bool) {
            if frame != self.frame { note("frame") }
            super.setFrame(frame, display: display)
            onFrame()
        }
        override var alphaValue: CGFloat { didSet { if alphaValue != oldValue { note("alpha \(alphaValue)") } } }
        override var ignoresMouseEvents: Bool {
            didSet { if ignoresMouseEvents != oldValue { note(ignoresMouseEvents ? "mouse off" : "mouse on") } }
        }
    }

    static let laptop = Screen(1, CGRect(x: 0, y: 0, width: 1512, height: 982), camera: 200)
    static let monitor = Screen(2, CGRect(x: 1512, y: 0, width: 1920, height: 1080))

    var screens: [Screen] = [laptop]
    private(set) var pointer = CGPoint(x: 300, y: 300)
    var buttons = 0
    var clock = CACurrentMediaTime()
    private let started = CACurrentMediaTime()
    var reduceMotion = false
    var frontmost: (pid: pid_t, bundle: String) = (99_999, "com.example.front")
    /// The app whose menus are on the bar; an accessory app can be in front of it.
    var menuOwner: pid_t = 88_888
    private(set) var measured: [pid_t] = []
    var fullscreenApps: Set<CGDirectDisplayID> = []
    /// Everything on screen, in the window list's top-left coordinates.
    var windows: [NotchAppFullscreen.WindowInfo] = []
    /// Mission Control: its window over the display, and the server animating frames.
    var overview = false, animatesFrames = false
    private(set) var overviewReads = 0, probeReads = 0
    var overStatusItem = false, overAssistiveKeyboard = false, overInputWindow = false
    /// The room other apps' menus leave, answered at once unless `holdsMenus`.
    var menuRoom: CGFloat? = 300
    var holdsMenus = false
    private(set) var heldMenus: [(CGFloat?) -> Void] = []
    let workspace = NotificationCenter(), distributed = NotificationCenter()
    /// What the island told its neighbours, as "music.stop".
    var told: [String] = []
    private(set) var haptics = 0
    private(set) var panels: [Panel] = []
    /// What the island's own window did, in order.
    var windowLog: [String] = []
    private(set) var service: NotchService!
    var host: NotchWindowHost { service.windowHost! }
    var panel: Panel { service.windowHost!.panel as! Panel }

    // MARK: - Installing

    /// Runs `body` with a fresh island, off until `start()`. `settings` go on
    /// top of the defaults a new user has, with everything that reads this Mac off.
    static func use(_ settings: [String: Any] = [:], _ body: (NotchDesktop) -> Void) {
        _ = NSApplication.shared
        let desktop = NotchDesktop()
        let saved = (NotchPort.current, NotchNeighbour.tell)
        let quiet = [DefaultsKey.notchBattery, DefaultsKey.notchVolume, DefaultsKey.notchInputSource]
        var all: [String: Any] = [DefaultsKey.notchEnabled: true]
        for feature in AppFeature.allCases { all[feature.availabilityKey] = true }
        for key in quiet { all[key] = false }
        all.merge(settings) { $1 }
        UserDefaults.standard.register(defaults: Defaults.registeredDefaults)
        for (key, value) in all { UserDefaults.standard.set(value, forKey: key) }
        NotchPort.current = desktop.port
        NotchNeighbour.tell = { desktop.told.append("\($0).\("\($1)".prefix { $0 != "(" })") }
        desktop.service = NotchService()
        body(desktop)
        desktop.service.stop()
        for key in Set(all.keys).union(desktop.changed) { UserDefaults.standard.removeObject(forKey: key) }
        (NotchPort.current, NotchNeighbour.tell) = saved
    }

    private var changed: Set<String> = []
    /// A change in Settings, picked up as the real one is.
    func set(_ key: String, _ value: Any) {
        changed.insert(key)
        UserDefaults.standard.set(value, forKey: key)
        NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: UserDefaults.standard)
        settle()
    }

    func start() {
        service.syncWithPreferences()
        settle()
    }

    private var port: NotchPort {
        var port = NotchPort()
        port.now = { [unowned self] in Date(timeIntervalSinceReferenceDate: 800_000_000 + clock - started) }
        port.uptime = { [unowned self] in clock }
        port.mediaTime = port.uptime
        port.after = { [unowned self] in enqueue(clock + $0, $1) }
        port.soon = { [unowned self] in enqueue(clock, $0) }
        port.start = { [unowned self] in timers.append(($0, clock + $0.timeInterval)) }
        port.pointer = { [unowned self] in pointer }
        port.buttons = { [unowned self] in buttons }
        port.globalMonitor = { [unowned self] mask, handler in watch(mask, global: handler) }
        port.localMonitor = { [unowned self] mask, handler in watch(mask, local: handler) }
        port.removeMonitor = { [unowned self] token in monitors.removeAll { $0.id == token as? Int } }
        port.haptic = { [unowned self] in haptics += 1 }
        port.screens = { [unowned self] in screens }
        port.menuBarScreen = { [unowned self] in screens.first }
        port.screenUnderPointer = { [unowned self] in screens.first { NSMouseInRect(pointer, $0.frame, false) } }
        port.separateSpaces = { true }
        port.isBuiltIn = { [unowned self] id in screens.contains { $0.id == id && $0.builtIn } }
        port.topology = { nil }
        port.coveredDisplays = { [unowned self] in fullscreenApps }
        port.onScreenWindows = { [unowned self] in windows }
        port.overviewIsVisible = { [unowned self] _ in overviewReads += 1; return overview }
        port.serverAnimates = { [unowned self] _, _, _ in probeReads += 1; return animatesFrames }
        port.reduceMotion = { [unowned self] in reduceMotion }
        port.trusted = { true }
        port.onConsole = { true }
        port.locked = { false }
        port.workspaceCenter = { [unowned self] in workspace }
        port.distributedCenter = { [unowned self] in distributed }
        port.frontmostPID = { [unowned self] in frontmost.pid }
        port.frontmostBundleID = { [unowned self] in frontmost.bundle }
        port.menuBarOwner = { [unowned self] in menuOwner }
        port.measureMenus = { [unowned self] pid, _, _, _, answer in
            measured.append(pid)
            if holdsMenus { return heldMenus.append(answer) }
            enqueue(clock, DispatchWorkItem { answer(self.menuRoom) })
        }
        port.isOverStatusItem = { [unowned self] _ in overStatusItem }
        port.assistiveKeyboardOwns = { [unowned self] _ in overAssistiveKeyboard }
        port.inputWindowOwns = { [unowned self] _ in overInputWindow }
        port.makePanel = { [unowned self] frame in
            let panel = Panel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                              backing: .buffered, defer: true)
            panel.note = { [unowned self, unowned panel] in
                if service?.windowHost?.panel === panel { windowLog.append($0) }
            }
            panels.append(panel)
            return panel
        }
        port.makeOverlaySpace = { nil }
        port.play = { [unowned self] motion, _, _ in
            motions.append(motion)
            enqueue(max(clock, motion.beginTime) + motion.duration, DispatchWorkItem {
                motion.delegate?.animationDidStop?(motion, finished: true)
            })
        }
        port.content = { _ in AnyView(EmptyView()) }
        return port
    }

    // MARK: - Time

    private var queue: [(due: TimeInterval, work: DispatchWorkItem)] = []
    private var timers: [(timer: Timer, due: TimeInterval)] = []
    var runningTimers: [Timer] { timers.map(\.timer).filter(\.isValid) }

    private func enqueue(_ due: TimeInterval, _ work: DispatchWorkItem) {
        queue.insert((due, work), at: queue.firstIndex { $0.due > due } ?? queue.count)
    }

    /// Runs what is due now, and what Combine hands to the main queue.
    func settle() {
        repeat {
            while let next = queue.first, next.due <= clock {
                queue.removeFirst()
                if !next.work.isCancelled { next.work.perform() }
            }
            var turned = false
            DispatchQueue.main.async { turned = true }
            while !turned { CFRunLoopRunInMode(.defaultMode, 0.01, true) }
        } while queue.first.map { $0.due <= clock } == true
    }

    /// Lets time pass, a wait and a timer at a time, in the order they fall due.
    func advance(_ seconds: TimeInterval) {
        let end = clock + seconds
        settle()
        while true {
            timers.removeAll { !$0.timer.isValid }
            queue.removeAll { $0.work.isCancelled }
            let timer = timers.indices.min { timers[$0].due < timers[$1].due }
            let due = min(queue.first?.due ?? .infinity, timer.map { timers[$0].due } ?? .infinity)
            guard due <= end else { break }
            clock = max(clock, due)
            if let timer, timers[timer].due <= clock {
                timers[timer].due += timers[timer].timer.timeInterval
                timers[timer].timer.fire()
            }
            settle()
        }
        clock = end
    }

    // MARK: - Input

    private var monitors: [(id: Int, mask: NSEvent.EventTypeMask, global: ((NSEvent) -> Void)?,
                            local: ((NSEvent) -> NSEvent?)?)] = []
    private var nextMonitor = 0
    var monitorCount: Int { monitors.count }

    private func watch(_ mask: NSEvent.EventTypeMask, global: ((NSEvent) -> Void)? = nil,
                       local: ((NSEvent) -> NSEvent?)? = nil) -> Int {
        nextMonitor += 1
        monitors.append((nextMonitor, mask, global, local))
        return nextMonitor
    }

    /// An event on its way to one of Bento's windows, or to another app when
    /// `toBento` is false. False when the island swallowed it.
    @discardableResult
    func send(_ event: NSEvent, toBento: Bool = true) -> Bool {
        let mask = NSEvent.EventTypeMask(rawValue: 1 << event.type.rawValue)
        for monitor in monitors where monitor.mask.contains(mask) {
            if toBento, let local = monitor.local { if local(event) == nil { return false } }
            if !toBento { monitor.global?(event) }
        }
        return true
    }

    /// A key press in the island, or in `window`. False when the island took it.
    @discardableResult
    func press(_ key: String = "", code: UInt16 = 0, _ modifiers: NSEvent.ModifierFlags = [],
               in window: NSWindow? = nil) -> Bool {
        send(Self.event(.keyDown, window ?? panel, key, code, modifiers))
    }

    static func key(_ code: UInt16, in window: NSWindow) -> NSEvent { event(.keyDown, window, "", code) }
    func send(mouse window: NSWindow) { send(Self.event(.leftMouseDown, window)) }

    /// The pointer moves, and the tracking areas report it entering and leaving.
    func movePointer(to point: CGPoint) {
        pointer = point
        let over = service.windowHost?.panel.isVisible == true && host.containsHover(point)
        send(Self.event(.mouseMoved, nil), toBento: over)
        if over != wasOver { wasOver = over; service.hover(over) }
        settle()
    }
    private var wasOver = false

    /// A click where the pointer is, on `window` of Bento or in another app.
    func click(on window: NSWindow? = nil) {
        send(Self.event(.leftMouseDown, window), toBento: window != nil)
        settle()
    }

    /// An event that only says what a monitor asks: `NSEvent` cannot be made
    /// for a window that is not in the window server.
    private final class Event: NSEvent {
        var kind = NSEvent.EventType.keyDown, target: NSWindow?, characters_ = "", code: UInt16 = 0
        var flags: NSEvent.ModifierFlags = []
        override var type: NSEvent.EventType { kind }
        override var window: NSWindow? { target }
        override var charactersIgnoringModifiers: String? { characters_ }
        override var characters: String? { characters_ }
        override var keyCode: UInt16 { code }
        override var modifierFlags: NSEvent.ModifierFlags { flags }
        override var cgEvent: CGEvent? { nil }
    }

    private static func event(_ kind: NSEvent.EventType, _ window: NSWindow?, _ key: String = "", _ code: UInt16 = 0,
                              _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
        let event = Event()
        (event.kind, event.target, event.characters_, event.code, event.flags) = (kind, window, key, code, flags)
        return event
    }

    // MARK: - Motion

    private var motions: [CAAnimation] = []
    /// The motion of the island's shape under way.
    var motion: CAAnimation? { host.isAnimating ? motions.last { $0.delegate === host } : nil }

    /// Lets it play out.
    func finishMotion() {
        if let motion { advance(max(0, motion.beginTime - clock) + motion.duration) }
    }

    /// A point over the resting island, below the menu bar's own row.
    var overIsland: CGPoint { CGPoint(x: screens[0].frame.midX, y: screens[0].frame.maxY - 10) }
    let away = CGPoint(x: 300, y: 300)
}
