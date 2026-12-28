// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
@testable import Bento

/// The menu bar item: its metrics, its place in the bar, the panel under it
/// and what brings the app back when the item is hidden.
enum StatusItemTests {
    static func run(_ suite: TestSuite) {
        metricChecks(suite)
        activationChecks(suite)
        anchorChecks(suite)
        visibilityChecks(suite)
        placementChecks(suite)
        reopenChecks(suite)
        allowanceChecks(suite)
    }

    private static func metricChecks(_ suite: TestSuite) {
        for (stored, kept) in [("standard", "standard"), ("banana", "compact")] {
            suite.expect(Defaults.sanitizedMenuBarMetricSpacing(stored) == kept,
                         "stored spacing \(stored) reads as \(kept)")
        }
        for (stored, kept) in [("bars", "bars"), ("banana", "values")] {
            suite.expect(Defaults.sanitizedMenuBarMetricAppearance(stored) == kept,
                         "stored appearance \(stored) reads as \(kept)")
        }
        suite.expect(MenuBarMetricAppearance.values.allowsCombinedTemperatures
                        && !MenuBarMetricAppearance.bars.allowsCombinedTemperatures,
                     "only numeric metrics combine usage and temperature")

        typealias Bar = MenuBarUsageBarSupport
        suite.expectClose(Bar.memoryFraction(used: 3, total: 4) ?? -1, 0.75, "memory bars use the used fraction")
        suite.expect(Bar.memoryFraction(used: 3, total: 0) == nil, "memory bars keep missing totals unavailable")
        suite.expectClose(Bar.clampedFraction(-0.2), 0, "bars clamp negative readings")
        suite.expectClose(Bar.clampedFraction(1.4), 1, "bars clamp readings above full")
        suite.expect(Bar.fillLevel(for: 0.5, steps: 16) == 8, "bars quantize fractions to visible fill steps")
        for (fraction, level) in [(0.69, Bar.Level.normal), (0.70, .elevated), (0.89, .elevated),
                                  (0.90, .critical)] {
            suite.expect(Bar.level(for: fraction) == level, "a bar at \(fraction) is \(level)")
        }
        suite.expect(Bar.level(for: 0.5, mediumPercent: 40, highPercent: 80) == .elevated
                        && Bar.level(for: 0.8, mediumPercent: 40, highPercent: 80) == .critical,
                            "custom thresholds change the level")
        let repaired = Bar.thresholds(medium: 100, high: 20)
        suite.expect(repaired.medium == 99 && repaired.high == 100, "invalid thresholds keep medium below high")
        suite.expect(Bar.sanitizedColorHex(" 64d2ff ", fallback: "#000000") == "#64D2FF"
                        && Bar.sanitizedColorHex("bad", fallback: "#FFD60A") == "#FFD60A",
                     "stored colors are normalized, and invalid ones use their visible fallback")
        let color = Bar.rgb(for: "#804020", fallback: "#000000")
        for (name, value, expected) in [("red", color.red, 128.0), ("green", color.green, 64),
                                        ("blue", color.blue, 32)] {
            suite.expectClose(value, expected / 255, "a bar color parses \(name)")
        }
        suite.expect(Bar.hex(red: 1, green: 0.5, blue: 0) == "#FF8000", "the color picker writes stable hex values")

        typealias Spacing = MenuBarSpacingSupport
        // Two digits at least, so 4% to 10% never moves the bar.
        for (value, minimum, reserve) in [("14%", 1, "88%"), ("999°", 1, "888°"), ("1.5M", 1, "8.8M"), ("", 1, ""),
                                          ("4%", 2, "88%"),
                                          ("14%", 2, "88%"), ("100%", 2, "888%")] {
            suite.expect(Spacing.digitMatchedReserve(for: value, minimumDigits: minimum) == reserve,
                         "'\(value)' with \(minimum) digits at least reserves '\(reserve)'")
        }
        for (digits, highWater, floor) in [(1, nil, 2), (3, 2, 3), (2, 3, 3)] as [(Int, Int?, Int)] {
            suite.expect(Spacing.compactFloor(currentDigits: digits, highWater: highWater) == floor,
                         "\(digits) digits after \(highWater ?? 0) reserve \(floor), so a block never shrinks back "
                             + "and wobbles")
        }
        suite.expect(Spacing.blockGlue(readableStyle: false, spacing: .standard) == " "
                        && Spacing.blockGlue(readableStyle: false, spacing: .compact) == "\u{200A}"
                        && Spacing.blockGlue(readableStyle: true, spacing: .compact) == " ",
                     "blocks join with a space, or a hair space in the compact dense style")
    }

    private static func activationChecks(_ suite: TestSuite) {
        typealias Anchor = StatusItemAnchorSupport
        let returns: [(to: Int32?, frontmost: Int32?, ownKey: Bool, reason: PanelCloseReason?, expected: Bool,
                       name: String)] = [
            (501, 900, false, .escape, true, "closing the panel hands activation back to the app before it"),
            (501, 900, false, .statusItem, true, "so does a second click on the icon"),
            (501, 900, false, .outsideClick, false, "a click outside leaves activation to what was clicked"),
            (501, 900, false, .action, false, "an action leaves activation to what it opened"),
            (501, 900, false, nil, false, "a close Bento did not ask for leaves activation alone"),
            (501, 777, false, .escape, false, "an app switched to while the panel was open keeps activation"),
            (501, 900, true, .escape, false, "a Bento window that took focus keeps Bento active"),
            (nil, 900, false, .escape, false, "a panel opened with Bento in front has nothing to hand back"),
            (900, 900, false, .escape, false, "Bento never hands activation back to itself"),
            (501, nil, false, .escape, false, "no known frontmost app means nothing is taken from anyone"),
        ]
        for test in returns {
            suite.expect(Anchor.shouldReturnActivation(to: test.to, ownPID: 900, frontmostPID: test.frontmost,
                                                       ownWindowIsKey: test.ownKey,
                                                           closeReason: test.reason) == test.expected, test.name)
        }
        let desktops: [(windows: [[UInt64]], visible: Set<UInt64>?, switches: Bool, name: String)] = [
            ([[1], [2]], [3, 7], true, "windows only on hidden desktops keep the app from getting activation"),
            ([[1], [2, 7]], [3, 7], false, "a window on a showing desktop lets it"),
            ([], [3, 7], false, "so does having no windows"),
            ([[]], [3, 7], false, "a leftover surface on no desktop is not a window"),
            ([[], [1]], [3, 7], true, "and does not hide one on a hidden desktop"),
            ([[1]], nil, false, "unknown desktops keep handing activation back"),
        ]
        for test in desktops {
            suite.expect(Anchor.handbackWouldSwitchDesktop(windowSpaces: test.windows,
                                                           visibleSpaces: test.visible) == test.switches,
                         test.name)
        }
        let changes: [(PanelActivationChange<Int>, current: Int?, expected: Int?, name: String)] = [
            (.appActivated(777), 501, 777, "another app becoming active replaces the remembered one"),
            (.appActivated(900), 501, 501, "Bento taking activation back keeps it"),
            (.appActivated(777), nil, 777, "an app activated after it was dropped becomes the one to return to"),
            (.activeSpaceChanged, 501, nil, "a desktop switch drops it"),
        ]
        for (change, current, expected, name) in changes {
            suite.expect(Anchor.panelActivationSource(after: change, current: current,
                                                      isOwnApp: { $0 == 900 }) == expected, name)
        }
        for (event, panel, isOwn) in [(26, 26, true), (31, 26, false), (0, 0, false),
                                      (26, nil, false)] as [(Int, Int?, Bool)] {
            suite.expect(Anchor.isPanelSelfClick(eventWindowNumber: event, panelWindowNumber: panel) == isOwn,
                         "a click in window \(event) \(isOwn ? "is" : "is not") the panel's own when it is "
                             + "\(panel ?? -1)")
        }
        MenuPanelRecoveryTests.run { suite.expect($0, $1) }
        MenuPanelKeyTests.run(suite)
    }

    private static func anchorChecks(_ suite: TestSuite) {
        typealias Anchor = StatusItemAnchorSupport
        for (click, middle, width, drift) in [(1135, 1452, 38, -317), (1452, 1135, 38, 317), (1150, 1144, 38, nil),
                                              (1186, 1144, 38, nil), (1188, 1144, 38, 44), (1240, 1144, 197, nil)]
            as [(CGFloat, CGFloat, CGFloat, CGFloat?)] {
            suite.expect(Anchor.anchorDriftX(clickX: click, reportedMidX: middle, buttonWidth: width) == drift,
                         "a click at \(click) on a \(width) pt item at \(middle) moves the panel only past the edge's "
                             + "slack")
        }
        // The built-in display and a taller one placed to its left.
        let builtIn = CGRect(x: 0, y: 0, width: 1470, height: 956),
            second = CGRect(x: -1920, y: 100, width: 1920, height: 1080)
        let frames: [(CGRect, trusted: Bool, name: String)] = [
            (CGRect(x: 1135, y: 932, width: 0, height: 0), false, "a frame with no size is never an anchor"),
            (CGRect(x: 1135, y: 950, width: 38, height: 37), false, "nor is an item parked above the top edge"),
            (CGRect(x: 1135, y: 919, width: 38, height: 37), true, "an item in the menu bar band is"),
            (CGRect(x: -1000, y: 1143, width: 38, height: 37), true, "the band follows each screen's own top edge"),
            (CGRect(x: 1135, y: 0, width: 38, height: 37), false,
             "a frame at the bottom of a screen is no menu bar item"),
        ]
        for (frame, trusted, name) in frames {
            suite.expect(Anchor.isTrustworthyStatusFrame(frame, screenFrames: [builtIn, second]) == trusted, name)
        }
        suite.expect(Anchor.menuBarBand > 0 && Anchor.isTrustworthyStatusFrame(frames[2].0, screenFrames: [builtIn]),
                     "a fullscreen screen reserves no menu bar, but an item revealed over it is still an anchor")

        // The panel keeps its top edge and its center while its content resizes.
        let area = CGRect(x: 0, y: 0, width: 1470, height: 932)
        func panel(_ height: CGFloat, midX: CGFloat = 1283, top: CGFloat = 932, in area: CGRect) -> CGRect {
            Anchor.pinnedPanelFrame(size: CGSize(width: 332, height: height), anchorMidX: midX, anchorTop: top,
                                    visibleFrame: area)
        }
        for height in [375, 633] as [CGFloat] {
            let frame = panel(height, in: area)
            suite.expect(frame.midX == 1283 && frame.maxY == 932 && frame.height == height,
                         "a \(height) pt panel grows downward, centered on its anchor")
        }
        suite.expect(panel(375, midX: 20, in: area).minX == 8 && panel(375, midX: 1465, in: area).maxX == 1462,
                     "a panel anchored past an edge stops at the margin")
        suite.expect(panel(375, midX: -1910, top: 1155, in: CGRect(x: -1920, y: 100, width: 1920, height: 1055))
                        == CGRect(x: -1912, y: 780, width: 332, height: 375),
                     "a display left of the built-in one clamps against its own negative origin")
        suite.expect(panel(633, midX: 700, top: 300, in: CGRect(x: 0, y: 0, width: 1470, height: 300)).maxY == 300,
                     "a screen too short for the panel still shows its top")
    }

    private static func visibilityChecks(_ suite: TestSuite) {
        typealias Spacing = MenuBarSpacingSupport
        suite.expect(Spacing.keepAwakeSignals(active: true, tint: .orange, style: .bento)
                        && Spacing.keepAwakeSignals(active: true, tint: .none, style: .coffee)
                        && !Spacing.keepAwakeSignals(active: false, tint: .orange, style: .coffee)
                        && !Spacing.keepAwakeSignals(active: true, tint: .none, style: .bento),
                     "an active Keep Awake brings back the glyph that shows it, unless it looks the same as the idle "
                         + "one")
        let glyphs: [(option: Bool, separate: Bool, metrics: Bool, length: Int, signal: Bool, hides: Bool,
                      name: String)] = [
            (true, false, true, 12, false, true,
             "the glyph hides when metrics render in the title and the option is on"),
            (false, false, true, 12, false, false, "it never hides while the option is off"),
            (true, false, true, 0, false, false, "an empty title keeps it, so the item can never turn invisible"),
            (true, false, false, 6, false, false, "a countdown-only title keeps it"),
            (true, true, true, 6, false, false, "separate metric items keep it in the otherwise empty main item"),
            (true, false, true, 12, true, false, "an update or a muted mic brings it back to carry the signal"),
        ]
        for test in glyphs {
            suite.expect(Spacing.shouldHideStatusIcon(optionEnabled: test.option, separateMetrics: test.separate,
                                                      metricsEnabled: test.metrics, renderedTitleLength: test.length,
                                                      mustShowForSignal: test.signal) == test.hides, test.name)
        }
        let items: [(separate: Bool, shown: Int, length: Int, signal: Bool, hides: Bool, name: String)] = [
            (true, 2, 0, false, true, "with separate metric items the whole main item may step aside"),
            (true, 0, 0, false, false, "without any the main item stays, so the app never vanishes"),
            (true, 2, 5, false, false, "a countdown renders in the main item and keeps it"),
            (false, 2, 0, false, false, "hiding the whole item needs the separate-items mode"),
            (true, 2, 0, true, false, "a signal brings the main item back"),
        ]
        for test in items {
            suite.expect(Spacing.shouldHideMainStatusItem(optionEnabled: true, separateMetrics: test.separate,
                                                          metricItemsShown: test.shown,
                                                              renderedTitleLength: test.length,
                                                          mustShowForSignal: test.signal) == test.hides, test.name)
        }
        // A pinned metric that momentarily has nothing to show keeps its item
        // instead of being taken away and put back every tick.
        let metrics: [(title: Bool, exists: Bool, empty: Int, keeps: Bool, name: String)] = [
            (true, false, 0, true, "a metric with something to show gets its own item"),
            (true, true, 0, true, "an item already showing a reading stays"),
            (false, true, 1, true, "a reading missing for a tick blanks its item"),
            (false, true, Spacing.emptyMetricRendersBeforeRemoval, false,
             "a reading that stops for good takes its item away"),
            (true, true, 99, true, "a reading that comes back keeps its item"),
            (false, false, 0, false, "a metric with nothing to show yet gets no item"),
        ]
        for test in metrics {
            suite.expect(Spacing.keepsMetricStatusItem(hasRenderedTitle: test.title, itemExists: test.exists,
                                                       consecutiveEmptyRenders: test.empty) == test.keeps, test.name)
        }
        for (active, shows, ends) in [(true, true, true), (false, true, true), (true, false, true),
                                      (true, true, false)] {
            suite.expect(Spacing.needsTitleRefreshTimer(keepAwakeActive: active, showsCountdown: shows,
                                                        hasEndDate: ends)
                            == (active && shows && ends), "only a visible finite countdown owns the title timer")
        }

        // Dynamic Island may take the icon's place, but only while it runs:
        // otherwise nothing on screen would lead back to the app.
        withDefaults("islandMenuBarIcon") { defaults in
            func hides(inFullscreen: Bool = false) -> Bool {
                Spacing.islandHidesStatusIcon(in: defaults, hiddenInFullscreen: inFullscreen)
            }
            defaults.set(true, forKey: AppFeature.notch.availabilityKey)
            defaults.set(true, forKey: DefaultsKey.notchEnabled)
            suite.expect(!hides(), "a running island leaves the icon alone until asked")
            defaults.set(true, forKey: DefaultsKey.notchHidesMenuBarIcon)
            suite.expect(hides(), "a running island takes the icon's place when asked")
            defaults.set(true, forKey: DefaultsKey.notchHideInFullscreen)
            suite.expect(!hides(inFullscreen: true) && hides(),
                         "the icon returns while the island is hidden in fullscreen")
            for key in [DefaultsKey.notchEnabled, AppFeature.notch.availabilityKey] {
                defaults.set(false, forKey: key)
                suite.expect(!hides(), "switching \(key) off brings the icon back")
                defaults.set(true, forKey: key)
            }
        }
    }

    private static func withDefaults(_ name: String, _ body: (UserDefaults) -> Void) {
        let domain = "com.sachinmitra.bento.tests.\(name)"
        let defaults = UserDefaults(suiteName: domain)!
        defaults.removePersistentDomain(forName: domain)
        body(defaults)
        defaults.removePersistentDomain(forName: domain)
    }

    private static func placementChecks(_ suite: TestSuite) {
        typealias Placement = StatusItemPlacementSupport
        withDefaults("statusItemPlacement") { defaults in
            func key(_ kind: String, _ item: String) -> String { "NSStatusItem \(kind) \(item)" }
            let first = "BentoMenuBarItem", metric = key("Preferred Position", "BentoMetric.cpu")
            suite.expect(Placement.placementGeneration(in: defaults) == 0
                            && Placement.mainAutosaveName(in: defaults) == first,
                         "the first generation uses the plain autosave name")
            // The coordinate macOS saves for the icon is what puts it back in
            // the same spot on the next launch. 3.3.3 deleted the one written
            // by the older recovery on every launch, which moved the icon to
            // where a first-time item goes and, on a full bar, out of sight.
            for position in [64.0, 320.5] {
                defaults.set(position, forKey: key("Preferred Position", first))
                Placement.clearRememberedVisibility(in: defaults)
                suite.expect(defaults.double(forKey: key("Preferred Position", first)) == position,
                             "an icon at \(position) keeps its spot through an update")
            }
            Placement.bumpPlacementGeneration(in: defaults)
            suite.expect(Placement.mainAutosaveName(in: defaults) == "\(first).1"
                            && defaults.object(forKey: key("Preferred Position", "\(first).1")) == nil
                            && defaults.object(forKey: key("Preferred Position", first)) == nil,
                         "a reset takes a new name, saves no position for it and drops the old one's")
            // Recovery keeps the spot the person arranged and only drops the
            // hidden state macOS remembered: an item that starts over with no
            // saved position is born against the notch, the first place a
            // crowded bar hides.
            defaults.set(280.0, forKey: key("Preferred Position", "\(first).1"))
            for kind in ["Visible", "VisibleCC"] { defaults.set(false, forKey: key(kind, "\(first).1")) }
            Placement.clearRememberedVisibility(in: defaults)
            suite.expect(defaults.double(forKey: key("Preferred Position", "\(first).1")) == 280
                            && Placement.mainAutosaveName(in: defaults) == "\(first).1"
                            && defaults.object(forKey: key("Visible", "\(first).1")) == nil
                            && defaults.object(forKey: key("VisibleCC", "\(first).1")) == nil,
                         "recovery drops both spellings of the hidden state and keeps the position and the name")
            // Orphan keys of older generations, the way a long-running install collects them.
            defaults.set(11.0, forKey: key("Preferred Position", first))
            defaults.set(false, forKey: key("Visible", first))
            defaults.set(false, forKey: key("VisibleCC", "\(first).1"))
            defaults.set(42.0, forKey: metric)
            Placement.bumpPlacementGeneration(in: defaults)
            let left = defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix("NSStatusItem")
                       && $0.contains(first) }
            suite.expect(left.isEmpty && Placement.mainAutosaveName(in: defaults) == "\(first).2",
                         "a reset gives the saved position up and sweeps orphaned names, not \(left)")
            defaults.set(Placement.maxPlacementGeneration, forKey: DefaultsKey.statusItemPlacementGeneration)
            defaults.set(false, forKey: key("Visible", "\(first).9999"))
            Placement.bumpPlacementGeneration(in: defaults)
            suite.expect(Placement.mainAutosaveName(in: defaults) == "\(first).1"
                            && defaults.object(forKey: key("Visible", "\(first).9999")) == nil,
                                "the generation wraps and still sweeps")
            suite.expect(defaults.double(forKey: metric) == 42, "recovering the main item leaves metric items alone")
        }

        for (onScreen, settling, grace, waits) in [(false, true, 3, true), (false, true, 0, false),
                                                   (true, false, 3, false)] {
            suite.expect(Placement.shouldKeepWaitingForSettlement(isOnScreen: onScreen, isSettling: settling,
                                                                  settlingGraceLeft: grace) == waits,
                         "recovery waits for a settling frame only while grace is left (\(grace))")
        }
        // Measured on macOS 26 with the app switched off under System Settings
        // > Menu Bar > "Allow in the Menu Bar": AppKit builds the status window
        // at the bottom-left origin of the main display (AX reports it at
        // -1,1295 38x24) and never moves it (issue #1394).
        let main = CGRect(x: 0, y: 0, width: 2304, height: 1296),
            portrait = CGRect(x: -1080, y: -173, width: 1080, height: 1920)
        let unplaced = CGRect(x: -1, y: -23, width: 38, height: 24)
        for (frame, settling, placed) in [(nil, true, false), (CGRect(x: 0, y: 0, width: 36, height: 0), true, false),
                                          (CGRect(x: 1792, y: 1269, width: 0, height: 0), true, false),
                                          (unplaced, false, false), (CGRect(x: 1792, y: 1269, width: 38, height: 24),
                                                                     false, true),
                                          (CGRect(x: -900, y: 1710, width: 38, height: 24), false, true)]
            as [(CGRect?, Bool, Bool)] {
            suite.expect(StatusItemAnchorSupport.isSettlingStatusFrame(frame) == settling,
                         "\(String(describing: frame)) settling: \(settling)")
            if let frame {
                suite.expect(Placement.isPlacedStatusFrame(frame, screenFrames: [main, portrait]) == placed,
                             "\(frame) placed: \(placed)")
            }
        }
        suite.expect(main.intersects(unplaced),
                     "the unplaced frame touches the screen, which is why intersection alone passed it")
    }

    private static func reopenChecks(_ suite: TestSuite) {
        typealias Sender = ReopenRequestSupport.Sender
        let workflow = "/System/Library/PrivateFrameworks/WorkflowKit.framework/XPCServices/"
            + "BackgroundShortcutRunner.xpc/Contents/MacOS/BackgroundShortcutRunner"
        let frameworks = "/System/Library/PrivateFrameworks/"
        // On macOS 27 the search field opened with Command-Space lives in the Siri app.
        let senders: [(id: String?, path: String?, isApp: Bool, opens: Bool)] = [
            ("com.apple.finder", "/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder", true, true),
            ("com.apple.dock", "/System/Library/CoreServices/Dock.app/Contents/MacOS/Dock", true, true),
            ("com.apple.Spotlight", nil, true, true),
            ("com.apple.campo", "/System/Applications/Siri AI.app/Contents/MacOS/Siri AI", true, true),
            ("com.apple.apps.launcher", nil, true, true),
            ("com.example.launcher", "/Applications/Launcher.app/Contents/MacOS/Launcher", true, true),
            ("com.example.ShortcutLauncher", nil, true, true),
            // open(1) is gone by the time the event is read.
            (nil, nil, false, true),
            (nil, "/usr/bin/osascript", false, true),
            ("com.apple.WorkflowKit.BackgroundShortcutRunner", workflow, true, false),
            // The same runner before LaunchServices lists it.
            (nil, workflow, false, false),
            ("com.apple.shortcuts", nil, true, false),
            ("com.apple.Siri", nil, true, false),
            (nil, "/usr/libexec/linkd", false, false),
            (nil, frameworks + "VoiceShortcuts.framework/Versions/A/Support/siriactionsd", false, false),
            (nil, frameworks + "IntelligenceFlowRuntime.framework/Versions/A/intelligenceflowd", false, false),
        ]
        for (id, path, isApp, opens) in senders {
            let sender = Sender(bundleIdentifier: id, executablePath: path, isApplication: isApp)
            suite.expect(ReopenRequestSupport.isPersonOpeningApp(sender) == opens,
                         "a reopen from \(id ?? path ?? "nobody") \(opens ? "brings the app back" : "opens nothing")")
        }
        suite.expect(ReopenRequestSupport.isPersonOpeningApp(nil), "an event without a sender brings the app back")
        let daemon = Sender(bundleIdentifier: nil, executablePath: "/usr/libexec/linkd", isApplication: false)
        let finder = Sender(bundleIdentifier: "com.apple.finder",
                            executablePath: "/System/Library/CoreServices/Finder.app",
                            isApplication: true)
        suite.expect(ReopenRequestSupport.logName(daemon) == "linkd"
                        && ReopenRequestSupport.logName(finder) == "com.apple.finder",
                     "the log names the sender by bundle identifier, or by executable without its path")
    }

    /// macOS 26 lets the person switch an app's menu bar items off per app,
    /// and remembers the choice in Control Center's group container.
    private static func allowanceChecks(_ suite: TestSuite) {
        func tracked(_ id: String, allowed: Bool?) -> [[String: Any]] {
            var entry: [String: Any] = ["location": ["bundle": ["_0": id]],
                                        "menuItemLocations": [["bundle": ["_0": id]]]]
            entry["isAllowed"] = allowed
            return [["bundle": ["_0": id]], entry]
        }
        let applications: [Any] = tracked("com.lowtechguys.Clop", allowed: true) + tracked("com.sachinmitra.bento",
                allowed: false)
            + tracked("com.sachinmitra.bento.dev", allowed: true) + tracked("com.example.legacy", allowed: nil)
        for (id, verdict) in [("com.sachinmitra.bento", MenuBarAllowanceSupport.Allowance.disallowed),
                              ("com.sachinmitra.bento.dev", .allowed),
                              ("com.example.legacy", .unknown), ("com.example.absent", .unknown)] {
            suite.expect(MenuBarAllowanceSupport.allowance(forBundleID: id,
                                                           trackedApplications: applications) == verdict,
                         "Allow in the Menu Bar reads as \(verdict) for \(id)")
        }
        suite.expect(MenuBarAllowanceSupport.allowance(forBundleID: "com.sachinmitra.bento",
                                                       trackedApplications: ["garbage", 3])
                        == .unknown, "a malformed store is no verdict")
        // On disk the value of trackedApplications is itself a binary plist.
        func plist(_ value: Any) -> Data { try! PropertyListSerialization.data(fromPropertyList: value, format: .binary,
                options: 0) }
        for (data, verdict) in [(plist(["trackedApplications": plist(applications), "showSpotlight": false]),
                                 MenuBarAllowanceSupport.Allowance.disallowed),
                                (Data([0, 1]), .unknown)] {
            suite.expect(MenuBarAllowanceSupport.allowance(forBundleID: "com.sachinmitra.bento",
                                                           groupContainerPlist: data) == verdict,
                         "the store on disk decodes to \(verdict)")
        }
        suite.expect(Strings.enUS.menuBarIconDisallowedBody.contains("Allow in the Menu Bar"),
                     "the hint names the System Settings switch by its own label")
    }
}
