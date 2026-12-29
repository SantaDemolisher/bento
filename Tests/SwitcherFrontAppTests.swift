// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import Carbon.HIToolbox
@testable import Bento

/// A switcher over a test desktop, driven the way its event tap drives it.
final class SwitcherRig {
    let desktop: SwitcherDesktop
    let inventory = SwitcherWindowInventory()
    let switcher: AppSwitcher
    /// The hotkeys that stand in under secure input.
    final class HotKeys {
        var live: [Int: GlobalShortcut] = [:]
        var refuses: (GlobalShortcut) -> Bool = { _ in false }
        var guardsQuit: Bool { live.values.contains { $0.keyCode == UInt32(kVK_ANSI_Q) } }
    }
    let hotKeys = HotKeys()
    final class Panel: SwitcherSurface {
        private(set) var isVisible = false
        var isUnderPointer = true
        private(set) var size = CGSize.zero
        func show(_ size: CGSize, on screen: CGRect, hasShadow: Bool) { (isVisible, self.size) = (true, size) }
        func resize(_ size: CGSize, on screen: CGRect, hasShadow: Bool, animated: Bool) { self.size = size }
        func hide() { isVisible = false }
    }
    let panel = Panel()
    /// An event tap that hears only what a test routes.
    final class Tap: SwitcherTap {
        let onStart: (Bool) -> Void
        var isLive = true
        var isInstalled = true
        var canEnable = true
        private(set) var enables = 0
        init(onStart: @escaping (Bool) -> Void) { self.onStart = onStart }
        func enable() -> Bool {
            enables += 1
            return canEnable
        }
        func perform(_ work: @escaping () -> Void) -> Bool {
            if isInstalled { work() }
            return isInstalled
        }
        func stop() { (isLive, isInstalled) = (false, false) }
    }
    final class System {
        var taps: [Tap] = []
        var takenOver: [Set<Int32>] = []
    }
    let system = System()
    let secureInput: SwitcherSecureInputHotKeys
    var tracker: WindowUseTracker { WindowUseTracker.shared }

    /// Runs `body` once the inventory has listed what `arrange` put on the desktop.
    static func use(_ arrange: (SwitcherDesktop) -> Void, _ body: (SwitcherRig) -> Void) {
        // Bento's own windows are asked for while a list is made.
        _ = NSApplication.shared
        SwitcherDesktop.use { desktop in
            desktop.defaults.set(true, forKey: DefaultsKey.switcherSimpleMode)
            desktop.defaults.set("off", forKey: DefaultsKey.switcherWindowlessApps)
            arrange(desktop)
            let rig = SwitcherRig(desktop)
            body(rig)
            rig.inventory.stop()
        }
    }

    private init(_ desktop: SwitcherDesktop) {
        self.desktop = desktop
        let shortcuts = SwitcherShortcuts(allWindows: .switcherAllWindowsDefault)
        var registrar = SwitcherSecureInputHotKeys.Registrar()
        registrar.add = { [hotKeys] shortcut, id in
            guard !hotKeys.refuses(shortcut) else { return nil }
            hotKeys.live[Int(id.signature) << 8 | Int(id.id)] = shortcut
            return OpaquePointer(bitPattern: Int(id.signature) << 8 | Int(id.id))
        }
        registrar.remove = { [hotKeys] in hotKeys.live[Int(bitPattern: $0)] = nil }
        registrar.listen = { _ in true }
        secureInput = SwitcherSecureInputHotKeys(registrar: registrar)
        switcher = AppSwitcher(testing: inventory, panel: panel, system: SwitcherSystem(
            makeTap: { [system] _, onStart in
                system.taps.append(Tap(onStart: onStart))
                return system.taps.last!
            }, nativeShortcuts: {
                [LiveSystemShortcut(id: 1, shortcut: .switcherDefault, enabled: true),
                 LiveSystemShortcut(id: 2, shortcut: .init(keyCode: Int64(kVK_Tab), modifiers: [.command, .shift]),
                                    enabled: true)]
            }, takeOverNativeKeys: { [system] in system.takenOver.append($0) }),
            shortcuts: shortcuts, hotKeys: secureInput)
        secureInput.register(shortcuts.secureInputHotKeys)
        tracker.startRecording(frontmostPID: desktop.frontmost)
        inventory.start(events: false)
        desktop.settle()
    }

    // MARK: Input

    private static func event(_ code: Int, _ text: String, _ flags: CGEventFlags, isRepeat: Bool) -> CGEvent {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: true)!
        event.flags = flags
        event.setIntegerValueField(.keyboardEventAutorepeat, value: isRepeat ? 1 : 0)
        event.keyboardSetUnicodeString(stringLength: text.utf16.count, unicodeString: Array(text.utf16))
        return event
    }

    /// Whether the switcher kept the key for itself.
    @discardableResult
    func press(_ shortcut: GlobalShortcut, reversed: Bool = false, isRepeat: Bool = false,
               isReplay: Bool = false) -> Bool {
        let flags = shortcut.modifiers.cgFlags.union(reversed ? .maskShift : [])
        return switcher.route(.keyDown, Self.event(Int(shortcut.keyCode), "", flags, isRepeat: isRepeat),
                              isReplay: isReplay) == nil
    }

    @discardableResult
    func key(_ code: Int, _ text: String = "", flags: CGEventFlags = .maskCommand, isRepeat: Bool = false,
             target: pid_t = 0) -> Bool {
        let event = Self.event(code, text, flags, isRepeat: isRepeat)
        event.setIntegerValueField(.eventTargetUnixProcessID, value: Int64(target))
        return switcher.route(.keyDown, event) == nil
    }

    func escape() { key(kVK_Escape) }

    @discardableResult
    func hold(_ flags: CGEventFlags) -> Bool {
        let event = CGEvent(source: nil)!
        event.type = .flagsChanged
        event.flags = flags
        return switcher.route(.flagsChanged, event) == nil
    }

    func release() { hold([]) }

    @discardableResult
    func click(_ type: CGEventType = .leftMouseDown, _ button: CGMouseButton = .left) -> Bool {
        switcher.route(type, CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: desktop.pointer,
                                     mouseButton: button)!) == nil
    }

    /// Turns the switcher on in its settings, with a tap that the system accepts or refuses.
    func turnOn(accepted: Bool = true) {
        for key in [AppFeature.switcher.availabilityKey, DefaultsKey.switcherEnabled] {
            desktop.defaults.set(true, forKey: key)
        }
        switcher.syncWithPreferences()
        system.taps.last?.onStart(accepted)
    }

    func open(_ shortcut: GlobalShortcut) {
        press(shortcut)
        desktop.settle()
    }

    /// Presses and lets go before the switcher had time to do anything.
    func flick(_ shortcut: GlobalShortcut) {
        press(shortcut)
        release()
        desktop.settle()
    }

    // MARK: The desktop

    /// The front app opens a window, in front unless told otherwise.
    func openWindow(_ id: CGWindowID, owner: pid_t = 10, behind: Bool = false,
                    _ change: (inout SwitcherDesktop.Window) -> Void = { _ in }) {
        var window = SwitcherDesktop.Window(id: id, owner: owner, title: "Window \(id)")
        change(&window)
        desktop.windows.insert(window, at: behind ? min(1, desktop.windows.count) : 0)
        if !behind { desktop.apps[desktop.frontmost ?? owner]?.focused = id }
    }

    /// The focus watcher hears about a window of the front app.
    func observe(_ ids: CGWindowID...) {
        for id in ids { tracker.recordObservedFocus(windowID: id, pid: desktop.frontmost ?? 0) }
    }

    /// A background scan that knows only these windows.
    func reconcile(_ ids: CGWindowID...) {
        tracker.reconcile(existingWindows: Set(ids), frontToBack: .init(windows: ids, apps: [10]),
                          running: Set(desktop.apps.keys), revision: tracker.historyRevision)
    }

    // MARK: What happened

    /// The windows brought forward so far, in order.
    var fronted: [CGWindowID] {
        desktop.log.filter { $0.hasPrefix("front ") }.compactMap { CGWindowID($0.dropFirst(6)) }
    }
    var listed: [String] { switcher.windows.map(\.id) }
    var selected: CGWindowID? {
        switcher.windows.indices.contains(switcher.selectedIndex)
            ? switcher.windows[switcher.selectedIndex].windowID : nil
    }
    var ownsKeyboard: Bool { switcher.keyboardInputOwnership.isOwned }
    /// How often the front app was asked for its windows.
    var frontAppReads: Int { desktop.reads.filter { $0 == "AXWindows of app 10" }.count }
}

/// The window shortcut switches inside the front app, which can have opened,
/// focused or closed a window that neither the window list nor the focus
/// watcher has heard of yet.
enum SwitcherFrontAppTests {
    private typealias Step = (SwitcherRig) -> Void

    static func run(_ suite: TestSuite) {
        freshWindowChecks(suite)
        abandonedPressChecks(suite)
        repeatChecks(suite)
        openPanelChecks(suite)
        originChecks(suite)
        selectionChecks(suite)
        replayChecks(suite)
    }

    /// Editor has window 2 with the keyboard in front of window 1.
    private static func rig(observed: [CGWindowID] = [1, 2], _ arrange: (SwitcherDesktop) -> Void = { _ in },
                            _ body: Step) {
        SwitcherRig.use({ desktop in
            desktop.addApp(10, "Editor", windows: [2, 1])
            desktop.addApp(20, "Browser", windows: [20])
            desktop.frontmost = 10
            desktop.apps[10]?.focused = 2
            arrange(desktop)
        }) { rig in
            observed.forEach { rig.observe($0) }
            body(rig)
        }
    }

    /// Flicks the window shortcut, with `during` between the read of the app
    /// and its delivery. Returns how often the app was read.
    private static func flick(_ rig: SwitcherRig, during: Step = { _ in }) -> Int {
        let before = rig.frontAppReads
        rig.press(.switcherWindowDefault)
        rig.release()
        rig.desktop.heldLanes = [.frontApp]
        rig.desktop.settle()
        rig.desktop.heldLanes = [.main]
        rig.desktop.settle()
        let reads = rig.frontAppReads - before
        during(rig)
        rig.desktop.heldLanes = []
        rig.desktop.settle()
        return reads
    }

    private static let panel: (inout SwitcherDesktop.Window) -> Void = { $0.subrole = kAXFloatingWindowSubrole }
    private static func closed(_ id: CGWindowID) -> Step { { $0.inventory.receive(.destroyed(id)) } }

    private static func freshWindowChecks(_ suite: TestSuite) {
        struct Case {
            let name: String
            var observed: [CGWindowID] = [1, 2]
            var known: [CGWindowID] = [2, 1]
            var before: Step = { _ in }
            var during: Step = { _ in }
            /// The switch that must happen, or nil when the evidence is too weak.
            let result: (target: CGWindowID, source: CGWindowID)?
            var reads = 1
        }
        let cases: [Case] = [
            Case(name: "nothing changed", result: (1, 2)),
            Case(name: "a window just opened in front", before: {
                $0.openWindow(3); $0.inventory.receive(.changed(3))
            }, result: (2, 3)),
            Case(name: "a window just opened behind", before: {
                $0.openWindow(3, behind: true); $0.inventory.receive(.changed(3))
            }, result: (1, 2)),
            Case(name: "a new window nobody announced, from an app that names no focus", observed: [], before: {
                $0.openWindow(3); $0.desktop.apps[10]?.focused = nil
            }, result: (2, 3)),
            Case(name: "a window that opens during the read", before: { rig in
                var isOpen = false
                rig.desktop.onRead = { line in
                    guard line == "batch of 1", !isOpen else { return }
                    isOpen = true
                    rig.openWindow(3)
                }
            }, result: (2, 3), reads: 2),
            Case(name: "focus on a window that cannot be described", before: {
                $0.openWindow(3) { $0.isInServer = false; $0.errors[""] = .cannotComplete }
            }, result: nil, reads: 2),
            Case(name: "focus and stacking that disagree about a new window", before: {
                $0.openWindow(3); $0.desktop.apps[10]?.focused = 1
            }, result: nil, reads: 2),
            Case(name: "a hover that focuses a window without raising it", known: [1, 2], result: (1, 2), reads: 2),
            Case(name: "focus behind the front that moves between the reads", observed: [], known: [1, 2, 3],
                 before: { rig in
                rig.desktop.apps[10]?.focused = 3
                var walks = 0
                rig.desktop.onRead = { line in
                    if line == "AXWindows of app 10" { walks += 1 }
                    if walks == 2 { rig.desktop.apps[10]?.focused = 2 }
                }
            }, result: nil, reads: 2),
            Case(name: "a surface in front that the app does not list", before: {
                $0.openWindow(3) { $0.isPublished = false }; $0.desktop.apps[10]?.focused = 2
            }, result: nil, reads: 2),
            Case(name: "another app's window in front", before: {
                $0.openWindow(3, owner: 20); $0.desktop.apps[10]?.focused = 2
            }, result: (1, 2)),
            Case(name: "an overlay in front", before: {
                $0.openWindow(3) { $0.layer = 1; $0.isPublished = false }; $0.desktop.apps[10]?.focused = 2
            }, result: (1, 2)),
            Case(name: "a rejected panel in front", before: {
                $0.openWindow(3, panel); $0.desktop.apps[10]?.focused = 2
            }, result: (1, 2)),
            // An inspector can hold the keyboard above the document the user is looking at.
            Case(name: "an inspector with the keyboard", before: { $0.openWindow(3, panel) }, result: (1, 2)),
            Case(name: "an inspector the watcher reports meanwhile", before: { $0.openWindow(3, panel) },
                 during: { $0.observe(3) }, result: (1, 2)),
            Case(name: "an inspector after a document that was used earlier", before: {
                $0.openWindow(3, panel); $0.observe(1)
            }, result: (1, 2)),
            Case(name: "an inspector after a move to an unknown window", before: { $0.openWindow(3, panel) },
                 during: { $0.observe(4, 3) }, result: nil),
            Case(name: "an inspector after a move to another document", before: {
                $0.openWindow(3, panel); $0.desktop.apps[10]?.focused = 2; $0.observe(1)
            }, during: { $0.observe(1, 3) }, result: nil),
            Case(name: "an inspector that follows a window a scan dropped", before: {
                $0.openWindow(3, panel); $0.observe(4, 3); $0.reconcile(2, 1)
            }, during: { $0.observe(3) }, result: (1, 2), reads: 2),
            // The window to go back to can be as new as the one in front.
            Case(name: "an observed previous window, older than an unknown one", observed: [1, 3], known: [1], before: {
                $0.openWindow(2); $0.openWindow(3)
            }, result: (1, 3)),
            Case(name: "a new front window after an observed one", observed: [1], known: [1], before: {
                $0.openWindow(2); $0.openWindow(3)
            }, result: (1, 3)),
            Case(name: "a previous window nobody observed", observed: [], known: [1], before: {
                $0.openWindow(2); $0.openWindow(3)
            }, result: (2, 3)),
            Case(name: "a previous window a scan dropped and the app lists again", before: {
                $0.openWindow(4); $0.observe(4); $0.reconcile(1, 2, 3); $0.openWindow(3); $0.observe(3)
            }, result: (4, 3)),
            Case(name: "a previous window that is gone", before: {
                $0.observe(4); $0.reconcile(1, 2, 3); $0.openWindow(3); $0.observe(3)
            }, result: (2, 3), reads: 2),
            Case(name: "a source a scan dropped", before: {
                $0.openWindow(3); $0.observe(3, 4); $0.reconcile(1, 2, 3)
            }, result: nil, reads: 2),
            Case(name: "an unlisted surface right behind the front window", observed: [], known: [3, 1], before: {
                $0.openWindow(4, behind: true); $0.desktop[3].isPublished = false; $0.openWindow(2)
            }, result: (1, 2), reads: 2),
            // Focus that changes between the read and its delivery.
            Case(name: "newer focus on another window", during: { $0.observe(1) }, result: nil),
            Case(name: "focus that went away and came back differently", before: { $0.openWindow(3) },
                 during: { $0.observe(1, 3) }, result: nil),
            Case(name: "the same focus confirmed again", before: { $0.openWindow(3) }, during: { $0.observe(3) },
                 result: (2, 3)),
            Case(name: "focus a scan forgot meanwhile", before: { $0.openWindow(3) },
                 during: { $0.observe(4); $0.reconcile(1, 2, 3) }, result: nil),
            Case(name: "focus a scan forgot, then back again", before: { $0.openWindow(3) },
                 during: { $0.observe(4); $0.reconcile(1, 2, 3); $0.observe(3) }, result: nil),
            Case(name: "a target that closes meanwhile", during: closed(1), result: nil),
            Case(name: "a source that closes meanwhile", during: closed(2), result: nil),
            Case(name: "Escape", during: { $0.escape() }, result: nil),
            Case(name: "a click elsewhere", during: { $0.click() }, result: nil),
            Case(name: "an answer after a second", during: { $0.desktop.clock += 1 }, result: nil),
            // A window that closed before the press is no predecessor any more.
            Case(name: "a front window that closed before the focus moved", before: {
                $0.observe(3); closed(3)($0); $0.observe(2)
            }, result: (1, 2)),
            Case(name: "a front window that closed after the focus moved", before: {
                $0.observe(3, 2); closed(3)($0)
            }, result: (1, 2)),
            Case(name: "another window's end, with the predecessor still unaccounted for", before: {
                $0.observe(3); $0.reconcile(1, 2); $0.observe(2); closed(9)($0)
            }, result: (1, 2), reads: 2),
        ]
        for test in cases {
            rig(observed: test.observed, { desktop in
                desktop.windows = (test.known + [20]).map {
                    .init(id: $0, owner: $0 == 20 ? 20 : 10, title: "Window \($0)")
                }
                desktop.apps[10]?.focused = test.known.contains(2) ? 2 : test.known.first
            }) { rig in
                test.before(rig)
                let reads = flick(rig, during: test.during)
                suite.expect(rig.fronted == (test.result.map { [$0.target] } ?? []) && !rig.ownsKeyboard,
                             "\(test.name): switches to \(test.result.map { "\($0.target)" } ?? "nothing"), got "
                                 + "\(rig.fronted)")
                suite.expect(reads == test.reads, "\(test.name): reads the app \(test.reads) times, got \(reads)")
                if let result = test.result {
                    suite.expect(Array(rig.tracker.windows.prefix(2)) == [result.target, result.source],
                                 "\(test.name): records the switch from \(result.source), got \(rig.tracker.windows)")
                }
                rig.desktop.advance(by: 2)
                rig.flick(.switcherDefault)
                suite.expect(rig.fronted.count == (test.result == nil ? 1 : 2) && !rig.ownsKeyboard,
                             "\(test.name): the next press switches as ever, got \(rig.fronted)")
            }
        }
    }

    /// Something changes in the moment between the check of a released press and its switch.
    private static func abandonedPressChecks(_ suite: TestSuite) {
        rig { rig in
            var looks: Int?
            DesktopPort.current.isSecureInput = {
                looks = looks.map { $0 + 1 }
                return looks == 2
            }
            _ = flick(rig) { _ in looks = 0 }
            suite.expect(looks == 2 && rig.fronted.isEmpty && !rig.ownsKeyboard,
                         "a press whose app changed under it switches nothing, got \(rig.fronted)")
            looks = nil
            _ = flick(rig)
            suite.expect(rig.fronted == [1] && !rig.ownsKeyboard, "and the next press works, got \(rig.fronted)")
        }
    }

    // MARK: - Flicking back and forth

    private static func repeatChecks(_ suite: TestSuite) {
        // Accessibility and the stacking order can each still describe the window before our own switch.
        for (focus, front) in [(3, 3), (nil, 3), (2, 3), (3, 2), (2, 2), (nil, 2)] as [(CGWindowID?, CGWindowID)] {
            for isConfirmed in [false, true] {
                rig { rig in
                    rig.openWindow(3)
                    _ = flick(rig)
                    rig.desktop.apps[10]?.focused = focus
                    rig.desktop.windows.sort { a, _ in a.id == front }
                    if isConfirmed { rig.observe(2) }
                    _ = flick(rig)
                    suite.expect(rig.fronted == [2, 3] && Array(rig.tracker.windows.prefix(2)) == [3, 2],
                                 "a second flick returns while the app reports \(focus.map(String.init) ?? "nothing") "
                                     + "behind "
                                     + "\(front), confirmed \(isConfirmed)")
                }
            }
        }
        let cases: [(name: String, between: Step, fronted: [CGWindowID])] = [
            ("a new window opened after the first switch", { $0.openWindow(4); $0.observe(4) }, [2, 2]),
            ("the first target closed", { rig in
                closed(2)(rig)
                rig.desktop.windows.removeAll { $0.id == 2 }
                rig.desktop.apps[10]?.focused = 3
                rig.observe(3)
            }, [2, 1]),
        ]
        for test in cases {
            rig { rig in
                rig.openWindow(3)
                _ = flick(rig)
                test.between(rig)
                _ = flick(rig)
                suite.expect(rig.fronted == test.fronted, "\(test.name): \(rig.fronted)")
            }
        }
        rig { rig in
            rig.openWindow(3)
            _ = flick(rig) { $0.escape() }
            _ = flick(rig)
            suite.expect(rig.fronted == [2], "a cancelled press leaves the next one its own switch")
            rig.open(.switcherWindowDefault)
            suite.expect(rig.selected == 3, "holding the shortcut offers the window just left")
            rig.release()
            suite.expect(rig.fronted == [2, 3], "and releasing it later goes there")
        }
        // A process that renders the app's windows owns them and the keyboard.
        rig({ desktop in
            desktop.apps[10]?.bundlePath = "/Applications/Editor.app"
            desktop.addApp(11, "Renderer")
            desktop.apps[11]?.isRegular = false
            desktop.apps[11]?.bundlePath = "/Applications/Editor.app/Contents/Helpers/Renderer.app"
            for id in [1, 2] as [CGWindowID] { desktop[id].owner = 11 }
            desktop.apps[11]?.focused = 2
            desktop.frontmost = 11
        }) { rig in
            _ = flick(rig)
            let request = rig.tracker.currentRequest
            suite.expect(request?.pid == 10 && request?.focusPID == 11,
                         "a switch between hosted windows belongs to the host and records who has the keyboard")
            rig.observe(1)
            _ = flick(rig)
            suite.expect(rig.fronted == [1, 2], "a hosted app's windows switch back and forth, got \(rig.fronted)")
        }
    }

    // MARK: - Holding the shortcut

    /// The open panel lists window 3, which a helper owns and only Accessibility knows.
    private static func openPanelChecks(_ suite: TestSuite) {
        typealias Key = DefaultsKey
        let hereOnly: (SwitcherDesktop) -> Void = { $0.defaults.set(true, forKey: Key.switcherCurrentSpaceOnly) }
        let cases: [(name: String, arrange: (SwitcherDesktop) -> Void, selects: CGWindowID, during: Step,
                     fronted: [CGWindowID])] = [
            ("a window the shared list knows", { _ in }, 1, { _ in }, [1]),
            ("a window only this session knows", { _ in }, 3, { _ in }, [3]),
            ("Escape", { _ in }, 3, { $0.escape() }, []),
            ("a target that closes", { _ in }, 3, closed(3), []),
            ("a target whose helper exits", { _ in }, 3, { $0.inventory.appTerminated(11) }, []),
            ("a late notice of the desktop already showing", hereOnly, 1, { $0.inventory.receive(.spacesChanged) },
             [1]),
            ("another desktop", hereOnly, 1, { $0.desktop.displays[0].current = 2 }, []),
            ("another desktop without the setting", { _ in }, 1, { rig in
                rig.desktop[1].spaces = [1, 2]
                rig.desktop.displays[0].current = 2
            }, [1]),
            ("secure input", { _ in }, 1, { $0.desktop.isSecureInput = true }, []),
        ]
        for test in cases {
            rig(test.arrange) { rig in
                rig.desktop.apps[10]?.bundlePath = "/Applications/Editor.app"
                rig.desktop.addApp(11, "Renderer", windows: [3])
                rig.desktop.apps[11]?.isRegular = false
                rig.desktop.apps[11]?.bundlePath = "/Applications/Editor.app/Contents/Helpers/Renderer.app"
                rig.desktop[3].isInServer = false
                rig.desktop[3].isMinimized = true
                rig.open(.switcherWindowDefault)
                suite.expect(Set(rig.listed) == ["w:1", "w:2", "w:3"] && !rig.inventory.knownWindowIDs.contains(3),
                             "\(test.name): the panel lists a window the shared list lacks")
                rig.switcher.select(index: rig.listed.firstIndex(of: "w:\(test.selects)") ?? 0)
                test.during(rig)
                rig.release()
                rig.desktop.settle()
                suite.expect(rig.fronted == test.fronted && !rig.ownsKeyboard,
                             "\(test.name) while the panel is open: \(test.fronted), got \(rig.fronted)")
                suite.expect(!rig.key(kVK_ANSI_W, "w", flags: [])
                             && !rig.desktop.log.contains { $0.hasPrefix("AXPress") },
                             "\(test.name): the next typed letter belongs to the app")
            }
        }
        // Closing the source in the panel can focus a sibling while the user chooses.
        for closesTarget in [false, true] {
            rig { rig in
                rig.openWindow(3)
                rig.open(.switcherWindowDefault)
                rig.desktop.onChange = { line in
                    guard line == "AXPress button 3" else { return }
                    rig.desktop.windows.removeAll { $0.id == 3 }
                    rig.desktop.apps[10]?.focused = 2
                    closed(3)(rig)
                    rig.observe(2)
                }
                rig.switcher.closeWindow(rig.switcher.windows[0])
                rig.desktop.advance(by: 0.2)
                rig.switcher.select(index: rig.listed.firstIndex(of: "w:1") ?? 0)
                if closesTarget { closed(1)(rig) }
                rig.release()
                rig.desktop.settle()
                suite.expect(rig.fronted == (closesTarget ? [] : [1]),
                             "closing the source keeps a living target: \(rig.fronted)")
                if !closesTarget {
                    suite.expect(Array(rig.tracker.windows.prefix(2)) == [1, 2],
                                 "and the switch leaves from its successor")
                }
            }
        }
    }

    // MARK: - Where a press comes from

    private static func originChecks(_ suite: TestSuite) {
        rig { rig in
            rig.press(.switcherWindowDefault)
            rig.desktop.heldLanes = [.frontApp]
            rig.desktop.settle()
            suite.expect(rig.ownsKeyboard && rig.listed.isEmpty, "a press owns the keyboard while the app is read")
            rig.desktop.activate(20)
            rig.desktop.heldLanes = []
            rig.desktop.settle()
            suite.expect(rig.listed == ["w:2", "w:1"],
                         "an app that comes forward meanwhile does not replace the one pressed in")
        }
        rig({ $0.defaults.set(["com.example.editor": "hidden"], forKey: DefaultsKey.switcherAppRules) }) { rig in
            let reads = rig.frontAppReads
            rig.open(.switcherWindowDefault)
            suite.expect(!rig.ownsKeyboard && rig.frontAppReads == reads && !rig.key(kVK_ANSI_A, "a", flags: []),
                         "an app that is never shown keeps its keys at once")
            rig.flick(.switcherDefault)
            suite.expect(rig.fronted == [20], "the main shortcut can still leave it")
        }
        rig { rig in
            rig.press(.switcherWindowDefault)
            rig.desktop.heldLanes = [.frontApp]
            rig.desktop.settle()
            rig.release()
            rig.open(.switcherDefault)
            rig.desktop.heldLanes = []
            rig.desktop.settle()
            suite.expect(rig.switcher.sessionScope == .allApps && rig.listed == ["w:2", "w:1", "w:20"]
                         && rig.fronted.isEmpty,
                         "a newer press replaces a released one that is still being read")
        }
        rig { rig in
            rig.desktop.isTrusted = false
            rig.open(.switcherWindowDefault)
            suite.expect(rig.listed.isEmpty && !rig.ownsKeyboard,
                         "without Accessibility a press opens nothing and lets go")
        }
        rig({ $0.windows.removeAll { $0.owner == 10 } }) { rig in
            rig.open(.switcherWindowDefault)
            suite.expect(rig.listed.isEmpty && !rig.ownsKeyboard, "an app without windows opens nothing and lets go")
        }
    }

    /// What one read of the front app decides, without a session around it.
    private static func selectionChecks(_ suite: TestSuite) {
        func read(_ rig: SwitcherRig, known: Set<CGWindowID>, display: SwitcherWindowSelection.DisplayScope? = nil)
            -> FrontAppSelection {
            .read(snapshot: rig.desktop.enumeration, frontmostPID: 10, displayScope: display, knownWindowIDs: known,
                  isCancelled: { false })
        }
        rig(observed: [], { desktop in
            desktop.apps[10]?.focused = nil
            for id in [1, 2] as [CGWindowID] { desktop[id].isOnScreen = false }
            desktop[2].isMinimized = true
            desktop[1].spaces = [2]
        }) { rig in
            let selection = read(rig, known: [1, 2])
            suite.expect(selection.focusedWindowID == nil && selection.list.sourceItems.isEmpty
                            && Set(selection.list.items.compactMap(\.windowID)) == [1, 2]
                            && selection.focusStillCurrent(),
                         "minimized and parked windows are places to go, never where the user is")
        }
        rig { rig in
            rig.desktop.apps[10]?.focused = nil
            rig.desktop.windows.removeAll { $0.owner == 20 }
            rig.desktop[1].frame.origin.x = 2000
            let bounds = [CGRect(x: 0, y: 0, width: 1920, height: 1080),
                          CGRect(x: 1920, y: 0, width: 1920, height: 1080)]
            let selection = read(rig, known: [1], display: .init(bounds: bounds, targetIndex: 1))
            suite.expect(selection.list.items.compactMap(\.windowID) == [1] && selection.focusedWindowID == 2,
                         "observed focus stays the source outside the display the list is limited to")
        }
        rig(observed: [1]) { rig in
            rig.desktop.apps[10]?.focused = nil
            for known in [[1, 2], [1]] as [Set<CGWindowID>] {
                suite.expect(read(rig, known: known).list.items.isEmpty,
                             "a window ordered in front cannot displace confirmed focus without an answer from the app")
            }
        }
        rig { rig in
            // The app raised window 1 without giving it the keyboard, then opened window 3.
            rig.openWindow(4)
            rig.openWindow(3)
            rig.desktop.windows.sort { a, b in
                [3, 1, 2, 4].firstIndex(of: a.id) ?? 9 < [3, 1, 2, 4].firstIndex(of: b.id) ?? 9
            }
            suite.expect(read(rig, known: [1, 2, 4]).list.items.prefix(2).compactMap(\.windowID) == [3, 2],
                         "raising a known window without focusing it does not make it the previous one")
        }
    }

    // MARK: - Secure input

    /// Under secure input Carbon replays the press, and the tap may never see
    /// the modifiers go up.
    private static func replayChecks(_ suite: TestSuite) {
        for shortcut in [GlobalShortcut.switcherWindowDefault, .switcherAllWindowsDefault] {
            let isWindowShortcut = shortcut == .switcherWindowDefault
            for (name, tapSeesRelease, isHeld) in [("released before it ran", false, false),
                                                   ("released while it ran", true, false),
                                                   ("released unseen", false, false), ("held", false, true)] {
                rig { rig in
                    rig.desktop.isSecureInput = true
                    rig.desktop.held = name == "released before it ran" ? [] : shortcut.modifiers.cgFlags
                    // A window is still on its way, so the all-windows press waits as well.
                    rig.openWindow(3)
                    rig.inventory.receive(.changed(3))
                    rig.press(shortcut, isReplay: true)
                    rig.desktop.heldLanes = [.frontApp, .discovery]
                    rig.desktop.settle()
                    if tapSeesRelease {
                        rig.release()
                        suite.expect(!rig.ownsKeyboard,
                                     "\(shortcut.storageValue) \(name): the keyboard is free at once")
                    }
                    if !isHeld { rig.desktop.held = [] }
                    rig.desktop.heldLanes = []
                    rig.desktop.advance(by: 0.2)
                    suite.expect(isHeld ? rig.selected == 2 : rig.listed.isEmpty && !rig.ownsKeyboard
                                 && rig.fronted.isEmpty,
                                 "a replayed \(isWindowShortcut ? "window" : "all-windows") shortcut \(name): "
                                     + "\(rig.listed)")
                    suite.expect(rig.hotKeys.guardsQuit == isHeld,
                                 "\(shortcut.storageValue) \(name): Q is kept from the password app only while the "
                                     + "panel is open")
                    guard isHeld else { return }
                    rig.release()
                    rig.desktop.settle()
                    suite.expect(rig.fronted == [2], "a held replay switches on release")
                }
            }
        }
    }
}
