// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit

/// Bento: refine — panel overview, labeled navigation, the Wi-Fi menu bar
/// metric, and settings routing from outside the window.
enum RefineTests {
    static func run(_ suite: TestSuite) {
        settingsRouting(suite)
        dropdownReplacement(suite)
        wifiSignal(suite)
        overviewLines(suite)
        navigation(suite)
        suite.expect(MenuBarHidingSupport.isSupported(majorVersion: 26) && !MenuBarHidingSupport.isSupported(majorVersion: 27),
                     "divider hiding is offered only before macOS 27")
        suite.expect(MenuBarHidingSupport.systemMenuBarSettingsURL.absoluteString
                     == "x-apple.systempreferences:com.apple.ControlCenter-Settings.extension",
                     "the native Allow in the Menu Bar list opens from Settings")
    }

    private static func wifiSignal(_ suite: TestSuite) {
        suite.expect(WiFiSignalSupport.state(powered: false, rssi: -40) == .off, "a radio that is off says off")
        suite.expect(WiFiSignalSupport.state(powered: true, rssi: 0) == .disconnected
                     && WiFiSignalSupport.state(powered: true, rssi: nil) == .disconnected,
                     "RSSI 0 means not joined")
        suite.expect(WiFiSignalSupport.state(powered: true, rssi: -52) == .connected(bars: 3)
                     && WiFiSignalSupport.state(powered: true, rssi: -66) == .connected(bars: 2)
                     && WiFiSignalSupport.state(powered: true, rssi: -84) == .connected(bars: 1),
                     "signal maps to Apple's three arcs")
        suite.expect(WiFiSignalSupport.symbol(for: .off).name == "wifi.slash"
                     && WiFiSignalSupport.symbol(for: .disconnected).name == "wifi.exclamationmark"
                     && WiFiSignalSupport.symbol(for: .connected(bars: 2)).value.map { abs($0 - 2.0 / 3) < 0.001 } == true,
                     "offline glyphs are distinct; connected fills arcs by bars")
        let saved = "cpu,memory,battery,network"
        let order = Defaults.sanitizedMenuBarMetricOrder(saved)
        suite.expect(Array(order.prefix(5)) == ["cpu", "memory", "battery", "wifi", "network"],
                     "a saved metric order gains Wi-Fi right after battery, not at the end")
        let withoutBattery = Defaults.sanitizedMenuBarMetricOrder("cpu,memory")
        suite.expect(withoutBattery.firstIndex(of: "wifi") == withoutBattery.firstIndex(of: "battery").map { $0 + 1 },
                     "Wi-Fi still follows battery when battery itself was filled in")
        suite.expect(Defaults.sanitizedMenuBarMetricOrder("wifi,cpu").first == "wifi",
                     "a saved position for Wi-Fi is kept")
    }

    private static func overviewLines(_ suite: TestSuite) {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func event(_ start: TimeInterval, _ end: TimeInterval, allDay: Bool = false) -> PanelOverviewSupport.EventTimes {
            .init(start: now.addingTimeInterval(start), end: now.addingTimeInterval(end), allDay: allDay)
        }
        let events = [event(-7200, 80000, allDay: true), event(-3600, -60), event(3600, 5400), event(600, 1800)]
        suite.expect(PanelOverviewSupport.upcomingIndex(events, now: now) == 3,
                     "the next timed event leads; all-day and finished ones never do")
        suite.expect(PanelOverviewSupport.upcomingIndex([event(-300, 900), event(600, 1200)], now: now) == 0,
                     "an event in progress leads")
        suite.expect(PanelOverviewSupport.upcomingIndex([event(90000, 93600)], now: now) == nil,
                     "nothing beyond a day ahead")
        suite.expect(PanelOverviewSupport.eventWhen(start: now.addingTimeInterval(-60), end: now.addingTimeInterval(600), now: now) == "Now"
                     && PanelOverviewSupport.eventWhen(start: now.addingTimeInterval(12 * 60), end: now.addingTimeInterval(3600), now: now) == "in 12 min",
                     "soon events read relative")

        typealias B = PanelOverviewSupport.Battery
        suite.expect(PanelOverviewSupport.batteryLine(B(percent: 82, timeRemaining: 3 * 3600 + 5 * 60)) == "82% · 3:05 left",
                     "on battery: percent and time left")
        suite.expect(PanelOverviewSupport.batteryLine(B(percent: 60, charging: true, onPower: true, limit: 80)) == "60% · Charging · limit 80%",
                     "charging shows the active limit")
        suite.expect(PanelOverviewSupport.batteryLine(B(percent: 80, onPower: true, limit: 80)) == "80% · Held at 80% limit",
                     "a held battery says so")
        suite.expect(PanelOverviewSupport.batteryLine(B(percent: nil)) == nil, "no battery, no row")
        suite.expect(PanelOverviewSupport.batteryLine(B(percent: 50)) == "50% · On battery", "no estimate yet")

        suite.expect(PanelOverviewSupport.wifiLine(state: .connected(bars: 3), ssid: "Home") == "Home · Strong"
                     && PanelOverviewSupport.wifiLine(state: .connected(bars: 1), ssid: nil) == "Weak"
                     && PanelOverviewSupport.wifiLine(state: .disconnected, ssid: nil) == "Not connected"
                     && PanelOverviewSupport.wifiLine(state: .off, ssid: nil) == "Wi-Fi off"
                     && PanelOverviewSupport.wifiLine(state: .connected(bars: 2), ssid: "Home", rssi: -64)
                        == "Home · Good · \u{2212}64 dBm",
                     "Wi-Fi reads name and strength, or why there is none")

        let devices = [PanelOverviewSupport.Accessory(name: "AirPods Pro", percent: 80),
                       .init(name: "MX Master 3", percent: 55), .init(name: "Keyboard", percent: nil),
                       .init(name: "Speaker", percent: 20)]
        suite.expect(PanelOverviewSupport.bluetoothLine(devices) == "AirPods Pro 80% · MX Master 3 55% · Keyboard · +1",
                     "Bluetooth lists connected devices with batteries")
        suite.expect(PanelOverviewSupport.bluetoothLine([]) == nil, "no devices, no list")

        suite.expect(PanelOverviewSupport.soundLine(device: "MacBook Pro Speakers", volume: 0.454, muted: false) == "MacBook Pro Speakers · 45%"
                     && PanelOverviewSupport.soundLine(device: "AirPods", volume: 0.5, muted: true) == "AirPods · Muted"
                     && PanelOverviewSupport.soundLine(device: nil, volume: nil, muted: nil) == nil,
                     "sound: device and volume or muted")
        suite.expect(PanelOverviewSupport.nowPlayingLine(title: "Song", artist: "Band") == "Song — Band"
                     && PanelOverviewSupport.nowPlayingLine(title: " ", artist: "Band") == nil,
                     "now playing only with a title")
        suite.expect(PanelOverviewSupport.focusLine(sessionText: nil, intention: "Write report") == "Not focusing · Write report"
                     && PanelOverviewSupport.focusLine(sessionText: "Focus · 18:32 left", intention: "") == "Focus · 18:32 left",
                     "focus: state and intention")
        suite.expect(PanelOverviewSupport.keepAwakeLine(active: false, until: nil, now: now) == "Off"
                     && PanelOverviewSupport.keepAwakeLine(active: true, until: nil, now: now) == "On"
                     && PanelOverviewSupport.keepAwakeLine(active: true, until: now.addingTimeInterval(3600), now: now).hasPrefix("On until "),
                     "keep awake: off, on, or on until a time")
    }

    private static func navigation(_ suite: TestSuite) {
        let order = ["overview", "today", "focus", "keepAwake", "mixer", "wifi", "bluetooth", "power",
                     "home", "system", "network", "disk", "fanControl", "utilities", "controls", "toggles", "wallpaper"]
        let groups = PanelNavigationSupport.groups(order)
        suite.expect(groups == [["overview", "today", "focus", "keepAwake"], ["mixer", "wifi", "bluetooth", "power"],
                                ["home", "utilities", "controls", "toggles", "wallpaper"],
                                ["system", "network", "disk", "fanControl"]],
                     "tabs group by kind and keep the person's order inside a group")
        let custom = PanelNavigationSupport.groups(["disk", "overview", "system", "wifi"])
        suite.expect(custom == [["disk", "system"], ["overview"], ["wifi"]],
                     "a group sits where its first tab sits in the saved order")
        suite.expect(PanelNavigationSupport.columns(width: 360) == 7, "seven labeled tabs across the panel")

        // Thirteen tabs used to fill rows of 3, 4, 3 and 3, wider in the rows of three.
        let thirteen = ["overview", "today", "weather", "mixer", "wifi", "bluetooth", "power", "home", "utilities",
                        "system", "network", "disk", "fanControl"]
        let panel = PanelNavigationSupport.grid(thirteen, maxColumns: 7)
        suite.expect(panel.tabs == thirteen && panel.columns == 7 && panel.rows == 2, "thirteen tabs take two rows of one grid")
        suite.expect(PanelNavigationSupport.grid(Array(thirteen.prefix(8)), maxColumns: 7).columns == 4,
                     "eight tabs make two full rows, not seven and one")
        // Any number of tabs: none lost, as few rows as fit, and only the last row short.
        let every = order + ["weather", "brightness"]
        for count in 1...every.count {
            for columns in 1...9 {
                let tabs = Array(every.prefix(count))
                let grid = PanelNavigationSupport.grid(tabs, maxColumns: columns)
                let gap = grid.columns * grid.rows - count
                suite.expect(grid.tabs == PanelNavigationSupport.groups(tabs).flatMap { $0 }
                                && grid.rows == (count + columns - 1) / columns && grid.columns <= columns
                                && gap >= 0 && gap < min(grid.rows, grid.columns),
                             "\(count) tabs fill a grid of up to \(columns) columns")
            }
        }
        suite.expect(PanelNavigationSupport.grid([], maxColumns: 4).rows == 0, "no tabs, no rows")
        // Seven across, less the 2 pt around each name. A hair over is not seen.
        let room = (360 - 6 * 2) / 7.0 - 2
        for id in PanelSectionID.allCases {
            let font = NSFont.systemFont(ofSize: 9.5, weight: .medium)
            let width = NSAttributedString(string: id.tabTitle, attributes: [.font: font]).size().width
            suite.expect(width <= room * 1.03, "\(id.tabTitle) shows at the same size as every other tab")
        }

        typealias Panel = PanelNavigationSupport
        suite.expect(!Panel.showsLiveContent(inIsland: false, popoverVisible: false, switchingAnchor: false)
                     && Panel.showsLiveContent(inIsland: true, popoverVisible: false, switchingAnchor: false)
                     && Panel.showsLiveContent(inIsland: false, popoverVisible: true, switchingAnchor: false)
                     && Panel.showsLiveContent(inIsland: false, popoverVisible: false, switchingAnchor: true),
                     "a closed panel drops what reads sensors, unless it is only moving to another menu bar item")
        let panelSource = (try? String(contentsOfFile: "Sources/Bento/UI/MenuPanel/MenuPanelView.swift", encoding: .utf8)) ?? ""
        suite.expect(["showSystem", "showNetwork", "showDisk", "showPower"].allSatisfy {
            panelSource.contains("if \($0), showsLiveContent {")
        }, "System, Network, Disk and Power leave the panel as it closes, which ends their readings")
    }

    final class DropdownPresenter {
        final class Popover {
            var animates = true
            var closeCount = 0
            var onClose: (() -> Void)?
            var delegate: AnyObject?
            var contentViewController: AnyObject?

            func close() {
                closeCount += 1
                onClose?()
            }
        }

        static weak var activeDropdown: DropdownPresenter?
        var popover: Popover?
        func removeMonitors() {}

        final class NSStatusBarButton { var visible = true }
        var anchor: NSStatusBarButton?
        var mainStatusButton: NSStatusBarButton?
        var window: Popover?
        var moving = false
        var docked: NSStatusBarButton?
        static func isOnScreen(_ button: NSStatusBarButton?) -> Bool { button?.visible == true }
        func appDelegate() -> DropdownPresenter? { self }
        func presentDropdown(from button: NSStatusBarButton) { docked = button }
    }

    private static func dropdownReplacement(_ suite: TestSuite) {
        let first = DropdownPresenter()
        let second = DropdownPresenter()
        let popover = DropdownPresenter.Popover()
        popover.onClose = { [weak first] in first?.teardownDropdown() }
        first.popover = popover
        first.replaceActiveDropdown()
        second.replaceActiveDropdown()
        suite.expect(popover.closeCount == 1 && !popover.animates && first.popover == nil
                     && DropdownPresenter.activeDropdown === second,
                     "opening another surface first closes the previous popover")
        first.teardownDropdown()
        suite.expect(DropdownPresenter.activeDropdown === second,
                     "late cleanup from the previous presenter leaves the new popover active")
        // What the main panel asks for when it opens.
        let open = DropdownPresenter.Popover()
        open.onClose = { [weak second] in second?.teardownDropdown() }
        second.popover = open
        DropdownPresenter.willOpenAppPanel(.hover)
        DropdownPresenter.willOpenAppPanel(.recovery)
        suite.expect(open.closeCount == 0 && DropdownPresenter.activeDropdown === second,
                     "hover and recovery leave the active dropdown open")
        DropdownPresenter.willOpenAppPanel(.requested)
        suite.expect(open.closeCount == 1 && !open.animates && second.popover == nil
                     && DropdownPresenter.activeDropdown == nil,
                     "opening the main panel closes the open dropdown")
        DropdownPresenter.willOpenAppPanel(.requested)
        suite.expect(open.closeCount == 1, "with no dropdown open there is nothing to close")
        let windowed = DropdownPresenter()
        let poppedOut = DropdownPresenter.Popover()
        windowed.window = poppedOut
        windowed.replaceActiveDropdown()
        windowed.teardownDropdown()
        DropdownPresenter.willOpenAppPanel(.requested)
        suite.expect(poppedOut.closeCount == 0 && windowed.window != nil,
                     "opening the main panel leaves a surface in its own window open")

        let pinned = DropdownPresenter.NSStatusBarButton(), main = DropdownPresenter.NSStatusBarButton()
        let window = DropdownPresenter.Popover()
        second.anchor = pinned
        second.mainStatusButton = main
        second.window = window
        second.dockBack()
        suite.expect(second.docked === pinned, "dock-back prefers the opening status item")
        pinned.visible = false
        second.dockBack()
        suite.expect(second.docked === main, "removing the pinned item docks back to Bento's visible button")
        main.visible = false
        second.dockBack()
        suite.expect(window.closeCount == 2, "without a visible button the window stays open")
    }

    private static func settingsRouting(_ suite: TestSuite) {
        let router = SettingsRouter()
        router.request(FeatureSettingsDestination(.monitor))
        let before = router.requestID
        router.page = .setup
        suite.expect(router.page == .setup && router.requestID != before,
                     "a plain page assignment is a route the open window reacts to")
        let queued = router.requestFromSidebar(FeatureSettingsDestination(.monitor), sidebarFeature: nil, from: before)
        suite.expect(queued == nil && router.page == .setup,
                     "an outside route invalidates a sidebar pick queued under the previous route")
        let immediate = router.requestFromSidebar(FeatureSettingsDestination(.monitor), sidebarFeature: nil,
                                                  from: router.requestID)
        suite.expect(immediate == router.requestID && router.page == .monitor,
                     "a fresh click on the previous page routes immediately")
        _ = router.requestFromSidebar(FeatureSettingsDestination(.general), sidebarFeature: nil, from: router.requestID)
        let unchanged = router.requestID
        router.page = .general
        suite.expect(router.requestID == unchanged, "assigning the current page does not re-route")
        router.request(FeatureSettingsDestination(.setup))
        router.goBack()
        suite.expect(router.page == .general, "history still walks back across a launcher route")
    }
}
