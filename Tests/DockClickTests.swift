// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
@testable import Bento

/// What a click on a Dock icon does, and which window a click or the pointer lands on.
enum DockClickTests {
    private typealias Support = DockClickSupport

    static func run(_ suite: TestSuite) {
        actionChecks(suite)
        cycleChecks(suite)
        ownershipChecks(suite)
        windowLookupChecks(suite)
        hoverChecks(suite)
    }

    private static func actionChecks(_ suite: TestSuite) {
        /// What the clicked app has and which click actions are on.
        struct Click {
            var front = true, open = true, minimized = false, fullscreen = false, modifiers = false
            var minimize = true, hide = false, cycle = false, candidates = 0, owned = false
        }
        let cases: [(Click, DockClickAction, String)] = [
            (Click(), .minimize, "the frontmost app's windows are minimized"),
            (Click(front: false), .passThrough, "the Dock activates apps that are not frontmost"),
            (Click(open: false, minimized: true, owned: true), .restore, "windows this app minimized are restored"),
            (Click(front: false, open: false, minimized: true, owned: true), .restore, "in background apps too"),
            (Click(front: false, open: false, minimized: true), .passThrough,
             "windows minimized by other means are the Dock's"),
            (Click(open: false, minimized: true), .passThrough, "and so are the frontmost app's own"),
            (Click(open: false), .passThrough, "windowless apps are the Dock's"),
            (Click(minimized: true, fullscreen: true), .passThrough, "a fullscreen window keeps minimizing away"),
            (Click(modifiers: true), .passThrough, "modifier clicks stay native"),
            (Click(cycle: true, candidates: 3), .cycleWindows, "cycling comes before minimizing"),
            (Click(cycle: true, candidates: 1), .minimize, "a single window is minimized with cycling on"),
            (Click(minimize: false, cycle: true, candidates: 1), .passThrough, "cycling alone never minimizes it"),
            (Click(open: false, minimized: true, minimize: false, cycle: true), .passThrough, "nor restores"),
            (Click(front: false, minimize: false, cycle: true, candidates: 3), .passThrough,
             "nor touches a background app"),
            // The last two let the service skip counting candidates unless the app is
            // frontmost without a fullscreen window: the count would buy nothing there.
            (Click(fullscreen: true, cycle: true, candidates: 3), .passThrough, "nor an app with a fullscreen window"),
            (Click(minimize: false, hide: true), .hide, "hiding hides the frontmost app"),
            (Click(open: false, minimize: false, hide: true), .passThrough, "with no windows the Dock opens a new one"),
            (Click(open: false, minimized: true, minimize: false, hide: true), .hide,
             "hiding works with every window minimized"),
            (Click(front: false, minimize: false, hide: true), .passThrough,
             "hiding leaves a background app to the Dock"),
            (Click(fullscreen: true, minimize: false, hide: true), .hide, "hiding works with a fullscreen window"),
            (Click(modifiers: true, minimize: false, hide: true), .passThrough, "hiding keeps modifier clicks native"),
            (Click(hide: true), .hide, "hiding wins if imported preferences enable both"),
            (Click(minimize: false, hide: true, candidates: 3), .hide, "hiding treats many windows as one app"),
            (Click(minimize: false, hide: true, cycle: true, candidates: 3), .cycleWindows,
             "cycling comes before hiding"),
        ]
        for (click, action, name) in cases {
            suite.expect(Support.action(appIsFrontmost: click.front, hasUnminimizedWindows: click.open,
                                        hasMinimizedWindows: click.minimized, hasFullscreenWindows: click.fullscreen,
                                        hasModifiers: click.modifiers, minimizeEnabled: click.minimize,
                                            hideEnabled: click.hide,
                                        cycleWindowsEnabled: click.cycle, cycleCandidateCount: click.candidates,
                                        ownsMinimize: click.owned) == action, "Dock click: \(name)")
        }
        for (captured, minimized, holds) in [([7, 8], [8, 9], true), ([7, 8], [9], false), ([], [9], false)]
            as [(Set<CGWindowID>, Set<CGWindowID>, Bool)] {
            suite.expect(Support.capturedMinimizeStillHolds(captured: captured, stillMinimized: minimized) == holds,
                         "a minimize of \(captured) \(holds ? "holds" : "is stale") with \(minimized) still down")
        }
        for (last, elapsed, decision) in [
            (nil, nil, .deriveFromState), (.minimize, 0.1, .swallow), (.minimize, 0.5, .toggle(.restore)),
            (.restore, 0.5, .toggle(.minimize)), (.minimize, 2, .deriveFromState),
                (.cycleWindows, 0.5, .deriveFromState),
            (.hide, 0.5, .deriveFromState), (.hide, 0.1, .swallow),
        ] as [(DockClickAction?, TimeInterval?, DockClickRepeatDecision)] {
            suite.expect(Support.repeatDecision(lastAction: last, elapsed: elapsed) == decision,
                         "a click \(elapsed ?? 0)s after \(String(describing: last)) is \(decision)")
        }
        for (id, isOwn) in [("com.sachinmitra.bento", true), ("com.sachinmitra.bento.dev", true),
                            ("com.example.editor", false), (nil, false)] {
            suite.expect(Support.isOwnBundleIdentifier(id) == isOwn,
                         "Dock clicks never target either build of this app: \(id ?? "nil")")
        }
        for (identifier, isMinimizeAll) in [("miniaturizeAll:", true), ("toggleCompactWindow:", false), (nil, false)] {
            suite.expect(Support.isVerifiedMinimizeAll(commandCharacter: "M", modifiers: 2,
                                                       identifier: identifier) == isMinimizeAll,
                         "Option-Command-M is Minimize All only by its identifier, not \(identifier ?? "without one")")
        }
    }

    /// Issue #1204: one app, four unminimized windows spread over three
    /// desktops, two of them on the desktop being looked at.
    private static func cycleChecks(_ suite: TestSuite) {
        for (ids, onScreen, candidates, last) in [
            ([1, 2, 3, 4], [1, 2], [0, 1], 1), ([1, 2, 3, 4], [2, 1], nil, 0), ([1, 2, 3, 4], [3], [2], 2),
            ([1, 2, 3], [3, 1, 2], nil, 1), ([nil, nil], [1, 2], [], nil),
        ] as [([CGWindowID?], [CGWindowID], Set<Int>?, Int?)] {
            let indices = Support.cycleCandidateIndices(windowIDs: ids, onScreenFrontToBack: onScreen)
            suite.expect(indices.last == last && candidates.map { $0 == Set(indices) } != false,
                         "with \(onScreen) on this desktop a click raises its rearmost window, never a guess or "
                             + "another desktop's")
        }
    }

    private static func ownershipChecks(_ suite: TestSuite) {
        // A bottom Dock reserves about 70 pt: only that strip counts, so a click
        // on a preview panel floating just above the Dock passes through.
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let bottom = CGRect(x: 0, y: 24, width: 1512, height: 888),
            left = CGRect(x: 70, y: 24, width: 1442, height: 958)
        for (point, visible, contains, name) in [
            (CGPoint(x: 700, y: 950), bottom, true, "inside the bottom strip"),
                (CGPoint(x: 700, y: 880), bottom, false, "above it"),
            (CGPoint(x: 700, y: 20), bottom, false, "at the top edge, where the Dock never lives"),
            (CGPoint(x: 40, y: 500), left, true, "inside a left strip"),
                (CGPoint(x: 700, y: 950), left, false, "below a left Dock"),
            (CGPoint(x: 700, y: 950), CGRect(x: 0, y: 24, width: 1512, height: 958), true,
             "in the edge band of an auto-hidden Dock"),
        ] {
            suite.expect(Support.dockStripContains(point, screenFrame: screen, visibleFrame: visible) == contains,
                         "a click \(name) \(contains ? "is" : "is not") on the Dock")
        }

        typealias Window = MouseAppExceptionSupport.Window
        let dock = Window(frame: screen, layer: 20, processID: 1267),
            covering = Window(frame: screen, layer: 24, processID: 4242)
        let point = CGPoint(x: 90, y: 930)
        // `hit` is what Accessibility finds under the pointer; without one it must not be asked.
        let cases: [(windows: [Window], point: CGPoint, hit: pid_t??, owns: Bool, name: String)] = [
            ([dock], point, nil, true, "an unobstructed Dock"),
            ([covering, dock], point, 4242, false, "a Dock covered by fullscreen content"),
            ([Window(frame: screen, layer: 24, processID: 501), dock], point, nil, true,
             "the Dock below this app's own panel"),
            // A screen recording overlay reports a full-display, opaque layer-24
            // window even while Accessibility reaches the Dock underneath it.
            ([covering, dock], point, 1267, true, "the Dock under an input-transparent recording overlay"),
            ([covering, dock], point, .some(nil), false, "a covered Dock without an Accessibility answer"),
            ([covering], point, nil, false, "a hidden Dock's parked icons"),
            ([covering, dock], CGPoint(x: screen.maxX + 100, y: point.y), nil, false, "a Dock on another display"),
            ([dock, covering], point, nil, true, "a Dock in front of a window"),
            ([Window(frame: screen, layer: 24, alpha: 0, processID: 4242), dock], point, nil, true,
             "a Dock under an invisible window"),
        ]
        for test in cases {
            var lookups = 0
            let owns = Support.dockOwnsPoint(test.point, windows: test.windows, dockProcessID: 1267, dockLayer: 20,
                                             ownProcessID: 501,
                                             accessibilityHitProcessID: { lookups += 1; return test.hit ?? 1267 })
            suite.expect(owns == test.owns && lookups == (test.hit == nil ? 0 : 1),
                         "\(test.name) \(test.owns ? "takes" : "does not take") the click, asking Accessibility only "
                             + "when covered")
        }
    }

    private static func entry(_ frame: CGRect, pid: Int32, number: UInt32) -> [String: Any] {
        [kCGWindowBounds as String: frame.dictionaryRepresentation, kCGWindowLayer as String: NSNumber(value: 0),
         kCGWindowAlpha as String: NSNumber(value: 1.0), kCGWindowOwnerPID as String: NSNumber(value: pid),
         kCGWindowNumber as String: NSNumber(value: number)]
    }

    /// Both window server scans read the same list and must keep
    /// disagreeing where they disagree today.
    private static func windowLookupChecks(_ suite: TestSuite) {
        typealias Server = WindowServerSupport
        let first = CGRect(x: 0, y: 0, width: 200, height: 200), second = CGRect(x: 200, y: 96, width: 200, height: 200)
        let neighbours = [entry(first, pid: 1001, number: 11), entry(second, pid: 1002, number: 12)]
        suite.expect(Server.bounds(from: neighbours[0]) == first && Server.bounds(from: [:]) == nil,
                     "a window's rectangle comes from its bounds entry and from nothing else")
        // Window snapping follows a dragged window through this lookup rather
        // than asking the window's own application, which answers on the main
        // thread that is busy redrawing that drag.
        suite.expect(Server.frame(ofWindowID: 12, in: neighbours) == second
                        && Server.frame(ofWindowID: 11, in: neighbours) == first
                        && Server.frame(ofWindowID: 99, in: neighbours) == nil
                               && Server.frame(ofWindowID: 11, in: []) == nil
                        && Server.ownerProcessID(ofWindowID: 12, in: neighbours) == 1002
                        && Server.ownerProcessID(ofWindowID: 99, in: neighbours) == nil,
                     "a window's rectangle and owner are found by its identifier, not its place in the list")
        func click(_ list: [[String: Any]], _ point: CGPoint, skipping pid: pid_t? = nil) -> (window: pid_t?,
                button: pid_t?) {
            (Server.windowCandidate(in: list, at: point, ownProcessID: 501) { $0 != pid }?.pid,
             Server.trafficLightCandidate(in: list, at: point, button: .close, ownProcessID: 501) { $0 != pid }?.pid)
        }
        let edge = click(neighbours, CGPoint(x: 200, y: 100))
        suite.expect(edge.window == 1001 && edge.button == 1002,
                     "a click on a far edge belongs to that window, a traffic light there to the window owning the "
                         + "pixel")
        let stacked = click([entry(first, pid: 1001, number: 11), entry(first, pid: 1002, number: 12)],
                            CGPoint(x: 20, y: 20), skipping: 1001)
        suite.expect(stacked.window == 1002 && stacked.button == nil,
                     "the click lookup carries on behind a window to leave alone, a traffic light click stops at it")
    }

    /// Unlike the click scan, hover must stop at our interactive surfaces
    /// before making any Accessibility call, even for a tiny raised panel.
    private static func hoverChecks(_ suite: TestSuite) {
        let frame = CGRect(x: -300, y: -200, width: 400, height: 400)
        func with(_ window: [String: Any], _ key: CFString, _ value: NSNumber?) -> [String: Any] {
            var window = window
            window[key as String] = value
            return window
        }
        let foreign = entry(frame, pid: 1001, number: 11), own = entry(frame, pid: 501, number: 12)
        let other = entry(frame, pid: 1002, number: 16), overlay = entry(frame, pid: 501, number: 15)
        let recording = with(entry(frame, pid: 1003, number: 17), kCGWindowLayer, 24)
        let elsewhere = entry(CGRect(x: 0, y: 0, width: 400, height: 400), pid: 501, number: 14)
        func check(_ windows: [[String: Any]], pointer: CGWindowID = 11, clickThrough: Set<CGWindowID> = [],
                   answers: Bool = true,
                   asks pid: pid_t?, _ name: String) {
            var asked: [pid_t] = []
            let result = FocusFollowsMouseSupport.queryWindow(in: windows, at: CGPoint(x: -200, y: -100),
                                                              pointerWindowID: pointer,
                                                              ownProcessID: 501,
                                                                  clickThroughWindowIDs: clickThrough) { pid in
                asked.append(pid)
                return answers ? pid : nil
            }
            suite.expect(result == (answers ? pid : nil) && asked == (pid.map { [$0] } ?? []), "hover: \(name)")
        }
        for layer in [0, 3, 25, 1_000] {
            let panel = with(entry(CGRect(x: -210, y: -110, width: 20, height: 20), pid: 501, number: 12),
                             kCGWindowLayer, layer as NSNumber)
            check([panel, foreign], asks: nil, "nothing is asked through an own panel at layer \(layer)")
        }
        check([own, foreign], asks: nil, "nor through an own ordinary window")
        check([foreign, own], asks: 1001, "a foreign window covering our panel gets exactly one query")
        check([], asks: nil, "an empty window list never falls back to a global query")
        check([with(foreign, kCGWindowOwnerPID, nil), foreign], asks: nil, "an unknown surface owner blocks")
        for pid: Int32 in [0, -1] {
            check([entry(frame, pid: pid, number: 13), foreign], asks: nil, "process \(pid) is never asked")
        }
        check([with(own, kCGWindowAlpha, 0), foreign], asks: 1001, "a fully invisible own surface does not block")
        check([with(own, kCGWindowAlpha, 0.1), foreign], asks: nil, "a translucent one does")
        check([elsewhere, foreign], asks: 1001, "our panel elsewhere on the displays does not matter")
        check([own, foreign], clickThrough: [12], asks: 1001, "a known click-through overlay passes hover on")
        check([own, foreign], clickThrough: [14], asks: nil, "only the exact window marked click-through is skipped")
        check([with(own, kCGWindowNumber, nil), foreign], clickThrough: [12], asks: nil,
              "an unidentified panel is not click-through")
        check([overlay, own, foreign], clickThrough: [15], asks: nil,
              "an overlay does not hide an interactive own panel")
        check([overlay, own, foreign], clickThrough: [12, 15], asks: 1001,
              "stacked click-through overlays pass hover on")
        check([foreign, own], clickThrough: [11], asks: 1001, "the allowlist never skips another app's surface")
        check([recording, foreign], asks: 1001, "the native target is followed through a recording overlay")
        check([recording, foreign], pointer: 17, asks: nil, "an overlay that receives input still blocks")
        check([foreign, other], pointer: 16, asks: 1002,
              "an input-transparent ordinary window does not obscure the target")
        check([foreign], pointer: 0, asks: nil, "without a native target visual order decides nothing")
        check([foreign], pointer: 16, asks: nil, "a target missing from the list selects no other window")
        check([own, foreign], pointer: 12, asks: nil, "a target owned by this app is never asked")
        check([own, foreign], pointer: 12, clickThrough: [12], asks: nil,
              "nor is focus redirected behind a mismatched one")
        check([foreign, other], answers: false, asks: 1001, "an unanswered query never falls through to another app")
        for layer in [-2_147_483_623, 4, 20, 24, 25] {
            check([with(foreign, kCGWindowLayer, layer as NSNumber), other], asks: nil,
                  "a surface at layer \(layer) is no app window")
        }
        check([with(foreign, kCGWindowLayer, nil), other], asks: nil, "nor is one of unknown depth")
    }
}
