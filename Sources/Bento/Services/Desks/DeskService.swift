// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit

/// Remembers where windows are for each set of displays, puts them back when
/// that set returns, and keeps named desks. While remembering is off nothing
/// is watched, and desks act only when asked.
final class DeskService: ObservableObject {
    static let shared = DeskService(outside: Outside())

    struct Saved: Codable, Equatable {
        /// One per display setup, the latest used last.
        var remembered: [DeskLayout] = []
        var desks: [DeskLayout] = []
    }

    /// Everything a test replaces.
    struct Outside {
        var defaults = UserDefaults.standard
        var file = PrivateFileStore.containerURL?.appendingPathComponent("window-desks.json")
        var isAvailable: () -> Bool = { AppFeature.windowLayout.isAvailable }
        var isTrusted: () -> Bool = { AXIsProcessTrusted() }
        var isAway: () -> Bool = EventAlertService.isLockedOrSwitchedAway
        var isDragging: () -> Bool = { NSEvent.pressedMouseButtons != 0 }
        var now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
        var displays: () -> [DeskDisplay] = DeskService.currentDisplays
        /// Windows in view, full-screen ones too, front to back.
        var inView: () -> [DeskShown] = { DeskService.windowList(.optionOnScreenOnly) }
        /// Every window there is, and the process it belongs to.
        var alive: () -> [CGWindowID: pid_t] = { DeskService.owners(DeskService.windowList(.optionAll)) }
        var running: () -> Set<String> = {
            Set(NSWorkspace.shared.runningApplications.compactMap(\.deskIdentity))
        }
        /// Both answer on the main thread.
        var read: (@escaping ([DeskWindow]) -> Void) -> Void = WindowLayoutService.shared.readWindows
        var place: ([DeskMove], _ undoing: Bool, _ leave: @escaping (CGWindowID) -> Bool,
                    @escaping ([DeskPlaced]) -> Void) -> Void = WindowLayoutService.shared.place
        var notify: (_ message: String, _ undo: (() -> Void)?) -> Void = { message, undo in
            if let undo {
                QuickToolHUD.show(icon: "macwindow.on.rectangle", message: message, actionTitle: L10n.s.menuUndo, action: undo)
            } else {
                QuickToolHUD.show(icon: "macwindow.on.rectangle", message: message)
            }
        }
    }

    @Published private(set) var saved = Saved()
    /// What the last restore moved, for Undo.
    @Published private(set) var undoable: [DeskPlaced] = []
    private(set) var observers: [(NotificationCenter, NSObjectProtocol)] = []

    private let outside: Outside
    private let text = DeskStrings()
    private let writer = DispatchQueue(label: "com.sachinmitra.bento.desks", qos: .utility)
    private var loaded = false
    private var state: DeskGuard?
    private var mouse: Any?
    private var look: Timer?
    private(set) var saveSoon: Timer?
    private var saveBy: TimeInterval?
    /// Goes up whenever things change under a read or a move, which then counts for nothing.
    private var generation = 0 { didSet { claims.stop() } }
    private var moving = false
    private var held: [CGWindowID: DeskHold] = [:]
    private var pressed: (point: CGPoint, windows: [DeskShown])?
    private var lastSeen: (windows: [CGWindowID: CGRect], at: TimeInterval)?
    private let claims = DeskClaims()
    /// What a desk, a restore by hand or Undo placed while things settled. The restore to come leaves it.
    private var answered: Set<CGWindowID> = []

    private static let setupLimit = 12, windowLimit = 200
    static let nameLimit = 60

    init(outside: Outside) { self.outside = outside }

    var isRunning: Bool { state != nil }

    // MARK: On and off

    func syncWithPreferences() {
        load()
        let available = outside.isAvailable()
        let wanted = available && outside.defaults.bool(forKey: DefaultsKey.desksRemember)
        if !wanted || !outside.isTrusted() { stop() }
        if !available { undoable = [] }
        // Titles are private: they go with the switch that needed them. Without
        // Window Layout everything waits for its return.
        if !outside.defaults.bool(forKey: DefaultsKey.desksRemember) {
            var kept = saved
            kept.remembered = []
            store(kept)
        }
        if wanted, outside.isTrusted(), !isRunning { start() }
    }

    private func start() {
        state = DeskGuard(displays: outside.displays(), at: outside.now())
        CGDisplayRegisterReconfigurationCallback(Self.displaysChanged, nil)
        func on(_ center: NotificationCenter, _ name: Notification.Name, _ work: @escaping (DeskService) -> Void) {
            observers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                if let self { work(self) }
            }))
        }
        let workspace = NSWorkspace.shared.notificationCenter, system = DistributedNotificationCenter.default()
        on(workspace, NSWorkspace.willSleepNotification) { $0.note(.sleep(.computer)) }
        on(workspace, NSWorkspace.didWakeNotification) { $0.note(.wake(.computer)) }
        on(workspace, NSWorkspace.screensDidSleepNotification) { $0.note(.sleep(.displays)) }
        on(workspace, NSWorkspace.screensDidWakeNotification) { $0.note(.wake(.displays)) }
        for name in [NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            on(workspace, name) { $0.note(.away) }
        }
        for name in ["com.apple.screenIsLocked", "com.apple.screenIsUnlocked"] {
            on(system, .init(name)) { $0.note(.away) }
        }
        on(workspace, NSWorkspace.didActivateApplicationNotification) { $0.scheduleSave() }
        // Windows move under a mouse, so nothing needs to run while nobody clicks.
        mouse = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { [weak self] event in
            self?.clicked(isDown: event.type == .leftMouseDown, at: CGEvent(source: nil)?.location ?? .zero)
        }
        check()
    }

    func stop() {
        guard isRunning else { return }
        state = nil
        CGDisplayRemoveReconfigurationCallback(Self.displaysChanged, nil)
        observers.forEach { $0.removeObserver($1) }
        observers = []
        if let mouse { NSEvent.removeMonitor(mouse) }
        mouse = nil
        look?.invalidate()
        saveSoon?.invalidate()
        (look, saveSoon, saveBy, pressed, lastSeen) = (nil, nil, nil, nil, nil)
        generation += 1
        held = [:]
        forgetMoves()
    }

    private func forgetMoves() {
        claims.clear()
        answered = []
    }

    /// Comes before macOS moves the first window, and once more after each change.
    private static let displaysChanged: CGDisplayReconfigurationCallBack = { _, _, _ in
        DispatchQueue.main.async { shared.note(.displays(shared.outside.displays())) }
    }

    // MARK: Freezing

    func note(_ event: DeskGuard.Event) {
        guard var state else { return }
        if case .input = event {} else {
            if case .displays = event {} else if !state.isFrozen { catchUp(state) }
            generation += 1
            undoable = []
            answered = []
        }
        state.note(event, at: outside.now())
        self.state = state
        check()
    }

    /// Looks whether things have settled, and sets the one timer for the next look.
    func check() {
        look?.invalidate()
        look = nil
        guard var state, !moving else { return }
        let displays = outside.displays(), wasFrozen = state.isFrozen
        let decision = state.decide(displays: displays, isAway: outside.isAway(), isDragging: outside.isDragging(),
                                    remembered: saved.remembered.map(\.displays), at: outside.now())
        self.state = state
        if state.isFrozen && !wasFrozen { generation += 1 }
        switch decision {
        case .saving, .blocked: break
        case .wait(let time):
            look = Timer.scheduledTimer(withTimeInterval: time + 0.05, repeats: false) { [weak self] _ in self?.check() }
        case let .finished(restore, before):
            guard restore else {
                forgetMoves()
                return scheduleSave()
            }
            if state.rearranged { held = [:] }
            guard let layout = DeskRules.pick(saved.remembered, for: displays, before: before) else { return forgetMoves() }
            put(layout, on: displays, byHand: false)
        }
    }

    /// Sleep and lock leave the windows alone, so a move made a moment ago
    /// still counts. Titles wait for the next full look, and so does a new
    /// size: it may be full screen or Stage Manager's strip.
    private func catchUp(_ state: DeskGuard) {
        guard !moving, let index = currentIndex(state.displays) else { return }
        let shown = Dictionary(outside.inView().map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        guard DeskRules.sameArrangement(outside.displays(), state.displays) else { return }
        var layouts = saved
        let old = layouts.remembered[index].windows
        let live = old.compactMap { window -> DeskWindow? in
            // Ids are used again after a restart, so the process has to match too.
            guard let now = shown[window.key.windowID], now.pid == window.key.processID,
                  DeskRules.isClose(CGRect(origin: window.frame.origin, size: now.frame.size), window.frame) else { return nil }
            var window = window
            window.frame = now.frame
            return window
        }
        layouts.remembered[index].windows = DeskRules.merged(old, live: live,
                                                             alive: DeskRules.owners(old),
                                                             running: Set(old.map(\.app)), held: &held)
        store(layouts)
    }

    // MARK: Watching

    func clicked(isDown: Bool, at point: CGPoint) {
        guard let state else { return }
        if isDown {
            pressed = nil
            if state.isFrozen || moving || !held.isEmpty { pressed = (point: point, windows: outside.inView()) }
            return
        }
        if let pressed, let id = DeskRules.dragged(at: pressed.point, down: pressed.windows, up: outside.inView()) {
            claim(id)
        }
        pressed = nil
        guard state.isFrozen else { return scheduleSave() }
        note(.input)
    }

    /// Called when Bento itself moved a window for the person.
    func personMoved(_ window: @autoclosure () -> CGWindowID?) {
        guard let state else { return }
        if state.isFrozen || moving || !held.isEmpty, let id = window() { claim(id) }
        scheduleSave()
    }

    /// The person chose this window's place, so no older one is held for it.
    private func claim(_ id: CGWindowID) {
        held[id] = nil
        if state?.isFrozen == true || moving { claims.insert(id) }
    }

    /// Saves once nothing has happened for a moment, so no window is caught
    /// halfway. Someone who never pauses is saved now and then, and again after.
    private func scheduleSave(after quiet: TimeInterval = 2) {
        guard let state, !state.isFrozen else { return }
        saveSoon?.invalidate()
        let now = outside.now(), latest = saveBy ?? now + 10, delay = min(quiet, max(0, latest - now))
        saveBy = latest
        saveSoon = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            guard let self else { return }
            (self.saveSoon, self.saveBy) = (nil, nil)
            self.save()
            if delay < quiet { self.scheduleSave() }
        }
    }

    func save() {
        guard let state, !state.isFrozen, !moving else { return }
        guard !outside.isDragging() else { return scheduleSave(after: 0.5) }
        guard DeskRules.sameArrangement(outside.displays(), state.displays) else { return check() }
        let windows = Dictionary(outside.inView().map { ($0.id, $0.frame) }, uniquingKeysWith: { first, _ in first })
        // The same windows in the same places: only titles can differ, and those can wait.
        if let lastSeen, lastSeen.windows == windows, outside.now() - lastSeen.at < 300 { return }
        let started = generation
        outside.read { [weak self] live in
            guard let self, self.generation == started, self.state?.isFrozen == false, !self.moving else { return }
            let displays = self.outside.displays()
            guard DeskRules.sameArrangement(displays, state.displays) else { return self.check() }
            self.lastSeen = (windows, self.outside.now())
            let old = self.currentIndex(displays).map { self.saved.remembered[$0].windows } ?? []
            self.remember(DeskLayout(displays: displays, windows: DeskRules.merged(
                old, live: live, alive: self.outside.alive(), running: self.outside.running(), held: &self.held)))
        }
    }

    // MARK: Putting back

    /// The arrangement remembered for the displays there are now, asked for by hand.
    func putBack() {
        let displays = outside.displays()
        guard let layout = DeskRules.pick(saved.remembered, for: displays, before: []) else {
            return outside.notify("Nothing is remembered for these displays yet.", nil)
        }
        put(layout, on: displays, byHand: true)
    }

    func open(_ desk: DeskLayout) { put(desk, on: outside.displays(), byHand: true) }

    private func put(_ layout: DeskLayout, on displays: [DeskDisplay], byHand: Bool) {
        guard outside.isTrusted() else { return outside.notify(text.needsAccess, nil) }
        guard !moving else { return }
        moving = true
        if byHand {
            answered.formUnion(claims.all)
            claims.clear()
        }
        let started = generation, claims = claims
        claims.start()
        outside.read { [weak self] live in
            guard let self else { return }
            guard self.generation == started else { return self.finishMoving(started) }
            let alive = self.outside.alive()
            let plan = DeskRules.plan(layout, live: live, alive: alive, on: displays,
                                      claimed: byHand ? [] : claims.all.union(self.answered))
            self.outside.place(plan.moves, false, claims.leaves) { placed in
                defer { self.finishMoving(started) }
                // Displays changed again meanwhile. What was saved still stands, and the next look starts over.
                guard self.generation == started else { return }
                if layout.name == nil { self.settle(plan.layout, live: live, alive: alive, placed: placed) }
                if byHand {
                    for result in placed where result.outcome == .landed { self.held[result.window.key.windowID] = nil }
                    let here = Set(live.map(\.key)).subtracting(placed.filter { $0.outcome == .refused }.map(\.window.key))
                    self.answer(plan.layout.windows.map(\.key).filter(here.contains))
                }
                self.report(placed, name: layout.name, byHand: byHand)
            }
        }
    }

    private func finishMoving(_ started: Int) {
        moving = false
        if generation == started, state?.isFrozen != true { forgetMoves() }
        lastSeen = nil
        check()
        scheduleSave()
    }

    /// A later restore keeps its hands off these, until displays change again.
    private func answer(_ keys: [WindowLayoutWindowKey]) {
        for key in keys where state?.isFrozen == true { answered.insert(key.windowID) }
    }

    /// Remembers what was put back, and holds the good place of every window that wasn't.
    private func settle(_ layout: DeskLayout, live: [DeskWindow], alive: [CGWindowID: pid_t], placed: [DeskPlaced]) {
        guard let state else { return }
        var layout = layout
        let seen = Set(live.map(\.key.windowID))
        for index in layout.windows.indices {
            let window = layout.windows[index], id = window.key.windowID
            if let result = placed.first(where: { $0.window.key == window.key }) {
                switch result.outcome {
                case .refused: held[id] = DeskHold(wanted: window.frame, left: result.frame)
                case .left:
                    layout.windows[index].frame = result.frame
                    held[id] = nil
                case .landed: held[id] = nil
                }
            } else if state.rearranged, !seen.contains(id), alive[id] == window.key.processID {
                // Sleep alone moves nothing, so what turns up elsewhere then was moved by the person.
                held[id] = DeskHold(wanted: window.frame, left: nil)
            }
        }
        remember(layout)
    }

    private func report(_ placed: [DeskPlaced], name: String?, byHand: Bool) {
        let landed = placed.filter { $0.outcome == .landed }
        let refused = placed.filter { $0.outcome == .refused }
        guard byHand || !landed.isEmpty else { return }
        undoable = landed
        let message = text.restored(landed.count, name: name, refused: refused.map(\.appName))
        outside.notify(message, landed.isEmpty ? nil : { [weak self] in self?.undo() })
    }

    func undo() {
        guard !undoable.isEmpty, !moving else { return }
        moving = true
        let started = generation
        let moves = undoable.map { placed in
            var window = placed.window
            window.frame = placed.frame
            return DeskMove(window: window, target: placed.window.frame)
        }
        undoable = []
        claims.start()
        outside.place(moves, true, claims.leaves) { [weak self] _ in
            guard let self else { return }
            if self.generation == started { self.answer(moves.map(\.window.key)) }
            self.finishMoving(started)
        }
    }

    // MARK: Desks

    static func cleanName(_ name: String) -> String {
        String(name.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(nameLimit))
    }

    func desk(named name: String) -> DeskLayout? {
        saved.desks.first { $0.name?.caseInsensitiveCompare(Self.cleanName(name)) == .orderedSame }
    }

    /// Saving under a name that exists brings that desk up to date.
    func saveDesk(named name: String) {
        let name = Self.cleanName(name)
        guard !name.isEmpty else { return }
        load()
        guard outside.isTrusted() else { return outside.notify(text.needsAccess, nil) }
        let displays = outside.displays()
        outside.read { [weak self] live in
            guard let self, self.outside.isAvailable() else { return }
            guard !live.isEmpty, DeskRules.sameArrangement(displays, self.outside.displays()) else {
                return self.outside.notify("There are no windows to save here.", nil)
            }
            var all = self.saved
            let desk = DeskLayout(id: self.desk(named: name)?.id ?? UUID(), name: name, displays: displays, windows: live)
            if let index = all.desks.firstIndex(where: { $0.id == desk.id }) { all.desks[index] = desk } else { all.desks.append(desk) }
            self.store(all)
            self.outside.notify(self.text.saved(name, live.count), nil)
        }
    }

    /// False when another desk has the name.
    @discardableResult
    func rename(_ id: UUID, to name: String) -> Bool {
        let name = Self.cleanName(name)
        var all = saved
        guard !name.isEmpty, let index = all.desks.firstIndex(where: { $0.id == id }),
              desk(named: name).map({ $0.id == id }) ?? true else { return false }
        all.desks[index].name = name
        store(all)
        return true
    }

    func delete(_ id: UUID) {
        var all = saved
        all.desks.removeAll { $0.id == id }
        store(all)
    }

    // MARK: Saved

    private func currentIndex(_ displays: [DeskDisplay]) -> Int? {
        saved.remembered.lastIndex { DeskRules.sameSetup($0.displays, displays) }
    }

    private func remember(_ layout: DeskLayout) {
        var all = saved
        var layout = layout
        layout.windows = Array(layout.windows.prefix(Self.windowLimit))
        if let index = currentIndex(layout.displays) { layout.id = all.remembered.remove(at: index).id }
        all.remembered = (all.remembered + [layout]).suffix(Self.setupLimit)
        store(all)
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        guard let file = outside.file, let data = try? Data(contentsOf: file),
              let found = try? JSONDecoder().decode(Saved.self, from: data) else { return }
        saved = found
    }

    private func store(_ new: Saved) {
        guard new != saved else { return }
        saved = new
        guard let file = outside.file else { return }
        writer.async {
            guard new != Saved() else { return _ = try? FileManager.default.removeItem(at: file) }
            guard let data = try? JSONEncoder().encode(new) else { return }
            PrivateFileStore.createDirectory(at: file.deletingLastPathComponent())
            PrivateFileStore.write(data, to: file)
        }
    }

    /// For tests, and before the app goes away.
    func finishWriting() { writer.sync {} }

    // MARK: The Mac

    private static func currentDisplays() -> [DeskDisplay] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16), count: UInt32 = 0
        guard CGGetActiveDisplayList(16, &ids, &count) == .success else { return [] }
        let screens = NSScreen.screens, main = CGDisplayBounds(CGMainDisplayID())
        return ids.prefix(Int(count)).filter { CGDisplayMirrorsDisplay($0) == kCGNullDirectDisplay }.map { id in
            let frame = CGDisplayBounds(id)
            var visible = frame
            if let screen = screens.first(where: { $0.displayID == id }), screen.frame.size == frame.size {
                visible = CGRect(x: screen.visibleFrame.minX, y: main.height - screen.visibleFrame.maxY,
                                 width: screen.visibleFrame.width, height: screen.visibleFrame.height)
            }
            return DeskDisplay(id: DisplayModeSupport.identity(id) ?? "", model: "\(CGDisplayVendorNumber(id))-\(CGDisplayModelNumber(id))",
                               frame: frame, visible: visible)
        }
    }

    static func owners(_ windows: [DeskShown]) -> [CGWindowID: pid_t] {
        Dictionary(windows.map { ($0.id, $0.pid) }, uniquingKeysWith: { first, _ in first })
    }

    static func windowList(_ option: CGWindowListOption) -> [DeskShown] {
        let list = CGWindowListCopyWindowInfo([option, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.compactMap { window in
            guard (window[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  let id = (window[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  let pid = (window[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  let bounds = window[kCGWindowBounds as String] as? [String: Any],
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { return nil }
            return DeskShown(id: id, pid: pid, frame: frame)
        }
    }
}

/// The windows a person moved while things settled. Read from the threads that move windows.
private final class DeskClaims {
    private let lock = NSLock()
    private var ids: Set<CGWindowID> = []
    private var stopped = false

    var all: Set<CGWindowID> { lock.withLock { ids } }
    func insert(_ id: CGWindowID) { _ = lock.withLock { ids.insert(id) } }
    func clear() { lock.withLock { ids = [] } }
    func leaves(_ id: CGWindowID) -> Bool { lock.withLock { stopped || ids.contains(id) } }
    func start() { lock.withLock { stopped = false } }
    func stop() { lock.withLock { stopped = true } }
}

extension NSRunningApplication {
    var deskIdentity: String? { bundleIdentifier ?? executableURL?.path }
}
