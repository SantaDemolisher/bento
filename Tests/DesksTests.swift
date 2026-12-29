// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
@testable import Bento

/// The expected results were written before the rules they check.
enum DesksTests {
    // Accessibility coordinates: the main display's top left corner is zero.
    private static let big = display("BIG", 0, 0, 2560, 1440)
    private static let small = display("SMALL", 2560, 0, 1920, 1080)
    private static let laptop = display("LAPTOP", 0, 0, 1512, 982)
    private static let dock = [big, small]

    static func run(_ suite: TestSuite) {
        freezing(suite)
        choosing(suite)
        matching(suite)
        placing(suite)
        saving(suite)
        storage(suite)
        service(suite)
        reviewed(suite)
    }

    static func display(_ id: String, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat,
                        model: String? = nil) -> DeskDisplay {
        let frame = CGRect(x: x, y: y, width: width, height: height)
        return DeskDisplay(id: id, model: model ?? id, frame: frame,
                           visible: CGRect(x: x, y: y + 25, width: width, height: height - 25))
    }

    static func window(_ number: CGWindowID, _ app: String, _ title: String, _ x: CGFloat, _ y: CGFloat = 100,
                       _ width: CGFloat = 800, _ height: CGFloat = 600, run: TimeInterval = 1) -> DeskWindow {
        DeskWindow(key: .init(processID: 100, processLaunchTime: run, windowID: number), app: app, title: title,
                   frame: CGRect(x: x, y: y, width: width, height: height))
    }

    // MARK: When saving stops and starts

    private enum Step {
        case event(DeskGuard.Event)
        /// What a look at this moment answers. `away` is a locked screen or another user.
        case look([DeskDisplay], DeskGuard.Decision, away: Bool = false, dragging: Bool = false)
    }

    private static func freezing(_ suite: TestSuite) {
        let alone = [big], none: [DeskDisplay] = []
        let table: [(String, [(TimeInterval, Step)])] = [
            ("nothing happens: saving goes on", [
                (0, .look(dock, .saving)), (900, .look(dock, .saving))]),
            ("dock unplugged, laptop open: laptop windows after five quiet seconds", [
                (0, .event(.displays([laptop]))), (4, .look([laptop], .wait(1))),
                (5, .look([laptop], .finished(restore: true, before: dock)))]),
            ("dock unplugged with the lid shut and no display at all: frozen until one is there", [
                (0, .event(.displays(none))), (60, .look(none, .blocked)), (600, .look(none, .blocked))]),
            ("replugged, both at once", [
                (0, .event(.displays(none))), (60, .event(.displays(dock))), (64, .look(dock, .wait(1))),
                (65, .look(dock, .finished(restore: true, before: dock)))]),
            ("replugged one after the other, eight seconds apart: one restore", [
                (0, .event(.displays(none))), (60, .event(.displays(alone))), (65, .look(alone, .wait(10))),
                (68, .event(.displays(dock))), (70, .look(dock, .wait(3))),
                (73, .look(dock, .finished(restore: true, before: dock))), (80, .look(dock, .saving))]),
            ("only one display comes back: given fifteen seconds for the other", [
                (0, .event(.displays(none))), (60, .event(.displays(alone))), (74, .look(alone, .wait(1))),
                (75, .look(alone, .finished(restore: true, before: dock)))]),
            ("one display taken away, awake: nothing more is coming", [
                (0, .event(.displays(alone))), (5, .look(alone, .finished(restore: true, before: dock)))]),
            ("sleep and wake: frozen while asleep, then five seconds", [
                (0, .event(.sleep(.computer))), (3600, .look(dock, .blocked)), (3601, .event(.wake(.computer))),
                (3602, .look(dock, .wait(4))), (3606, .look(dock, .finished(restore: true, before: dock)))]),
            ("displays off, computer awake: wakes only when both are back", [
                (0, .event(.sleep(.displays))), (1, .event(.sleep(.computer))), (50, .event(.wake(.computer))),
                (60, .look(dock, .blocked)), (61, .event(.wake(.displays))),
                (66, .look(dock, .finished(restore: true, before: dock)))]),
            ("wake with one display slow to return", [
                (0, .event(.sleep(.displays))), (50, .event(.wake(.displays))), (55, .look(alone, .wait(15))),
                (62, .event(.displays(dock))), (67, .look(dock, .finished(restore: true, before: dock)))]),
            ("a wake that was never announced: a click proves someone is there", [
                (0, .event(.sleep(.computer))), (90, .event(.input)), (95, .look(dock, .finished(restore: true, before: dock)))]),
            ("lock and unlock: frozen, nothing to put back", [
                (0, .event(.away)), (30, .look(dock, .blocked, away: true)), (60, .event(.away)),
                (64, .look(dock, .wait(1))), (65, .look(dock, .finished(restore: false, before: dock)))]),
            ("another user, and the dock came and went meanwhile", [
                (0, .event(.away)), (10, .event(.displays([laptop]))), (20, .event(.displays(dock))),
                (90, .look(dock, .blocked, away: true)), (100, .event(.away)),
                (105, .look(dock, .finished(restore: true, before: dock)))]),
            ("a change nobody announced is noticed on looking", [
                (0, .look([laptop], .wait(5))), (5, .look([laptop], .finished(restore: true, before: dock)))]),
            ("a window is being dragged: wait for the button", [
                (0, .event(.displays([laptop]))), (5, .look([laptop], .wait(0.5), dragging: true)),
                (5.5, .look([laptop], .finished(restore: true, before: dock)))]),
            ("a click alone never freezes", [(0, .event(.input)), (1, .look(dock, .saving))]),
        ]
        for (name, steps) in table {
            var state = DeskGuard(displays: dock, at: -100)
            _ = state.decide(displays: dock, isAway: false, isDragging: false, remembered: [dock], at: -50)
            for (time, step) in steps {
                switch step {
                case .event(let event): state.note(event, at: time)
                case let .look(displays, expected, away, dragging):
                    let decision = state.decide(displays: displays, isAway: away, isDragging: dragging,
                                                remembered: [dock], at: time)
                    suite.expect(decision == expected, "\(name), at \(time): \(decision), not \(expected)")
                    suite.expect(state.isFrozen == (expected != .saving && !expected.isFinished), "\(name): frozen at \(time)")
                }
            }
        }
        var fresh = DeskGuard(displays: dock, at: 0)
        suite.expect(fresh.isFrozen && fresh.decide(displays: dock, isAway: false, isDragging: false, remembered: [], at: 5)
            == .finished(restore: false, before: dock), "Bento starts frozen, and never restores just because it opened")
    }

    // MARK: Which arrangement

    private static func choosing(_ suite: TestSuite) {
        let desk = DeskLayout(displays: dock, windows: []), away = DeskLayout(displays: [laptop], windows: [])
        let bigLow = display("BIG", 0, 0, 1920, 1080), left = display("SMALL", -1920, 0, 1920, 1080)
        let newIDs = [display("X", 0, 0, 2560, 1440, model: "BIG"), display("Y", 2560, 0, 1920, 1080, model: "SMALL")]
        let other = [display("X", 0, 0, 2560, 1440, model: "SCHOOL"), small]
        let table: [(String, [DeskDisplay], before: [DeskDisplay], DeskLayout?)] = [
            ("the same displays", dock, [laptop], desk),
            ("the laptop alone", [laptop], dock, away),
            ("only one of two came back: neither arrangement is its own", [big], [laptop], nil),
            ("moved to the other side in System Settings", [big, left], dock, desk),
            ("a resolution changed by hand is a new setup", [bigLow, small], dock, nil),
            ("came back at another resolution", [bigLow, small], [laptop], desk),
            ("same models under new ids", newIDs, [laptop], desk),
            ("another display of the same size", other, [laptop], nil),
        ]
        for (name, displays, before, expected) in table {
            suite.expect(DeskRules.pick([desk, away], for: displays, before: before)?.id == expected?.id, "choosing: \(name)")
        }
    }

    // MARK: Which window is which

    private static func matching(_ suite: TestSuite) {
        typealias W = DeskWindow
        func saved(_ n: CGWindowID, _ app: String, _ title: String, _ x: CGFloat) -> W { window(n, app, title, x) }
        func now(_ n: CGWindowID, _ app: String, _ title: String, run: TimeInterval = 1) -> W { window(n, app, title, 0, 300, run: run) }
        // Each result: the window's number and the x it goes to.
        let table: [(String, [W], [W], [CGWindowID: CGFloat])] = [
            ("two windows with one title are told apart by number",
             [saved(1, "term", "zsh", 100), saved(2, "term", "zsh", 900)], [now(2, "term", "zsh"), now(1, "term", "zsh")], [1: 100, 2: 900]),
            ("titles changed, same windows",
             [saved(1, "web", "Mail", 100), saved(2, "web", "News", 900)], [now(1, "web", "News"), now(2, "web", "Maps")], [1: 100, 2: 900]),
            ("relaunched: by title, whatever the order",
             [saved(1, "web", "Mail", 100), saved(2, "web", "News", 900)],
             [now(8, "web", "News", run: 2), now(9, "web", "Mail", run: 2)], [9: 100, 8: 900]),
            ("relaunched and one title changed: titles first, the rest in order",
             [saved(1, "web", "Mail", 100), saved(2, "web", "News", 900)],
             [now(8, "web", "News", run: 2), now(9, "web", "Maps", run: 2)], [9: 100, 8: 900]),
            ("relaunched with the same number by chance",
             [saved(1, "web", "Mail", 100), saved(2, "web", "News", 900)],
             [now(1, "web", "News", run: 2), now(2, "web", "Mail", run: 2)], [2: 100, 1: 900]),
            ("two windows with one title, relaunched: in order",
             [saved(1, "term", "zsh", 100), saved(2, "term", "zsh", 900)],
             [now(9, "term", "zsh", run: 2), now(8, "term", "zsh", run: 2)], [8: 100, 9: 900]),
            ("untitled windows are matched in order",
             [saved(1, "app", "", 100), saved(2, "app", "", 900)], [now(8, "app", "", run: 2)], [8: 100]),
            ("more windows than saved: the extra one stays",
             [saved(1, "web", "Mail", 100)], [now(1, "web", "Mail"), now(5, "web", "New")], [1: 100]),
            ("fewer windows than saved",
             [saved(1, "web", "Mail", 100), saved(2, "web", "News", 900)], [now(2, "web", "News")], [2: 900]),
            ("an app that isn't running, and one that wasn't saved",
             [saved(1, "web", "Mail", 100)], [now(3, "notes", "Mail")], [:]),
            ("nothing saved", [], [now(3, "notes", "Mail")], [:]),
        ]
        for (name, saved, live, expected) in table {
            let plan = DeskRules.plan(DeskLayout(displays: dock, windows: saved), live: live, alive: [:], on: dock, claimed: [])
            let moves = Dictionary(uniqueKeysWithValues: plan.moves.map { ($0.window.key.windowID, $0.target.minX) })
            suite.expect(moves == expected, "matching: \(name): \(moves)")
        }
        let layout = DeskLayout(displays: dock, windows: [saved(1, "web", "Mail", 100), saved(2, "web", "News", 900)])
        let claimed = DeskRules.plan(layout, live: [now(1, "web", "Mail"), now(5, "web", "Maps")], alive: [:], on: dock, claimed: [1])
        suite.expect(claimed.moves.map(\.window.key.windowID) == [5], "a window the person moved is theirs, and its place isn't given away")
        suite.expect(claimed.layout.windows.first?.frame.minY == 300, "and where they put it is what is remembered")
        let still = DeskRules.plan(layout, live: layout.windows, alive: [:], on: dock, claimed: [])
        suite.expect(still.moves.isEmpty, "windows already in place are not touched")
    }

    // MARK: Where it goes

    private static func placing(_ suite: TestSuite) {
        func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect { CGRect(x: x, y: y, width: w, height: h) }
        let left = display("SMALL", -1920, 0, 1920, 1080)
        let half = display("BIG", 0, 0, 1280, 720)
        var dockShown = small
        dockShown.visible.size.height -= 80
        let twins = [display("T1", 0, 0, 1920, 1080, model: "T"), display("T2", 1920, 0, 1920, 1080, model: "T")]
        let same = [display("T", 0, 0, 1920, 1080), display("T", 1920, 0, 1920, 1080)]
        let sameSwapped = [display("T", 1920, 0, 1920, 1080), display("T", 0, 0, 1920, 1080)]
        let renamed = [display("N2", 1920, 0, 1920, 1080, model: "T"), display("N1", 0, 0, 1920, 1080, model: "T")]
        let table: [(String, from: [DeskDisplay], to: [DeskDisplay], CGRect, CGRect)] = [
            ("the same displays", dock, dock, rect(2600, 50, 800, 600), rect(2600, 50, 800, 600)),
            ("a display now on the other side", dock, [big, left], rect(2600, 50, 800, 600), rect(-1880, 50, 800, 600)),
            ("the Dock now shows there: same resolution, same place", dock, [big, dockShown],
             rect(2560, 25, 1920, 1055), rect(2560, 25, 1920, 1055)),
            ("half the resolution: scaled to the space there is", dock, [half, small],
             rect(1280, 25, 1280, 1415), rect(640, 25, 640, 695)),
            ("its display is missing: scaled onto the main one", dock, [laptop],
             rect(2560, 25, 1920, 1055), rect(0, 25, 1512, 957)),
            ("two identical displays keep their windows apart", twins, twins, rect(2000, 50, 800, 600), rect(2000, 50, 800, 600)),
            ("identical displays that share one id: by position", same, sameSwapped, rect(2000, 50, 800, 600), rect(2000, 50, 800, 600)),
            ("identical displays with new ids: by position", twins, renamed, rect(2000, 50, 800, 600), rect(2000, 50, 800, 600)),
        ]
        for (name, from, to, frame, expected) in table {
            let result = DeskRules.moved(frame, from: from, to: to)
            suite.expect(result == expected, "placing: \(name): \(result)")
        }
        let target = rect(100, 100, 800, 600)
        suite.expect(DeskRules.landed(rect(100, 100, 800, 600), at: target), "landed")
        suite.expect(DeskRules.landed(rect(101, 99, 640, 480), at: target), "one that refuses to resize has still gone back to its place")
        suite.expect(!DeskRules.landed(rect(400, 100, 800, 600), at: target), "one that refuses to move has not")
        let list = [window(7, "a", "", 0, 0, 300, 300), window(8, "b", "", 0, 0, 900, 900)]
        func bounds(_ windows: [DeskWindow]) -> [DeskShown] { windows.map(\.shown) }
        var after = list
        after[0].frame.origin.x = 50
        after[1].frame.origin.x = 70
        suite.expect(DeskRules.dragged(at: CGPoint(x: 10, y: 10), down: bounds(list), up: bounds(after)) == 7,
                     "the front window under the pointer was dragged; macOS moved the other")
        suite.expect(DeskRules.dragged(at: CGPoint(x: 10, y: 10), down: bounds(list), up: bounds(list)) == nil, "a click drags nothing")
    }

    // MARK: What a save keeps

    private static func saving(_ suite: TestSuite) {
        let old = [window(1, "web", "Mail", 100), window(2, "notes", "List", 900)]
        func save(_ live: [DeskWindow], alive ids: Set<CGWindowID>, running: Set<String>,
                  _ held: inout [CGWindowID: DeskHold]) -> [CGWindowID: CGFloat] {
            let alive = Dictionary(uniqueKeysWithValues: ids.map { ($0, pid_t(100)) })
            return Dictionary(uniqueKeysWithValues: DeskRules.merged(old, live: live, alive: alive, running: running, held: &held)
                .map { ($0.key.windowID, $0.frame.minX) })
        }
        var none: [CGWindowID: DeskHold] = [:]
        let moved = window(1, "web", "Mail", 500)
        suite.expect(save([moved], alive: [1, 2], running: ["web", "notes"], &none) == [1: 500, 2: 900],
                     "a window on another Space, hidden, or in a stuck app keeps its saved place")
        suite.expect(save([moved], alive: [1], running: ["web", "notes"], &none) == [1: 500], "a closed window is forgotten")
        suite.expect(save([moved], alive: [1], running: ["web"], &none) == [1: 500, 2: 900], "an app that quit keeps its places")
        suite.expect(save([window(3, "notes", "New", 40)], alive: [3], running: ["notes", "web"], &none) == [3: 40],
                     "a reopened app's windows replace the ones it had")

        var held = [CGWindowID(1): DeskHold(wanted: old[0].frame, left: nil)]
        let scrambled = window(1, "web", "Mail", 5)
        suite.expect(save([scrambled], alive: [1, 2], running: ["web"], &held)[1] == 100 && held[1]?.left == scrambled.frame,
                     "one that could not be put back keeps its good place when it is first seen")
        suite.expect(save([scrambled], alive: [1, 2], running: ["web"], &held)[1] == 100, "and as long as nobody moves it")
        suite.expect(save([window(1, "web", "Mail", 700)], alive: [1, 2], running: ["web"], &held)[1] == 700 && held.isEmpty,
                     "until the person does")
    }

    // MARK: Privacy and names

    private static func storage(_ suite: TestSuite) {
        suite.expect(Defaults.registeredDefaults[DefaultsKey.desksRemember] as? Bool == false, "remembering is off until asked for")
        suite.expect(DeskCommands.name(in: "save desk  School  work") == "School work", "the name is the rest of the words")
        suite.expect(DeskCommands.name(in: "Save Desk") == nil && DeskCommands.name(in: "save desktop picture now") == nil, "no name, no row")
        let text = DeskStrings()
        suite.expect(text.restored(9, name: nil, refused: []) == "9 windows put back", "notice")
        suite.expect(text.restored(1, name: "School", refused: ["Preview", "Preview"])
            == "School: 1 window put back. 2 windows wouldn’t move (Preview)", "notice with refusals")
        suite.expect(text.restored(0, name: nil, refused: []) == "Every window is already in place", "nothing to do")
        suite.expect(text.restored(0, name: nil, refused: ["Preview"]) == "1 window wouldn’t move (Preview)", "only refusals")
    }

    // MARK: The service, on a Mac made of variables

    private final class FakeMac {
        var displays = dock, windows: [DeskWindow] = [], time: TimeInterval = 0
        var stubborn: Set<CGWindowID> = [], away = false, notices: [String] = [], undo: (() -> Void)?
        var hidden: [DeskWindow] = [], fullScreen: Set<CGWindowID> = []
        var beforePlacing: (() -> Void)?
        var trusted = true, available = true, reads = 0
        let defaults = UserDefaults(suiteName: "com.sachinmitra.bento.tests.desks-\(UUID())")!
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("desks-\(UUID())/desks.json")
        lazy var service = DeskService(outside: outside)

        private var outside: DeskService.Outside {
            var outside = DeskService.Outside()
            outside.defaults = defaults
            outside.file = file
            outside.isAvailable = { [unowned self] in available }
            outside.isTrusted = { [unowned self] in trusted }
            outside.isAway = { [unowned self] in away }
            outside.isDragging = { false }
            outside.now = { [unowned self] in time }
            outside.displays = { [unowned self] in displays }
            outside.inView = { [unowned self] in windows.map(\.shown) }
            outside.alive = { [unowned self] in DeskRules.owners(windows + hidden) }
            outside.running = { [unowned self] in Set((windows + hidden).map(\.app)) }
            outside.read = { [unowned self] done in reads += 1; done(windows.filter { !fullScreen.contains($0.key.windowID) }) }
            outside.place = { [unowned self] moves, _, leave, done in
                beforePlacing?()
                done(moves.map { move in
                    let index = windows.firstIndex { $0.key == move.window.key }!, id = move.window.key.windowID
                    if leave(id) || windows[index].frame != move.window.frame {
                        return DeskPlaced(window: move.window, frame: windows[index].frame, outcome: .left)
                    }
                    if stubborn.contains(id) { return DeskPlaced(window: move.window, frame: windows[index].frame, outcome: .refused, appName: "Stuck") }
                    windows[index].frame = move.target
                    return DeskPlaced(window: move.window, frame: move.target, outcome: .landed)
                })
            }
            outside.notify = { [unowned self] message, undo in notices.append(message); self.undo = undo }
            return outside
        }

        deinit { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }

        func wait(_ seconds: TimeInterval) { time += seconds; service.check() }
        func saveNow() { time += 301; service.save() }
        func change(to displays: [DeskDisplay], scrambling: Bool = true) {
            self.displays = displays
            if scrambling { for index in windows.indices { windows[index].frame = CGRect(x: 5, y: 30, width: 700, height: 500) } }
            service.note(.displays(displays))
        }
        func start() {
            defaults.set(true, forKey: DefaultsKey.desksRemember)
            service.syncWithPreferences()
            wait(5)
            saveNow()
        }
        var places: [CGFloat] { windows.map(\.frame.minX) }
        func remembered(_ displays: [DeskDisplay]) -> [CGFloat]? {
            service.saved.remembered.last { DeskRules.sameSetup($0.displays, displays) }?.windows.map(\.frame.minX)
        }
    }

    private static func mac() -> FakeMac {
        let mac = FakeMac()
        mac.windows = [window(1, "web", "Secret plan", 100), window(2, "notes", "List", 2700)]
        mac.start()
        return mac
    }

    /// What two reviewers found by reading.
    private static func reviewed(_ suite: TestSuite) {
        let full = big.frame
        for (name, frame) in [("full screen", full), ("in Stage Manager's strip", CGRect(x: 0, y: 300, width: 120, height: 90))] {
            let m = mac(), good = m.windows[0].frame
            m.windows[0].frame = frame
            m.fullScreen = [1]
            m.service.note(.away)
            suite.expect(m.service.saved.remembered.last?.windows.first { $0.key.windowID == 1 }?.frame == good,
                         "locking with a window \(name) keeps its good place")
        }

        // Window 1 is on another Space, or minimized, when a new one of its app is in view.
        var m = mac()
        m.change(to: [laptop])
        m.hidden = [m.windows[0]]
        m.windows[0] = window(9, "web", "New", 40)
        m.change(to: dock, scrambling: false)
        m.wait(5)
        suite.expect(m.windows[0].frame.minX == 40, "a new window doesn't take the place of one that still exists")
        suite.expect(m.service.saved.remembered.last?.windows.first { $0.key.windowID == 1 }?.frame.minX == 100, "which stays remembered")
        m = mac()
        m.change(to: [laptop])
        m.windows[0] = window(9, "web", "New", 40)
        m.change(to: dock)
        m.wait(5)
        suite.expect(m.places == [100, 2700], "a closed window's place is free for the next one")

        // A desk opened while things settle, and Undo.
        m = mac()
        m.service.saveDesk(named: "School")
        m.windows[0].frame.origin.x = 300
        m.saveNow()
        m.windows.append(window(3, "music", "Songs", 1500))
        m.saveNow()
        m.change(to: [laptop])
        m.change(to: dock)
        m.wait(2)
        m.service.open(m.service.saved.desks[0])
        suite.expect(m.places == [100, 2700, 5], "the desk opens at once")
        m.wait(5)
        suite.expect(m.places == [100, 2700, 1500], "the restore leaves the desk alone and still puts the rest back")
        m = mac()
        m.change(to: [laptop])
        m.change(to: dock)
        m.wait(2)
        m.service.putBack()
        m.service.undo()
        m.wait(5)
        suite.expect(m.places == [5, 5], "what was undone while things settled stays undone")
        m = mac()
        m.service.saveDesk(named: "School")
        m.change(to: [big])
        m.wait(2)
        m.service.open(m.service.saved.desks[0])
        m.change(to: dock)
        m.wait(5)
        suite.expect(m.places == [100, 2700], "displays changing after that are a new question")

        m = mac()
        m.stubborn = [2]
        m.change(to: [laptop])
        m.change(to: dock)
        m.wait(2)
        m.service.putBack()
        m.wait(5)
        m.saveNow()
        suite.expect(m.remembered(dock)?.sorted() == [100, 2700], "one that refuses while things settle keeps its good place")

        // Out of view through a plain sleep, and moved by the person before it is seen again.
        m = mac()
        m.hidden = [m.windows.removeLast()]
        m.service.note(.sleep(.computer))
        m.service.note(.wake(.computer))
        m.wait(5)
        m.windows += m.hidden
        m.windows[1].frame.origin.x = 700
        m.saveNow()
        suite.expect(m.remembered(dock)?.sorted() == [100, 700], "sleep alone holds no old place")
        for bySnap in [false, true] {
            m = mac()
            m.change(to: [laptop])
            m.change(to: dock)
            m.hidden = [m.windows.removeLast()]
            m.wait(5)
            m.windows = m.hidden + m.windows
            m.service.clicked(isDown: true, at: CGPoint(x: 10, y: 35))
            m.windows[0].frame.origin.x = 700
            if bySnap { m.service.personMoved(2) } else { m.service.clicked(isDown: false, at: .zero) }
            m.saveNow()
            suite.expect(m.remembered(dock)?.sorted() == [100, 700], "a window the person moved is no longer held, by snap: \(bySnap)")
        }
        m = mac()
        m.change(to: [laptop])
        m.change(to: dock)
        m.hidden = [m.windows.removeLast()]
        m.wait(5)
        m.service.note(.sleep(.computer))
        m.service.note(.wake(.computer))
        m.wait(5)
        m.windows += m.hidden
        m.saveNow()
        suite.expect(m.remembered(dock)?.sorted() == [100, 2700], "a sleep in between doesn't forget what docking scrambled")

        // Saving waits for a quiet moment.
        m = FakeMac()
        m.defaults.set(true, forKey: DefaultsKey.desksRemember)
        m.service.syncWithPreferences()
        m.wait(5)
        let first = m.service.saveSoon
        m.time += 1.9
        m.service.personMoved(1)
        suite.expect(first?.isValid == false && (m.service.saveSoon?.fireDate.timeIntervalSinceNow ?? 0) > 1.5, "another move starts the wait again")
        m.time += 8
        m.service.personMoved(1)
        suite.expect((m.service.saveSoon?.fireDate.timeIntervalSinceNow ?? 9) < 0.5, "but not for ever")

        // After a restart another app's window has Mail's old id.
        m = mac()
        m.windows[0] = DeskWindow(key: .init(processID: 200, processLaunchTime: 9, windowID: 1), app: "files", title: "",
                                  frame: m.windows[0].frame.offsetBy(dx: 900, dy: 0))
        m.service.note(.away)
        suite.expect(m.remembered(dock)?.sorted() == [100, 2700], "a reused window id says nothing about the old window")

        func source(_ path: String) -> String { (try? String(contentsOfFile: "Sources/Bento/Services/" + path, encoding: .utf8)) ?? "" }
        suite.expect(source("WindowMaximizer.swift").components(separatedBy: "DeskService.shared.personMoved(target.windowID)").count == 3,
                     "Bento's green button tells Desks when it starts and when it is done")
        suite.expect(source("CommandBar/CommandBarService.swift").contains("!hiddenCache.contains(DeskCommands.saveID)"),
                     "hiding Save Desk hides the typed row too")
        let defaults = UserDefaults(suiteName: "com.sachinmitra.bento.tests.desks-\(UUID())")!
        AppFeature.windowLayout.enableOnFirstInstall(in: defaults, savedValues: [DefaultsKey.desksRemember: true])
        suite.expect(defaults.object(forKey: DefaultsKey.windowLayoutShortcutsEnabled) as? Bool != true, "Desks counts as a choice already made")
    }

    private static func service(_ suite: TestSuite) {
        // The owner's case: unplugged, then the two displays return eight seconds apart.
        var m = mac()
        suite.expect(m.remembered(dock) == [100, 2700], "windows are remembered")
        m.change(to: [])
        m.service.save()
        m.wait(60)
        m.change(to: [big])
        m.wait(8)
        m.service.save()
        suite.expect(m.remembered(dock) == [100, 2700] && m.remembered([big]) == nil, "nothing scrambled is saved on the way")
        m.change(to: dock)
        m.wait(4)
        m.service.save()
        suite.expect(m.remembered(dock) == [100, 2700], "the same displays are back, but still scrambled: not saved")
        suite.expect(m.places == [5, 5] && m.notices.isEmpty, "nothing moves until macOS is done")
        m.wait(1)
        suite.expect(m.places == [100, 2700] && m.notices == ["2 windows put back"], "one restore, one notice")
        m.wait(60)
        suite.expect(m.notices.count == 1, "and only one")
        m.undo?()
        suite.expect(m.places == [5, 5], "Undo puts everything back")

        m = mac()
        m.change(to: [big])
        m.wait(5)
        m.saveNow()
        m.windows[0].frame.origin.x = 40
        m.saveNow()
        suite.expect(m.remembered([big]) == [40, 5] && m.remembered(dock) == [100, 2700], "each setup has its own memory")

        m = mac()
        m.change(to: [big])
        m.change(to: dock)
        m.wait(2)
        m.service.clicked(isDown: true, at: CGPoint(x: 10, y: 35))
        m.windows[0].frame.origin.x = 555
        m.service.clicked(isDown: false, at: .zero)
        m.wait(5)
        suite.expect(m.places == [555, 2700], "a window moved while things settle is the person's")
        m.saveNow()
        suite.expect(m.remembered(dock)?.sorted() == [555, 2700], "and stays where they put it")

        m = mac()
        m.stubborn = [2]
        m.change(to: [laptop])
        m.change(to: dock)
        m.wait(5)
        suite.expect(m.notices == ["1 window put back. 1 window wouldn’t move (Stuck)"], "one that refuses is named")
        m.saveNow()
        suite.expect(m.remembered(dock)?.sorted() == [100, 2700], "and its good place is not lost")

        m = mac()
        m.change(to: [laptop])
        m.change(to: dock)
        m.hidden = [m.windows.removeLast()]
        m.wait(5)
        m.windows += m.hidden
        m.saveNow()
        suite.expect(m.remembered(dock)?.sorted() == [100, 2700], "a window first seen later, still scrambled, keeps its good place")

        m = mac()
        m.change(to: [laptop])
        m.change(to: dock)
        m.beforePlacing = { [unowned m] in m.beforePlacing = nil; m.change(to: [big]) }
        m.wait(5)
        suite.expect(m.notices.isEmpty && m.remembered(dock) == [100, 2700], "displays changing in the middle stops it, and nothing is saved")
        m.change(to: dock)
        m.wait(5)
        suite.expect(m.places == [100, 2700], "the next quiet moment puts them back")

        m = mac()
        m.windows[0].frame.origin.x = 333
        m.service.note(.sleep(.computer))
        m.windows[1].frame.origin.x = 0
        m.service.note(.wake(.computer))
        m.wait(5)
        suite.expect(m.places == [333, 2700], "a move made just before sleep still counts, macOS's during sleep does not")

        m = mac()
        m.service.note(.away)
        m.away = true
        m.windows[0].frame.origin.x = 0
        m.wait(60)
        m.service.save()
        suite.expect(m.remembered(dock) == [100, 2700], "nothing is saved while locked")
        m.away = false
        m.service.note(.away)
        m.wait(5)
        suite.expect(m.places == [0, 2700] && m.notices.isEmpty, "unlocking alone moves nothing")

        // Off means off, and titles go with it.
        m = mac()
        m.service.saveDesk(named: "School")
        m.service.finishWriting()
        let onDisk = { (try? String(contentsOf: m.file, encoding: .utf8)) ?? "" }
        suite.expect(onDisk().contains("Secret plan") && m.service.isRunning && !m.service.observers.isEmpty, "saved privately while on")
        let mode = (try? FileManager.default.attributesOfItem(atPath: m.file.path))?[.posixPermissions] as? Int
        suite.expect(mode == 0o600, "only this user can read it")
        m.trusted = false
        m.service.syncWithPreferences()
        suite.expect(!m.service.isRunning && m.remembered(dock) != nil, "without Accessibility nothing is watched, and nothing is lost")
        m.trusted = true
        m.defaults.set(false, forKey: DefaultsKey.desksRemember)
        m.service.syncWithPreferences()
        let reads = m.reads
        m.saveNow()
        m.change(to: [laptop])
        m.wait(60)
        suite.expect(!m.service.isRunning && m.service.observers.isEmpty && m.reads == reads, "off means no watching")
        suite.expect(m.service.saved.remembered.isEmpty && m.service.saved.desks.count == 1, "off deletes what was remembered, not desks")

        m = mac()
        m.service.saveDesk(named: "School")
        let kept = m.service.saved
        m.available = false
        m.service.syncWithPreferences()
        suite.expect(!m.service.isRunning && m.service.saved == kept, "without Window Layout nothing runs, and everything waits for its return")

        // Named desks work with remembering off.
        m = FakeMac()
        m.windows = [window(1, "web", "Mail", 2700)]
        m.service.saveDesk(named: " School ")
        m.windows[0].frame.origin.x = 0
        m.service.open(m.service.saved.desks[0])
        suite.expect(m.places == [2700] && m.notices.last == "School: 1 window put back", "a desk opens")
        m.windows[0].frame.origin.x = 100
        m.service.saveDesk(named: "school")
        suite.expect(m.service.saved.desks.count == 1 && m.service.saved.desks[0].windows[0].frame.minX == 100, "the same name updates it")
        m.service.saveDesk(named: "Coding")
        let ids = m.service.saved.desks.map(\.id)
        suite.expect(!m.service.rename(ids[1], to: "SCHOOL") && m.service.rename(ids[1], to: "Work"), "two desks can't share a name")
        m.service.finishWriting()
        let reopened = FakeMac()
        try? FileManager.default.createDirectory(at: reopened.file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.copyItem(at: m.file, to: reopened.file)
        reopened.service.syncWithPreferences()
        suite.expect(reopened.service.saved == m.service.saved, "desks survive a restart")
    }
}

private extension DeskWindow {
    var shown: DeskShown { DeskShown(id: key.windowID, pid: key.processID, frame: frame) }
}
