// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import Carbon.HIToolbox
@testable import Bento

/// Which events open and move the switcher, which macOS shortcuts it takes
/// over, and who owns a key while a session is still being prepared.
enum SwitcherShortcutTests {
    private static let commandTab = GlobalShortcut.switcherDefault, commandGrave = GlobalShortcut.switcherWindowDefault
    private static let commandShiftTab = GlobalShortcut(keyCode: Int64(kVK_Tab), modifiers: [.command, .shift])
    private static let commandShiftGrave = GlobalShortcut(keyCode: Int64(kVK_ANSI_Grave), modifiers: [.command, .shift])
    private static let optionTab = GlobalShortcut(keyCode: Int64(kVK_Tab), modifiers: [.option])
    private static let custom = GlobalShortcut(keyCode: Int64(kVK_ANSI_J), modifiers: [.control, .option, .shift])

    static func run(_ suite: TestSuite) {
        matchChecks(suite)
        takeoverChecks(suite)
        secureInputActionChecks(suite)
        replayChecks(suite)
        letterChecks(suite)
        routeChecks(suite)
        scrollChecks(suite)
        roleChecks(suite)
    }

    private static func matchChecks(_ suite: TestSuite) {
        func match(_ shortcut: GlobalShortcut, shift: Bool = false,
                   in shortcuts: SwitcherShortcuts) -> SwitcherShortcuts.Match? {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(shortcut.keyCode), keyDown: true)!
            event.flags = shift ? shortcut.modifiers.cgFlags.union(.maskShift) : shortcut.modifiers.cgFlags
            return shortcuts.match(event)
        }
        let all = SwitcherShortcuts(allWindows: .switcherAllWindowsDefault)
        for (shortcut, scope) in [(commandTab, SwitcherSessionScope.allApps), (commandGrave, .frontmostApp),
                                  (.switcherAllWindowsDefault, .allWindows)] {
            for shift in [false, true] {
                let found = match(shortcut, shift: shift, in: all)
                suite.expect(found?.scope == scope && found?.shortcut == shortcut && found?.reversed == shift,
                             "\(shortcut.storageValue) opens \(scope), backward with Shift: \(shift)")
            }
        }
        suite.expect(match(.switcherAllWindowsDefault, in: SwitcherShortcuts()) == nil,
                     "a disabled all-windows shortcut is left alone")
        for taken in [commandTab, commandGrave] {
            suite.expect(match(taken, in: SwitcherShortcuts(allWindows: taken))?.scope != .allWindows,
                         "a conflicting imported shortcut keeps the existing binding")
        }
        suite.expect(match(custom, in: SwitcherShortcuts(allWindows: custom))?.reversed == false,
                     "a Shift the shortcut itself needs does not reverse it")
    }

    private static func takeoverChecks(_ suite: TestSuite) {
        // 27 and 220 are the two window-cycling keys, 28 saves a picture of the screen.
        let screenshot = GlobalShortcut(keyCode: Int64(kVK_ANSI_3), modifiers: [.command, .shift])
        let live = [(1, commandTab), (2, commandShiftTab), (27, commandGrave), (28, screenshot),
                    (220, commandShiftGrave)].map {
            LiveSystemShortcut(id: $0.0, shortcut: $0.1, enabled: true)
        }
        let remapped = [(1, optionTab),
                        (2, GlobalShortcut(keyCode: Int64(kVK_Tab), modifiers: [.option, .shift]))].map {
            LiveSystemShortcut(id: $0.0, shortcut: $0.1, enabled: true)
        }
        let standard = SwitcherShortcuts(), away = SwitcherShortcuts(apps: custom, windows: custom)
        for (shortcuts, takeover, secure, game, entries, ids, name) in [
            (standard, true, false, false, live, [1, 2, 27, 220], "exactly the four switcher keys"),
            (standard, false, false, false, live, [], "nothing without the opt-in"),
            (standard, true, true, false, live, [], "nothing while Secure Event Input hides every key"),
            (standard, true, false, true, live, [], "nothing while a game owns the display"),
            (standard, true, false, false, live.filter { $0.id != 220 }, [1, 2, 27],
             "no id missing from the live table"),
            (away, true, false, false, live, [], "nothing when the shortcuts do not collide"),
            (SwitcherShortcuts(apps: optionTab, windows: custom), true, false, false, remapped, [1, 2],
             "keys macOS has remapped"),
            (SwitcherShortcuts(apps: GlobalShortcut(keyCode: Int64(kVK_ANSI_3), modifiers: [.command])), true, false,
             false, live, [27, 220],
             "never the screenshot key"),
            (SwitcherShortcuts(apps: custom, windows: custom, allWindows: commandTab), true, false, false, live, [1, 2],
             "the keys the all-windows shortcut uses"),
        ] as [(SwitcherShortcuts, Bool, Bool, Bool, [LiveSystemShortcut], Set<Int32>, String)] {
            suite.expect(shortcuts.hotkeysToSuppress(takeOverSystemShortcuts: takeover, secureInputEnabled: secure,
                                                     exclusiveFullscreen: game,
                                                     liveEntries: entries) == ids, "the switcher takes over \(name)")
        }

        let shifted = GlobalShortcut(keyCode: Int64(kVK_Tab), modifiers: [.option, .shift])
        for (shortcuts, keys) in [
            (standard, [commandTab, commandShiftTab, commandGrave, commandShiftGrave]),
            (SwitcherShortcuts(apps: shifted, windows: shifted), [shifted]),
            (SwitcherShortcuts(apps: commandTab, windows: commandTab, allWindows: commandShiftTab),
             [commandTab, commandShiftTab]),
        ] {
            suite.expect(shortcuts.secureInputHotKeys == keys,
                         "Carbon stands in for each combination once: \(keys.map(\.storageValue))")
        }
        let all = SwitcherShortcuts(apps: optionTab, allWindows: commandTab)
        suite.expect(Set(all.secureInputHotKeys).isSuperset(of: live.filter { $0.id != 28 }.map(\.shortcut)),
                     "every suppressed key has a stand-in when all windows owns Command-Tab")

        let keys = all.secureInputHotKeys
        for failing in keys.indices {
            var registered: [UInt32] = [], released: [UInt32] = []
            let result = SwitcherShortcuts.registerAll(keys, register: { _, id -> UInt32? in
                guard id != UInt32(failing + 1) else { return nil }
                registered.append(id)
                return id
            }, unregister: { released.append($0) })
            suite.expect(result == nil && registered.count == failing && Set(released) == Set(registered),
                         "a registration failing at \(failing) releases the earlier ones and reports no coverage")
        }
        let result = SwitcherShortcuts.registerAll(keys, register: { $1 },
                                                   unregister: { _ in suite.expect(false, "nothing is released") })
        suite.expect(result?.count == keys.count && result?[1]?.shortcut == keys[0],
                     "a full registration maps each id to its shortcut")
    }

    private static func secureInputActionChecks(_ suite: TestSuite) {
        for (replacing, holder, covered, shown) in [(true, SecureInputSupport.Holder.unknown, false, true),
                                                    (true, .unknown, true, false), (false, .unknown, false, false),
                                                    (true, .off, false, false)] {
            suite.expect(SwitcherSettings.explainsSecureInput(replacing: replacing, holder: holder, covered: covered)
                         == shown,
                         "Settings explains the macOS switcher under secure input only when no Carbon stand-in covers "
                             + "it")
        }
        typealias Label = (Int64, Bool, Bool) -> String?
        func guards(_ shortcut: GlobalShortcut, excluding: Set<GlobalShortcut> = [],
                    label: Label = { _, _, _ in nil }) -> [GlobalShortcut] {
            SwitcherShortcuts.secureInputActions(for: shortcut, excluding: excluding, keyLabel: label)
        }
        func action(_ key: Int, _ modifiers: GlobalShortcutModifiers) -> GlobalShortcut {
            GlobalShortcut(keyCode: Int64(key), modifiers: modifiers)
        }
        let command = guards(commandTab), option = guards(optionTab)
        for modifiers: GlobalShortcutModifiers in [[.command], [.command, .shift], [.command, .option],
                                                   [.command, .control, .option, .shift]] {
            suite.expect(command.contains(action(kVK_ANSI_Q, modifiers))
                            && command.contains(action(kVK_ANSI_W, modifiers)),
                         "Q and W are swallowed with \(modifiers)")
        }
        suite.expect(command.count == 16 && Set(command).count == 16
                        && command.allSatisfy { $0.modifiers.contains(.command) }
                        && option.allSatisfy { $0.modifiers.contains(.option) }
                               && option.contains(action(kVK_ANSI_Q, [.option, .command])),
                     "the guards are bounded, keep the session's modifiers and never claim bare password letters")
        var reads = 0
        let localized = guards(commandTab) { code, command, shift in
            reads += 1
            return command && code == 0 ? (shift ? "Q" : "q") : command && code == 6 ? "W" : nil
        }
        suite.expect(localized.contains(action(0, [.command, .shift])) && localized.contains(action(6, [.command]))
                        && reads <= 2 * 128,
                     "the guards follow the layout's Q and W, reading each character table once")
        // Modifier-up may precede or follow the second Carbon callback.
        let added = guards(commandTab, excluding: Set(option))
        suite.expect(Set(added).isDisjoint(with: option) && Set(added).union(option) == Set(command).union(option)
                        && guards(commandTab, excluding: Set(command)).isEmpty,
                            "replacing a trigger adds only the guards that are missing")
    }

    private static func replayChecks(_ suite: TestSuite) {
        for (shortcut, replayed, flags, commits, name) in [
            (commandTab, true, [], true, "a press replayed after modifier-up commits without a panel"),
            (commandTab, true, [.maskCommand, .maskShift], false, "holding Command opens normally"),
            (commandShiftTab, true, .maskCommand, true, "releasing a required Shift counts too"),
            (commandTab, false, [], false, "a tap session relies on event order instead"),
        ] as [(GlobalShortcut, Bool, CGEventFlags, Bool, String)] {
            var reads = 0
            var start = SwitcherPendingSessionStart(generation: 7, shortcut: shortcut, scope: .allApps, reversed: false,
                                                    additionalNavigation: 2,
                                                    isSecureInputReplay: replayed)
            start.reconcileReplayedModifiers({ reads += 1; return flags }())
            suite.expect(start.commitWhenReady == commits && start.additionalNavigation == 2
                            && reads == (replayed ? 1 : 0), name)
            start.observeModifiers([])
            start.reconcileReplayedModifiers([.maskCommand, .maskShift])
            suite.expect(start.commitWhenReady, "and a release stays latched even when a new chord is held")
        }

        var queue = SwitcherSecureInputReplayState()
        let first = queue.enqueue(shortcut: commandTab), second = queue.enqueue(shortcut: optionTab)
        suite.expect(first == second && queue.pendingCount == 2 && queue.shortcut == commandTab,
                     "queued presses keep the first one's shortcut")
        queue.finish(first)
        suite.expect(queue.hasPending, "the guards stay until every queued press reached the tap")
        queue.invalidate()
        suite.expect(!queue.hasPending && !queue.contains(second) && queue.shortcut == nil,
                     "a click or failure drops queued presses")
        let next = queue.enqueue(shortcut: optionTab)
        queue.finish(second)
        suite.expect(queue.contains(next) && queue.shortcut == optionTab,
                     "finishing a dropped press releases nothing newer")
        queue.finish(next)
        suite.expect(!queue.hasPending && queue.shortcut == nil, "the last press releases the queue")
    }

    private static func letterChecks(_ suite: TestSuite) {
        for (typed, key, pins, action, name) in [
            ("w", 13, false, .closeWindow, "W closes a window"), ("q", 12, false, .quitApp, "Q quits an app"),
                ("W", 13, false, .closeWindow, "in either case"),
            ("e", 14, false, nil, "other letters go to search"), ("1", 18, false, nil, "and so do digits"),
            // A French keyboard types z where the US one types w.
            ("z", 13, false, nil, "letters go by what is printed on the key"),
                ("w", 6, false, .closeWindow, "wherever the layout has W"),
            ("a", 12, false, nil, "not by Q's position"), ("q", 0, false, .quitApp, "wherever the layout has Q"),
            ("ц", 13, false, .closeWindow, "layouts without Latin letters go by position"),
                ("й", 12, false, .quitApp, "for Q too"),
            (nil, 13, false, .closeWindow, "and so does a key that types nothing"),
                ("", 12, false, .quitApp, "or an empty string"),
            ("ç", 13, false, nil, "an accented letter is a letter of its own"),
            ("s", 1, false, nil, "S searches until pinning is on"), ("ß", 1, false, nil, "with a modifier too"),
                ("Í", 1, false, nil, "or Caps Lock"),
            ("s", 1, true, .pinSearch, "S pins the search"),
                ("ß", 1, true, .pinSearch, "also when Option turns it into another character"),
            ("Í", 1, true, .pinSearch, "or Caps Lock on top turns it into an unrelated letter"),
            ("o", 1, true, nil, "a remapped Latin letter is that letter"),
                ("ы", 1, true, .pinSearch, "a non-Latin layout pins by position"),
        ] as [(String?, Int64, Bool, SwitcherLetterAction?, String)] {
            suite.expect(SwitcherLetterAction(typedCharacter: typed, keyCode: key, pinSearchEnabled: pins) == action,
                         name)
        }
    }

    /// Who owns a press while the window list is being assembled.
    private static func routeChecks(_ suite: TestSuite) {
        typealias Match = SwitcherShortcuts.Match
        let tab = Match(shortcut: commandTab, scope: .allApps, reversed: false),
            back = Match(shortcut: commandTab, scope: .allApps, reversed: true)
        let grave = Match(shortcut: commandGrave, scope: .frontmostApp, reversed: false)
        for (active, pending, committing, matches, escape, decision) in [
            (true, true, true, true, true, .handleActiveSession), (false, false, false, false, false, .routeShortcut),
            (false, true, false, true, false, .routeShortcut), (false, true, false, false, false, .swallow),
            (false, true, false, false, true, .cancelAndSwallow), (false, true, true, false, false, .cancelAndSwallow),
        ] as [(Bool, Bool, Bool, Bool, Bool, SwitcherPendingKeyDecision)] {
            suite.expect(SwitcherPendingKeyDecision(sessionIsActive: active, hasPendingStart: pending,
                                                    commitWhenReady: committing,
                                                    matchesShortcut: matches, isEscape: escape) == decision,
                                                        "a key is owned: \(decision)")
        }

        func route() -> SwitcherRoute {
            var route = SwitcherRoute()
            route.canStart = true
            return route
        }
        func claim(_ route: inout SwitcherRoute, _ match: Match?, escape: Bool = false, replay: Bool = false,
                   opensWindows: Bool = false,
                   landed: Bool = false) -> (decision: SwitcherPendingKeyDecision, generation: UInt64?)? {
            route.claim(match, isEscape: escape, isReplay: replay, opensWindows: { _ in opensWindows },
                        hasLanded: { _ in landed })
        }
        for block in [\SwitcherRoute.isCapturing, \.yieldsToFullscreen] {
            var blocked = route()
            blocked[keyPath: block] = true
            suite.expect(claim(&blocked, tab) == nil && !blocked.isWaiting,
                         "a recording field or a game keeps its keys")
        }

        var keys = route()
        suite.expect(claim(&keys, tab)?.generation == 1 && keys.ownsKeyboard && keys.isWaiting,
                     "a press asks for a session and owns the keyboard")
        suite.expect(claim(&keys, tab)?.decision == .swallow && claim(&keys, tab)?.decision == .swallow
                        && claim(&keys, back)?.decision == .swallow
                        && claim(&keys, grave)?.decision == .swallow && keys.firstStart?.additionalNavigation == 1,
                     "presses while it is prepared move the selection within its scope")
        for _ in 0..<100 { _ = claim(&keys, tab) }
        suite.expect(keys.firstStart?.additionalNavigation == 64, "and never pile up without bound")
        suite.expect(!keys.observe(.maskCommand) && keys.firstStart?.commitWhenReady == false && !keys.observe([])
                        && keys.firstStart?.commitWhenReady == true, "letting go commits once it is ready")
        suite.expect(claim(&keys, grave)?.generation == 2 && keys.starts.count == 1, "the next press replaces it")
        suite.expect(claim(&keys, nil)?.decision == .swallow
                        && claim(&keys, nil, escape: true)?.decision == .cancelAndSwallow && !keys.isWaiting,
                     "stray keys are swallowed, and Escape cancels")

        // Released window gestures queue up: each commit supplies the next one's source.
        var flicks = route()
        _ = claim(&flicks, tab, opensWindows: true)
        _ = flicks.observe([])
        suite.expect(claim(&flicks, tab, opensWindows: true)?.generation == nil && flicks.starts.count == 2,
                     "a second flick waits behind the first")
        _ = flicks.observe([])
        let opened = flicks.openSession(generation: 1, heldModifiers: { [] }, opensWindows: { _ in true })
        suite.expect(opened?.commitWhenReady == true && flicks.quickCommit == 1 && !flicks.hasInteractiveSession
                        && flicks.ownsKeyboard,
                     "a released gesture stays owned while it activates, without a session to type into")
        let target = SwitcherItem.window(id: 5, title: "", appName: "", pid: 10, isOnScreen: true, frame: .zero)
        suite.expect(flicks.beginQuickActivation(of: target) && claim(&flicks, nil, landed: false)?.decision == .swallow
                        && flicks.starts.count == 1,
                     "a key typed before the window lands is swallowed and ends what waits behind it")
        suite.expect(claim(&flicks, nil, landed: true) == nil, "once it has landed the key is for the window")
        flicks.sessionIsOpen = false
        suite.expect(flicks.finishQuickCommit(9) == nil && flicks.quickCommit == 1 && flicks.finishQuickCommit(1) == nil
                        && !flicks.isWaiting,
                     "the gesture ends with its own activation")
        var dropped = route()
        _ = claim(&dropped, tab, opensWindows: true)
        _ = dropped.observe([])
        _ = dropped.openSession(generation: 1, heldModifiers: { [] }, opensWindows: { _ in true })
        dropped.abandon()
        suite.expect(!dropped.beginQuickActivation(of: target), "a click before activation drops the gesture")

        // A replayed window press needs its modifiers to be held.
        var replayed = route()
        _ = claim(&replayed, grave, replay: true)
        suite.expect(replayed.observe([]) && !replayed.isWaiting, "a released replay of the window shortcut ends")
        _ = claim(&replayed, tab, replay: true)
        suite.expect(!replayed.awaitWindowSelection(generation: 9, heldModifiers: [])
                        && !replayed.awaitWindowSelection(generation: 2, heldModifiers: .maskCommand)
                        && replayed.awaitWindowSelection(generation: 2, heldModifiers: []),
                            "a replay waiting for its windows ends once released")
        suite.expect(route().openSession(generation: 1) == nil, "nothing opens without a press")
    }

    // MARK: - Scrolling

    private static func scrollChecks(_ suite: TestSuite) {
        let step = Int32(SwitcherScrollNavigation.gestureStep)
        func event(_ vertical: Int32, horizontal: Int32 = 0, continuous: Bool = false, phase: CGScrollPhase? = nil,
                   momentum: Int64 = 0,
                   count: Int64 = 0, at seconds: Double = 1) -> CGEvent {
            let event = CGEvent(scrollWheelEvent2Source: .untouched, units: continuous ? .pixel : .line, wheelCount: 2,
                                wheel1: vertical,
                                wheel2: horizontal, wheel3: 0)!
            for (field, value) in [(CGEventField.scrollWheelEventIsContinuous, continuous ? 1 : 0),
                                   (.scrollWheelEventScrollPhase, Int64(phase?.rawValue ?? 0)),
                                   (.scrollWheelEventMomentumPhase, momentum), (.scrollWheelEventScrollCount, count)] {
                event.setIntegerValueField(field, value: value)
            }
            event.timestamp = CGEventTimestamp(seconds * 1_000_000_000)
            return event
        }
        func pad(_ points: Int32, _ phase: CGScrollPhase? = .changed, horizontal: Int32 = 0, momentum: Int64 = 0,
                 at seconds: Double = 1) -> CGEvent {
            event(points, horizontal: horizontal, continuous: true, phase: phase, momentum: momentum, at: seconds)
        }
        func wheel(line: Int64 = 0, fixed: Double = 0, point: Int64 = 0, continuous: Bool = false,
                   horizontal: Bool = false, at seconds: Double = 1) -> CGEvent {
            let sample = event(0, continuous: continuous, at: seconds)
            sample.setIntegerValueField(horizontal ? .scrollWheelEventDeltaAxis2 : .scrollWheelEventDeltaAxis1,
                                        value: line)
            sample.setDoubleValueField(horizontal ? .scrollWheelEventFixedPtDeltaAxis2
                                          : .scrollWheelEventFixedPtDeltaAxis1, value: fixed)
            sample.setIntegerValueField(horizontal ? .scrollWheelEventPointDeltaAxis2
                                           : .scrollWheelEventPointDeltaAxis1, value: point)
            return sample
        }
        func check(_ events: [CGEvent], _ expected: [Int], direction: ScrollDirectionPreferences? = nil,
                   _ name: String) {
            var navigation = SwitcherScrollNavigation()
            let deltas = events.map { navigation.selectionDelta(for: $0, direction: direction) }
            suite.expect(deltas == expected, "\(name): \(deltas)")
        }
        let half = -step / 2
        check([event(-3), event(3), event(0), event(1, horizontal: -3)], [1, -1, 0, 1],
              "a wheel sample is one step along its main axis")
        check([pad(half, .began), pad(half)], [0, 1], "a gesture adds up to one step")
        check([pad(-10 * step, nil, momentum: 1)], [0], "momentum moves nothing")
        check([pad(0, .began, horizontal: step)], [-1], "a sideways gesture counts")
        check([pad(half, .began), pad(-half), pad(-half)], [0, 0, -1], "reversing starts over")
        check([pad(half, .began), pad(half, .began)], [0, 0], "a new gesture starts over")
        check([pad(half, .began), pad(half, at: 2)], [0, 0], "a pause starts over")
        check([pad(-10 * step, .began)], [1], "a large sample never skips apps")
        for phase in [CGScrollPhase.ended, .cancelled] {
            for last in [0, -step] {
                check([pad(half, .began), pad(last, phase), pad(half), pad(half)], [0, 0, 0, 1],
                      "phase \(phase) moves nothing and starts over")
            }
        }
        let synthetic = pad(-10 * step, .began)
        synthetic.setIntegerValueField(.eventSourceUserData, value: ScrollWheelSupport.syntheticTag)
        check([synthetic], [0], "a leftover smooth-scroll frame moves nothing")
        // Scroll Direction's tap runs after the switcher's, so the switcher turns the wheel itself.
        func direction(_ keys: String...) -> ScrollDirectionPreferences {
            ScrollDirectionPreferences(isAvailable: { _ in true }, boolFor: { keys.contains($0) },
                                       stringFor: { _ in nil })
        }
        for continuous in [false, true] {
            for horizontal in [false, true] {
                let name = "continuous \(continuous), horizontal \(horizontal)"
                let fractions = [-0.25, -0.5, -0.5, -0.75]
                for (turn, sign) in [(direction(), 1),
                                     (direction(DefaultsKey.scrollInverterEnabled,
                                                DefaultsKey.scrollInverterHorizontalEnabled), -1)] {
                    let samples = fractions.enumerated().map {
                        wheel(fixed: $1, continuous: continuous, horizontal: horizontal, at: 1 + Double($0) / 2)
                    }
                    check(samples, [0, 0, sign, sign], direction: turn,
                          "\(name): a wheel's fractions survive pauses and turning")
                    let field: CGEventField = horizontal ? .scrollWheelEventFixedPtDeltaAxis2
                           : .scrollWheelEventFixedPtDeltaAxis1
                    suite.expect(samples.map { $0.getDoubleValueField(field) } == fractions,
                                 "\(name): the event other taps see is untouched")
                }
                check([wheel(line: -1, continuous: continuous, horizontal: horizontal)], [1],
                      "\(name): a whole notch is one step")
                check([-0.75, 0.5, 0.5].map { wheel(fixed: $0, continuous: continuous, horizontal: horizontal) },
                      [0, 0, -1],
                      "\(name): reversing a wheel starts over")
            }
        }
        check([pad(-step, .began)], [1], direction: direction(DefaultsKey.scrollInverterEnabled),
              "Scroll Direction leaves a trackpad alone")
        check([wheel(point: -5, continuous: true), wheel(point: -5, continuous: true, at: 2)], [0, 1],
              "a slow point-only wheel needs no gesture's distance")
        check([wheel(fixed: -0.75), pad(half, .began), wheel(fixed: -0.25)], [0, 0, 0], "changing devices starts over")
        check([event(half, continuous: true, phase: .began, count: 1),
               event(0, continuous: true, phase: .ended, count: 1),
               event(half, continuous: true, count: 1)], [0, 0, 0],
                   "a trackpad event without a phase is no wheel notch")
    }

    private static func roleChecks(_ suite: TestSuite) {
        let role = GlobalShortcutRole.switcherAllWindows
        suite.expect(Defaults.registeredDefaults[DefaultsKey.switcherAllWindowsShortcutEnabled] as? Bool == false
                        && Defaults.registeredDefaults[role.storageKey] as? String == role.defaultShortcut.storageValue
                        && SettingsBackupSupport.exportKeys().isSuperset(of: [role.storageKey,
                                DefaultsKey.switcherAllWindowsShortcutEnabled]),
                     "all windows is opt-in, configurable and travels in backups")
        for key in role.requiredEnableKeys {
            suite.expect(!GlobalShortcutRole.activeRoles(isOn: { $0 != key },
                                                         isAvailable: { _ in true }).contains(role),
                         "all windows releases its key when \(key) is off")
        }
        suite.expect(!GlobalShortcutRole.availableRoles(isAvailable: { $0 != .switcher }).contains(role),
                     "removing the switcher removes the shortcut too")
        let text = FeatureStrings.switcherShortcuts(.enUS)
        suite.expect(!text.allWindows.isEmpty && !text.allWindowsCaption.isEmpty, "all windows is labelled")
    }
}

private extension SwitcherRoute {
    func openSession(generation: UInt64) -> SwitcherPendingSessionStart? {
        var route = self
        return route.openSession(generation: generation, heldModifiers: { [] }, opensWindows: { _ in false })
    }
}
