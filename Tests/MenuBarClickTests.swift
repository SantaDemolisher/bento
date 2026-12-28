// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit

/// Bento: menuclick.
enum MenuBarClickTests {
    enum ReviewDefaults { static var current: UserDefaults! }
    static var appearance = MenuBarMetricAppearance.allCases[0]
    static var spacing = MenuBarMetricSpacing.allCases[0]
    enum SystemMonitor {
        static let fanTelemetryCount = 2
        static let fanTelemetryAvailable = true
    }
    enum PowerSampler { static let hasInternalBattery = true }
    enum WiFiSignalReader { static let hasInterface = true }

    static func run(_ suite: TestSuite) {
        // The real pointer must not land on a button these tests draw.
        let realPointer = MenuBarTitleHitTest.pointer
        MenuBarTitleHitTest.pointer = { NSPoint(x: -10_000, y: -10_000) }
        defer { MenuBarTitleHitTest.pointer = realPointer }
        let domain = "com.sachinmitra.bento.tests.menu-bar-click"
        let defaults = UserDefaults(suiteName: domain)!
        defaults.removePersistentDomain(forName: domain)
        ReviewDefaults.current = defaults
        defer {
            defaults.removePersistentDomain(forName: domain)
            ReviewDefaults.current = nil
        }
        destinations(suite)
        closing(suite)
        focusRequests(suite)
        drawnTitles(suite, defaults: defaults)
        combinedTemperatures(suite, defaults: defaults)
        compactIsNarrower(suite)
        readingsKeepingTheItem(suite, defaults: defaults)
        gapsAndEdges(suite)
        stackedLines(suite)
        topPadding(suite)
        missingReadings(suite)
        pointerPosition(suite)
        statusItemClicks(suite)
        titleIsUnchanged(suite)
    }

    // MARK: Destinations

    private static func destinations(_ suite: TestSuite) {
        let all = PanelSectionID.allCases
        let expected: [MenuBarMetric: MenuPanelFocusTarget] = [
            .battery: .section(.power), .batteryTime: .section(.power), .batteryTemperature: .section(.power),
            .wifi: .section(.wifi), .peripheralBattery: .section(.bluetooth), .fanSpeed: .section(.fanControl),
            .cpu: .metric(.cpu), .cpuTemperature: .metric(.cpu), .gpu: .metric(.gpu), .gpuTemperature: .metric(.gpu),
            .memory: .metric(.memory), .network: .metric(.network), .diskUsage: .metric(.disk),
            .diskActivity: .metric(.disk), .power: .metric(.power), .connectedDevices: .metric(.connectedDevices),
        ]
        for metric in MenuBarMetric.allCases {
            suite.expect(MenuBarClickSupport.destination(for: .metric(metric), visibleSections: all) == expected[metric],
                         "\(metric) opens its own tab or details")
            suite.expect(MenuBarClickSupport.destination(for: .metric(metric), visibleSections: [.today])
                            == .metric(metric.detailKind),
                         "\(metric) opens its details when its tab is hidden")
            suite.expect(MenuBarClickTarget(mark: metric.rawValue) == .metric(metric), "\(metric)'s mark reads back")
        }
        suite.expect(MenuBarClickSupport.destination(for: .icon, visibleSections: [.today, .overview]) == .section(.overview)
                     && MenuBarClickSupport.destination(for: .icon, visibleSections: [.mixer, .wifi]) == .section(.mixer)
                     && MenuBarClickSupport.destination(for: .icon, visibleSections: []) == .normal,
                     "the icon opens Overview, or the first tab when Overview is hidden")
        suite.expect(MenuBarClickSupport.destination(for: .countdown, visibleSections: all) == .section(.keepAwake)
                     && MenuBarClickSupport.destination(for: .countdown, visibleSections: [.today, .overview]) == .section(.overview)
                     && MenuBarClickSupport.destination(for: .countdown, visibleSections: [.mixer]) == .section(.mixer),
                     "the countdown opens Keep Awake, or what the icon opens without it")
        suite.expect(PanelSectionID.allCases.allSatisfy {
                         MenuBarClickSupport.destination(for: .section($0), visibleSections: all) == .section($0)
                     }, "a pinned tab's icon opens that tab")
        suite.expect(MenuBarClickSupport.destination(for: .section(.home), visibleSections: [.wifi, .overview]) == .section(.overview)
                     && MenuBarClickSupport.destination(for: .section(.home), visibleSections: []) == .normal,
                     "a pinned tab that left the panel opens what the icon opens")
        suite.expect(MenuBarClickSupport.closesPanel(isOpen: true, lastClick: .section(.wifi), click: .section(.wifi))
                     && !MenuBarClickSupport.closesPanel(isOpen: true, lastClick: .section(.wifi), click: .section(.home))
                     && !MenuBarClickSupport.closesPanel(isOpen: true, lastClick: .metric(.wifi), click: .section(.wifi)),
                     "a second click on a pinned tab closes it; another pin moves the panel")
        suite.expect(MenuBarClickTarget(mark: nil) == .icon && MenuBarClickTarget(mark: "unknown") == .icon
                     && MenuBarClickTarget(mark: MenuBarClickSupport.countdownMark) == .countdown,
                     "no mark or an unknown one is the icon")
    }

    private static func closing(_ suite: TestSuite) {
        func closes(_ isOpen: Bool, _ last: MenuBarClickTarget?, _ click: MenuBarClickTarget) -> Bool {
            MenuBarClickSupport.closesPanel(isOpen: isOpen, lastClick: last, click: click)
        }
        for target in [MenuBarClickTarget.icon, .countdown, .metric(.battery)] {
            suite.expect(closes(true, target, target), "a second click on \(target) closes the panel")
            suite.expect(!closes(false, target, target), "a click on \(target) opens a closed panel")
        }
        suite.expect(!closes(true, .icon, .metric(.battery)) && !closes(true, .metric(.battery), .icon)
                     && !closes(true, .metric(.battery), .metric(.batteryTime))
                     && !closes(true, .metric(.battery), .countdown),
                     "a click on something else never closes the panel, even when both lead to one tab")
        suite.expect(!closes(true, nil, .icon) && !closes(true, nil, .metric(.battery)) && !closes(true, nil, .countdown),
                     "the first click goes where it says in a panel that no click opened")
    }

    class PanelFixture {
        var selectedMetric: MetricDetailKind?
        var selectedSection = PanelSectionID.today
        var focusedSection: PanelSectionID?
        var appliedFocus: MenuPanelFocusRequest?
        func isSectionVisible(_ section: PanelSectionID) -> Bool { true }
    }

    private static func focusRequests(_ suite: TestSuite) {
        let panel = Panel()
        let overview = MenuPanelFocusRequest(target: .section(.overview), serial: 1)
        panel.applyFocus(overview)
        suite.expect(panel.selectedSection == .overview, "the panel goes to the tab that was clicked")
        panel.selectedSection = .mixer
        panel.applyFocus(overview)
        suite.expect(panel.selectedSection == .mixer, "a panel that comes back by itself keeps the tab chosen since")
        panel.applyFocus(MenuPanelFocusRequest(target: .metric(.cpu), serial: 2))
        suite.expect(panel.selectedMetric == .cpu, "the panel goes to the details that were clicked")
        panel.applyFocus(MenuPanelFocusRequest(target: .section(.overview), serial: 3))
        suite.expect(panel.selectedMetric == nil && panel.selectedSection == .overview,
                     "clicking a tab's item again leaves the details for it")
    }

    // MARK: Titles

    private static let icon = NSImage(size: NSSize(width: 26, height: 20), flipped: false) { rect in
        NSColor.black.setFill()
        rect.fill()
        return true
    }

    private static func snapshot() -> SystemSnapshot {
        var snapshot = MenuBarRenderer.estimatedSnapshot(fanCount: 2)
        snapshot.wifi = .connected(bars: 3)
        return snapshot
    }

    /// The main item's title as `performRefresh` puts it together.
    private static func title(_ metrics: [MenuBarMetric], snapshot: SystemSnapshot = snapshot(),
                              countdown: String? = nil, glyphHidden: Bool = false) -> NSAttributedString {
        let readings = MenuBarRenderer.attributed(for: snapshot, metrics: metrics,
                                                  allowStacked: countdown == nil, linePrefix: " ")
        let full = NSMutableAttributedString()
        if !glyphHidden {
            full.append(readings.string.contains("\n") ? NSAttributedString(string: " ") : MenuBarRenderer.gap())
        }
        if let countdown { full.append(MenuBarClickSupport.countdown(countdown)) }
        if countdown != nil, readings.length > 0 { full.append(NSAttributedString(string: "  ")) }
        full.append(readings)
        return styled(full)
    }

    /// Battery and Wi-Fi as the bar draws them, in points.
    private static func compactIsNarrower(_ suite: TestSuite) {
        let before = spacing
        defer { spacing = before }
        func width(_ choice: MenuBarMetricSpacing, _ percent: Int, _ metrics: [MenuBarMetric] = [.battery, .wifi]) -> CGFloat {
            spacing = choice
            var snapshot = snapshot()
            snapshot.power?.chargePercent = percent
            return title(metrics, snapshot: snapshot).size().width
        }
        // Standard first, then compact, so a shared cache entry would show.
        let standard = width(.standard, 90), compact = width(.compact, 90)
        print("menu bar title, battery 90% and Wi-Fi: standard \(standard) pt, compact \(compact) pt")
        suite.expect(compact <= standard - 10, "compact is clearly narrower than standard")
        suite.expect(width(.compact, 90, [.battery]) <= width(.compact, 100, [.battery]) - 7
                        && width(.compact, 9, [.battery]) == width(.compact, 90, [.battery]),
                     "compact reserves two digits for the battery")
        suite.expect(width(.standard, 90) == width(.standard, 100) && width(.standard, 90) == standard,
                     "standard keeps its width at every charge")
    }

    private static func readingsKeepingTheItem(_ suite: TestSuite, defaults: UserDefaults) {
        let keys = [DefaultsKey.menuBarBattery, DefaultsKey.menuBarWiFi, DefaultsKey.notchHidesMenuBarIcon]
        defer { keys.forEach(defaults.removeObject(forKey:)) }
        for metric in MenuBarMetric.allCases { defaults.set(true, forKey: metric.feature.availabilityKey) }
        defaults.set(true, forKey: DefaultsKey.menuBarBattery)
        defaults.set(true, forKey: DefaultsKey.menuBarWiFi)
        suite.expect(MenuBarMetric.keepingItem(in: defaults).isEmpty, "nothing to say until the icon is hidden")
        defaults.set(true, forKey: DefaultsKey.notchHidesMenuBarIcon)
        defaults.set(false, forKey: DefaultsKey.menuBarBattery)
        suite.expect(MenuBarMetric.keepingItem(in: defaults) == [.wifi], "Wi-Fi alone keeps the item and can be removed")
        defaults.set(true, forKey: DefaultsKey.menuBarBattery)
        suite.expect(MenuBarMetric.keepingItem(in: defaults) == [.battery, .wifi], "the readings that keep Bento in the bar are named")
        for metric in MenuBarMetric.keepingItem(in: defaults) { defaults.set(false, forKey: metric.defaultsKey) }
        suite.expect(MenuBarMetric.keepingItem(in: defaults).isEmpty, "and removing them leaves none")
    }

    private static func styled(_ title: NSMutableAttributedString) -> NSAttributedString {
        let stacked = title.string.contains("\n")
        let range = NSRange(location: 0, length: title.length)
        title.addAttribute(.font, value: MenuBarRenderer.statusFont(stacked: stacked), range: range)
        if stacked {
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .left
            paragraph.lineBreakMode = .byClipping
            paragraph.minimumLineHeight = MenuBarRenderer.statusLineHeight(stacked: true)
            paragraph.maximumLineHeight = MenuBarRenderer.statusLineHeight(stacked: true)
            title.addAttributes([.paragraphStyle: paragraph, .baselineOffset: -0.4], range: range)
        }
        return title
    }

    /// Set up like the main item. Without a window, the status bar cell doesn't
    /// put its title inside the button, so this uses one that's never shown.
    private static func button(_ title: NSAttributedString, glyphHidden: Bool = false, extraWidth: CGFloat = 0,
                               height: CGFloat = 24, rightToLeft: Bool = false) -> (NSStatusBarButton, NSWindow) {
        let button = NSStatusBarButton(frame: NSRect(x: 0, y: 0, width: 100, height: height))
        if rightToLeft { button.userInterfaceLayoutDirection = .rightToLeft }
        button.image = glyphHidden ? NSImage() : icon
        button.imagePosition = .imageLeading
        button.alignment = .left
        button.cell?.lineBreakMode = .byClipping
        button.cell?.usesSingleLineMode = false
        button.font = MenuBarRenderer.statusFont(stacked: title.string.contains("\n"))
        button.attributedTitle = title
        button.frame = NSRect(x: 0, y: 0, width: button.fittingSize.width + extraWidth, height: height)
        let window = NSWindow(contentRect: button.frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView!.addSubview(button)
        button.layoutSubtreeIfNeeded()
        return (button, window)
    }

    private static func target(_ x: CGFloat, _ y: CGFloat? = nil, in button: NSButton) -> MenuBarClickTarget {
        MenuBarClickTarget(mark: MenuBarTitleHitTest.mark(at: CGPoint(x: x, y: y ?? button.bounds.midY), in: button))
    }

    private static func regions(_ button: NSButton) -> [MenuBarTitleHitTest.Region] {
        MenuBarTitleHitTest.regions(in: button.attributedTitle,
                                    titleRect: (button.cell as! NSButtonCell).titleRect(forBounds: button.bounds))
    }

    private static func bitmap(_ button: NSButton) -> NSBitmapImageRep {
        let bitmap = button.bitmapImageRepForCachingDisplay(in: button.bounds)!
        button.cacheDisplay(in: button.bounds, to: bitmap)
        return bitmap
    }

    /// The x positions, in points, where the button really draws something.
    private static func inkedColumns(_ button: NSButton) -> [CGFloat] {
        let bitmap = bitmap(button)
        let scale = CGFloat(bitmap.pixelsWide) / button.bounds.width
        return (0..<bitmap.pixelsWide).filter { x in
            (0..<bitmap.pixelsHigh).contains { (bitmap.colorAt(x: x, y: $0)?.alphaComponent ?? 0) > 0.1 }
        }.map { (CGFloat($0) + 0.5) / scale }
    }

    /// Every pixel a title draws has to be in the click area of the metric that
    /// drew it, whatever the appearance, spacing, icon or layout direction.
    private static func drawnTitles(_ suite: TestSuite, defaults: UserDefaults) {
        let metrics = MenuBarMetric.allCases
        for appearance in MenuBarMetricAppearance.allCases {
            for spacing in MenuBarMetricSpacing.allCases {
                for (preset, label) in zip(MenuBarPreset.allCases, MenuBarLabelStyle.allCases) {
                    self.appearance = appearance
                    self.spacing = spacing
                    defaults.set(preset.rawValue, forKey: DefaultsKey.menuBarPreset)
                    defaults.set(label.rawValue, forKey: DefaultsKey.menuBarLabelStyle)
                    for (glyphHidden, rightToLeft) in [(false, false), (true, false), (false, true)] {
                        checkDrawnTitle(suite, metrics: metrics, glyphHidden: glyphHidden, rightToLeft: rightToLeft,
                                        name: "\(appearance) \(spacing) \(preset) hidden \(glyphHidden) RTL \(rightToLeft)")
                    }
                }
            }
        }
        defaults.removeObject(forKey: DefaultsKey.menuBarPreset)
        defaults.removeObject(forKey: DefaultsKey.menuBarLabelStyle)
        appearance = MenuBarMetricAppearance.allCases[0]
        spacing = MenuBarMetricSpacing.allCases[0]
        checkDrawnTitle(suite, metrics: [.battery, .wifi], countdown: "1:05", name: "a countdown")
    }

    private static func checkDrawnTitle(_ suite: TestSuite, metrics: [MenuBarMetric], countdown: String? = nil,
                                        glyphHidden: Bool = false, rightToLeft: Bool = false, name: String) {
        let (button, window) = button(title(metrics, countdown: countdown, glyphHidden: glyphHidden),
                                      glyphHidden: glyphHidden, extraWidth: 10, rightToLeft: rightToLeft)
        defer { window.close() }
        let areas = regions(button)
        let marks = (countdown == nil ? [] : [MenuBarClickSupport.countdownMark]) + metrics.map(\.rawValue)
        suite.expect(areas.map(\.mark) == marks, "every reading has one click area, in order: \(name)")
        let image = (button.cell as! NSButtonCell).imageRect(forBounds: button.bounds)
        let ink = inkedColumns(button).filter { glyphHidden || $0 < image.minX || $0 > image.maxX }
        suite.expect(!ink.isEmpty && ink.allSatisfy { x in
            areas.contains { x > $0.frame.minX - 1 && x < $0.frame.maxX + 1 }
        }, "nothing is drawn outside the click areas: \(name)")
        suite.expect(areas.allSatisfy { area in ink.contains { $0 > area.frame.minX && $0 < area.frame.maxX } },
                     "every click area has something drawn in it: \(name)")
        suite.expect(areas.allSatisfy {
            target($0.frame.midX, in: button) == MenuBarClickTarget(mark: $0.mark)
        }, "a click in the middle of a reading is on it: \(name)")
        if !glyphHidden {
            suite.expect([image.minX, image.midX, image.maxX].allSatisfy { target($0, in: button) == .icon },
                         "a click anywhere on the icon is on it: \(name)")
        }
    }

    private static func combinedTemperatures(_ suite: TestSuite, defaults: UserDefaults) {
        defaults.set(true, forKey: DefaultsKey.menuBarCombineTemperatures)
        for appearance in MenuBarMetricAppearance.allCases where appearance.allowsCombinedTemperatures {
            self.appearance = appearance
            for metrics: [MenuBarMetric] in [
                [.cpu, .cpuTemperature, .gpu, .gpuTemperature, .battery, .batteryTemperature],
                [.cpuTemperature, .cpu, .gpuTemperature, .gpu, .batteryTemperature, .battery],
            ] {
                let (button, window) = button(title(metrics))
                defer { window.close() }
                let areas = regions(button)
                suite.expect(areas.map(\.mark) == ["cpu", "gpu", "battery"],
                             "a reading and its temperature are one thing to click, in either order: \(appearance)")
                let span = stride(from: areas[0].frame.minX, through: areas[0].frame.maxX, by: 0.5)
                suite.expect(span.allSatisfy { target($0, in: button) == .metric(.cpu) },
                             "a click anywhere on the two is on the reading: \(appearance)")
            }
            let (button, window) = button(title([.batteryTemperature]))
            defer { window.close() }
            suite.expect(regions(button).map(\.mark) == ["batteryTemperature"],
                         "a temperature on its own is its own thing to click: \(appearance)")
        }
        appearance = MenuBarMetricAppearance.allCases[0]
        defaults.removeObject(forKey: DefaultsKey.menuBarCombineTemperatures)
    }

    private static func gapsAndEdges(_ suite: TestSuite) {
        for glyphHidden in [false, true] {
            let (button, window) = button(title([.battery, .wifi], countdown: "5 min", glyphHidden: glyphHidden),
                                          glyphHidden: glyphHidden, extraWidth: 20)
            defer { window.close() }
            let areas = regions(button).map(\.frame)
            let things: [MenuBarClickTarget] = [.countdown, .metric(.battery), .metric(.wifi)]
            for (index, pair) in zip(areas, areas.dropFirst()).enumerated() {
                let middle = (pair.0.maxX + pair.1.minX) / 2
                suite.expect(pair.1.minX > pair.0.maxX
                             && target(middle - 0.5, in: button) == things[index]
                             && target(middle + 0.5, in: button) == things[index + 1],
                             "each half of a gap belongs to the nearer thing, glyph hidden \(glyphHidden)")
            }
            suite.expect(target(0, in: button) == (glyphHidden ? .countdown : .icon)
                         && target(button.bounds.maxX, in: button) == .metric(.wifi),
                         "the outer padding belongs to the nearest thing, glyph hidden \(glyphHidden)")
            // The countdown is shorter than the blocks beside it.
            suite.expect([0, button.bounds.maxY].allSatisfy { y in
                zip(areas, things).allSatisfy { area, thing in
                    target(area.minX + 1, y, in: button) == thing && target(area.maxX - 1, y, in: button) == thing
                }
            }, "each thing keeps the whole height of the bar, glyph hidden \(glyphHidden)")
            let image = (button.cell as! NSButtonCell).imageRect(forBounds: button.bounds)
            if !glyphHidden {
                let middle = (image.maxX + areas[0].minX) / 2
                suite.expect(target(middle - 0.5, in: button) == .icon && target(middle + 0.5, in: button) == .countdown,
                             "the space after the icon is shared with the first thing beside it")
            }
        }
        let (button, window) = button(NSAttributedString(string: ""))
        defer { window.close() }
        suite.expect([0, button.bounds.midX, button.bounds.maxX].allSatisfy { target($0, in: button) == .icon },
                     "an item with no title is all icon")
    }

    private static func stackedLines(_ suite: TestSuite) {
        // The renderer draws a block's label and value on one line of text, so
        // two lines are put together here from its own separators.
        func part(_ text: String, _ metric: MenuBarMetric) -> NSAttributedString {
            NSAttributedString(string: text, attributes: [MenuBarTitleHitTest.mark: metric.rawValue])
        }
        let lines = NSMutableAttributedString(string: " ")
        for piece in [part("CPU 12%", .cpu), NSAttributedString(string: " │ "), part("BAT 80%", .battery),
                      NSAttributedString(string: "\n "), part("RAM 40% USED", .memory),
                      NSAttributedString(string: " │ "), part("NET", .network)] {
            lines.append(piece)
        }
        let (button, window) = button(styled(lines))
        defer { window.close() }
        let areas = regions(button)
        suite.expect(areas.map(\.mark) == ["cpu", "battery", "memory", "network"]
                     && areas[0].frame.minY == areas[1].frame.minY && areas[2].frame.minY == areas[3].frame.minY
                     && areas[0].frame.maxY <= areas[2].frame.minY,
                     "each line's readings have click areas at that line's height")
        suite.expect(areas.allSatisfy { target($0.frame.midX, $0.frame.midY, in: button) == MenuBarClickTarget(mark: $0.mark) },
                     "a click on either line is on what that line shows there")
        suite.expect(target(areas[2].frame.maxX - 2, 0, in: button) == .metric(.battery)
                     && target(areas[2].frame.maxX - 2, button.bounds.maxY, in: button) == .metric(.memory),
                     "the space above and below belongs to the nearest line")
        let bitmap = bitmap(button)
        let scale = CGFloat(bitmap.pixelsHigh) / button.bounds.height
        suite.expect(areas.allSatisfy { area in
            (Int(area.frame.minX * scale)..<Int(area.frame.maxX * scale)).contains { x in
                (Int(area.frame.minY * scale)..<min(bitmap.pixelsHigh, Int(area.frame.maxY * scale))).contains { y in
                    (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.3
                }
            }
        }, "both lines are drawn where their click areas are")
    }

    private static func missingReadings(_ suite: TestSuite) {
        var empty = snapshot()
        empty.power = nil
        empty.wifi = nil
        let (button, window) = button(title([.battery, .cpu, .wifi, .memory], snapshot: empty))
        defer { window.close() }
        suite.expect(regions(button).map(\.mark) == ["cpu", "memory"], "a metric with no reading has no click area")
        suite.expect(target(button.bounds.maxX, in: button) == .metric(.memory), "what is drawn takes its place")
    }

    private static func topPadding(_ suite: TestSuite) {
        let readings = [
            MenuBarTitleHitTest.Region(mark: "battery", frame: CGRect(x: 5, y: 4, width: 20, height: 9)),
            MenuBarTitleHitTest.Region(mark: "wifi", frame: CGRect(x: 29, y: 13, width: 14, height: 9)),
        ]
        suite.expect(MenuBarTitleHitTest.mark(at: CGPoint(x: 35, y: 0), icon: nil, regions: readings) == "wifi"
                     && MenuBarTitleHitTest.mark(at: CGPoint(x: 15, y: 0), icon: nil, regions: readings) == "battery",
                     "the upper padding opens the reading in that column even with uneven lines")
    }

    // MARK: Clicks

    private static func event(_ type: NSEvent.EventType, at point: NSPoint, age: TimeInterval = 0) -> NSEvent? {
        let timestamp = ProcessInfo.processInfo.systemUptime - age
        if type == .keyDown {
            return NSEvent.keyEvent(with: type, location: point, modifierFlags: [], timestamp: timestamp, windowNumber: 0,
                                    context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false,
                                    keyCode: 49)
        }
        return NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: timestamp, windowNumber: 0,
                                  context: nil, eventNumber: 1, clickCount: 1, pressure: 1)
    }

    private static func pointerPosition(_ suite: TestSuite) {
        let (button, window) = button(title([.battery]))
        defer { window.close() }
        let inside = NSPoint(x: 40, y: 5)
        // Away from any button these tests make, so the event decides.
        MenuBarTitleHitTest.pointer = { NSPoint(x: -10_000, y: -10_000) }
        suite.expect(MenuBarTitleHitTest.point(of: event(.leftMouseUp, at: inside), in: button)
                        == CGPoint(x: 40, y: button.bounds.height - 5)
                     && MenuBarTitleHitTest.point(of: event(.rightMouseUp, at: inside), in: button) != nil,
                     "a mouse click is read in the button's own coordinates")
        suite.expect(MenuBarTitleHitTest.point(of: nil, in: button) == nil
                     && MenuBarTitleHitTest.point(of: event(.keyDown, at: inside), in: button) == nil,
                     "a VoiceOver or keyboard press has no position")
        suite.expect(MenuBarTitleHitTest.point(of: event(.leftMouseUp, at: inside, age: 2), in: button) == nil
                     && MenuBarTitleHitTest.point(of: event(.leftMouseUp, at: NSPoint(x: 900, y: 5)), in: button) == nil,
                     "an old click, or one somewhere else, isn't taken for this one")

        // macOS 27 passes every click at the item's middle, and the item's window isn't where it is
        // drawn.
        let onScreen = CGRect(x: 1177, y: 1000, width: button.bounds.width * 2, height: button.bounds.height * 2)
        let middle = NSPoint(x: button.bounds.midX, y: 5)
        MenuBarTitleHitTest.pointer = { NSPoint(x: 1177 + 6, y: 1000 + 4) }
        let left = MenuBarTitleHitTest.point(of: event(.leftMouseUp, at: middle), in: button, itemFrame: onScreen)
        MenuBarTitleHitTest.pointer = { NSPoint(x: 1177 + onScreen.width - 6, y: 1000 + onScreen.height - 4) }
        let right = MenuBarTitleHitTest.point(of: event(.leftMouseUp, at: middle), in: button, itemFrame: onScreen)
        let height = button.bounds.height
        func near(_ point: CGPoint?, _ x: CGFloat, _ y: CGFloat) -> Bool {
            point.map { abs($0.x - x) < 0.01 && abs($0.y - y) < 0.01 } == true
        }
        // The button draws top down, the screen counts bottom up.
        let flipped = button.isFlipped
        suite.expect(near(left, 3, flipped ? height - 2 : 2)
                        && near(right, button.bounds.width - 3, flipped ? 2 : height - 2),
                     "the pointer's place on the item decides, on both axes, not where the click event says it was")
        if let screen = NSScreen.screens.first {
            let item = CGRect(x: screen.frame.midX, y: screen.frame.maxY - 32, width: button.bounds.width, height: 24)
            MenuBarTitleHitTest.pointer = { NSPoint(x: item.minX + 7, y: screen.frame.maxY - 1) }
            suite.expect(near(MenuBarTitleHitTest.point(of: event(.leftMouseUp, at: middle), in: button, itemFrame: item),
                              7, flipped ? 0 : height),
                         "the screen edge above the item still uses the pointer's horizontal position")
        }
        MenuBarTitleHitTest.pointer = { NSPoint(x: -10_000, y: -10_000) }
    }

    static var NSApp = Application()
    final class Application { var currentEvent: NSEvent? }
    final class StatusItem {
        let button: NSStatusBarButton?
        init(_ button: NSStatusBarButton) { self.button = button }
    }
    class ControllerFixture {
        static let metricAutosavePrefix = "BentoMetric"
        var statusItem: StatusItem!
        var clipboardPreviewStatusItem: StatusItem?
        var metricStatusItemFocus: [String: MenuBarMetric] = [:]
        var onLeftClick: ((MenuBarClickTarget, NSStatusBarButton) -> Void)?
        var onRightClick: ((NSStatusBarButton?) -> Void)?
    }

    private static func statusItemClicks(_ suite: TestSuite) {
        let (main, window) = button(title([.battery, .wifi], countdown: "∞"))
        defer { window.close() }
        let (separate, separateWindow) = button(title([.cpu], glyphHidden: true), glyphHidden: true)
        defer { separateWindow.close() }
        separate.identifier = NSUserInterfaceItemIdentifier("BentoMetric.cpu")
        let controller = Controller()
        controller.statusItem = StatusItem(main)
        controller.metricStatusItemFocus = ["cpu": .cpu]
        var clicks: [MenuBarClickTarget] = []
        var buttons: [NSStatusBarButton?] = []
        controller.onLeftClick = { clicks.append($0); buttons.append($1) }
        controller.onRightClick = { buttons.append($0) }

        let image = (main.cell as! NSButtonCell).imageRect(forBounds: main.bounds)
        let places = [image.midX] + regions(main).map(\.frame.midX)
        for x in places {
            NSApp.currentEvent = event(.leftMouseUp, at: NSPoint(x: x, y: 12))
            controller.clicked()
        }
        suite.expect(clicks == [.icon, .countdown, .metric(.battery), .metric(.wifi)]
                     && buttons.allSatisfy { $0 === main },
                     "a click on the main item reports the icon, countdown or reading under it")

        for x in places {
            NSApp.currentEvent = event(.rightMouseUp, at: NSPoint(x: x, y: 12))
            controller.clicked()
        }
        suite.expect(controller.settingsDestination(for: main) == nil && clicks.count == 4 && buttons.count == 8,
                     "a right-click on the main item still opens its menu and no panel")

        clicks = []
        for press in [nil, event(.keyDown, at: NSPoint(x: places[2], y: 12))] {
            NSApp.currentEvent = press
            controller.clicked()
            controller.metricClicked(separate)
        }
        suite.expect(clicks == [.icon, .metric(.cpu), .icon, .metric(.cpu)] && buttons.last! === separate,
                     "a press with no position is on the icon, or on a separate item's own reading")
        suite.expect(controller.settingsDestination(for: separate) == MenuBarMetric.cpu.feature.settingsDestination,
                     "a separate item still opens its own settings")
    }

    // MARK: Appearance

    /// Marks must not change what is drawn, or make the title look new.
    private static func titleIsUnchanged(_ suite: TestSuite) {
        func unmarked(_ title: NSAttributedString) -> NSAttributedString {
            let copy = NSMutableAttributedString(attributedString: title)
            copy.removeAttribute(MenuBarTitleHitTest.mark, range: NSRange(location: 0, length: copy.length))
            return copy
        }
        for countdown in [nil, "1:05"] {
            let marked = title(MenuBarMetric.allCases, countdown: countdown)
            let (with, window) = button(marked)
            defer { window.close() }
            let (without, otherWindow) = button(unmarked(marked))
            defer { otherWindow.close() }
            suite.expect(with.frame == without.frame && bitmap(with).tiffRepresentation == bitmap(without).tiffRepresentation,
                         "marks leave every pixel and the width alone")
            suite.expect(marked.isEqual(to: with.attributedTitle), "the button keeps the title it was given")
        }
        for (metrics, countdown) in [([], "1:05"), ([MenuBarMetric.battery, .wifi], nil)] as [([MenuBarMetric], String?)] {
            let first = title(metrics, countdown: countdown), second = title(metrics, countdown: countdown)
            suite.expect(first.isEqual(to: second) == unmarked(first).isEqual(to: unmarked(second)),
                         "marks never make an unchanged title count as a new one")
        }
        suite.expect(title([], countdown: "1:05").isEqual(to: title([], countdown: "1:05")),
                     "an unchanged countdown is still skipped")
    }
}
