// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import EventKit
import Foundation

/// ws/menubar: menu bar layout parsing, the reveal state machine, notch
/// overflow, clock and calendar rules, quick event parsing and weather.
enum MenuBarWorkstreamTests {
    static func run(_ suite: TestSuite) {
        setupChecklist(suite)
        layout(suite)
        accessibilityMatching(suite)
        hostedIcons(suite)
        reveal(suite)
        revealTimers(suite)
        clock(suite)
        agenda(suite)
        calendarVisibility(suite)
        quickEvents(suite)
        weather(suite)
        MenuBarWeatherRequestTests.run(suite)
        WeatherPlacementTests.run(suite) // Bento: notes
    }

    /// Apple's icons as macOS 27's MenuBarAgent holds them, on two displays.
    private static func hostedIcons(_ suite: TestSuite) {
        struct Node { var role = "AXGroup", id = "", title = "", children: [Node] = [] }
        func icon(_ id: String, _ title: String = "") -> Node { Node(role: "AXMenuBarItem", id: id, title: title) }
        let bar = Node(children: [
            Node(children: [icon("com.apple.menuextra.clock", "Mon 28 Dec 05:00")]),
            Node(children: [icon("com.apple.menuextra.wifi"), Node(role: "AXImage", id: "location.fill")]),
            icon("com.example.app.item", "Example"), icon("", "Unnamed"),
        ])
        let host = MenuBarLayoutSupport.agentHost
        let icons = [bar, bar].flatMap { MenuBarLayoutSupport.menuBarItems(in: $0, role: \.role, children: \.children) }
            .map { MenuBarLayoutSupport.AccessibilityItem(identifier: $0.id, title: $0.title) }
        let listed = MenuBarLayoutSupport.hostedIndices(icons, host: host)
        suite.expect(listed == [0, 1] && listed.map { MenuBarLayoutSupport.hostedName(icons[$0]) } == ["Clock", "Wi-Fi"],
                     "Apple's icons are found inside their groups, once each and by their own names")
        suite.expect(MenuBarLayoutSupport.module(forIdentifier: "com.apple.menuextra.WiFi") == "WiFi"
                     && MenuBarLayoutSupport.module(forIdentifier: "com.apple.menuextra.controlcenter")
                        .map(MenuBarLayoutSupport.displayName(forModule:)) == "Control Center"
                     && MenuBarLayoutSupport.hostedName(.init(identifier: "com.apple.menuextra.TimeMachine", title: "")) == "Time Machine"
                     && MenuBarLayoutSupport.module(forIdentifier: "com.example.wifi") == nil,
                     "an icon's identifier names it in either case")
        let strings = MenuBarFeatureStrings.english
        suite.expect(strings.managerDescription(canHide: true).contains("chevron")
                     && !strings.managerDescription(canHide: false).contains("chevron")
                     && !strings.managerDescription(canHide: false).contains("Hide"),
                     "where macOS won't let Bento hide icons, the feature doesn't promise it")
    }

    private struct AgendaEvent: ClockCalendarSupport.AgendaEvent {
        let start: Date, end: Date
        var allDay = false
    }

    private static func agenda(_ suite: TestSuite) {
        let calendar = Calendar.current
        // A Monday at 2 PM.
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 14))!
        func day(_ offset: Int, _ hour: Int = 0) -> Date {
            calendar.date(byAdding: .hour, value: hour, to: calendar.date(byAdding: .day, value: offset,
                                                                         to: calendar.startOfDay(for: now))!)!
        }
        func allDay(_ first: Int, _ last: Int) -> AgendaEvent {
            AgendaEvent(start: day(first), end: day(last + 1).addingTimeInterval(-1), allDay: true)
        }
        let meeting = AgendaEvent(start: day(0, 15), end: day(0, 16))
        let trips = [allDay(-6, 6), allDay(0, 0), allDay(-1, 0), allDay(0, 1)]
        let crowded = ClockCalendarSupport.upNext(trips + [meeting, allDay(1, 1)], now: now)
        suite.expect(crowded.next.map(\.start) == [meeting.start, day(1)] && crowded.allDay.count == 4,
                     "all-day events under way share one row, so this afternoon's meeting stays in Up next")
        let later = (1...6).map { AgendaEvent(start: day($0, 9), end: day($0, 10)) }
        suite.expect(ClockCalendarSupport.upNext(later, now: now).next.count == 4
                     && ClockCalendarSupport.upNext(later + [allDay(0, 0)], now: now).next.count == 3
                     && ClockCalendarSupport.upNext([AgendaEvent(start: day(0, 9), end: day(0, 10))], now: now).next.isEmpty,
                     "Up next holds four rows in all, and nothing that has ended")
        func time(_ event: AgendaEvent, namesDay: Bool = true) -> String {
            ClockCalendarSupport.agendaTime(event, now: now, namesDay: namesDay)
        }
        let weekday = { (date: Date) in date.formatted(.dateTime.weekday(.abbreviated)) }
        suite.expect(time(allDay(-6, 6)) == "Until " + weekday(day(6)) && time(allDay(0, 0)) == "All day"
                     && time(allDay(-6, 0)) == "All day" && time(allDay(-6, 6), namesDay: false) == "All day",
                     "a break that began last week says when it ends, not the weekday it began")
        suite.expect(time(allDay(-1, 9)) == "Until " + day(9).formatted(.dateTime.month(.abbreviated).day()),
                     "an end more than a week away is a date, since its weekday would read as this week's")
        let overnight = AgendaEvent(start: day(-1, 22), end: day(0, 15))
        suite.expect(!time(overnight).hasPrefix(weekday(day(-1))) && time(allDay(1, 1)) == "Tomorrow All day"
                     && time(allDay(2, 2)) == weekday(day(2)) + " All day" && time(meeting) == time(meeting, namesDay: false),
                     "only an event still to come on another day names its day")
    }

    private static func calendarVisibility(_ suite: TestSuite) {
        let shown = CalendarEventVisibility.isShown
        suite.expect(!shown(.canceled, nil) && !shown(.confirmed, .declined), "canceled and declined meetings stay out")
        suite.expect(shown(.confirmed, .accepted) && shown(.tentative, .tentative) && shown(.none, nil),
                     "events accepted, undecided or without invitations are listed")
        for reader in ["Launcher/LauncherBuiltins", "Notch/NotchCalendarService", "MenuBar/TodayServices"] {
            let source = (try? String(contentsOfFile: "Sources/Bento/Services/\(reader).swift", encoding: .utf8)) ?? ""
            suite.expect(source.contains("isShownInBento"), "\(reader) uses the shared rule")
        }
    }

    private static func accessibilityMatching(_ suite: TestSuite) {
        typealias Item = MenuBarLayoutSupport.AccessibilityItem
        let owner = "com.example.app"
        let primary = Item(identifier: owner + ".primary", title: "Example")
        let secondary = Item(identifier: owner + ".secondary", title: "Example")
        let anonymous = Item(identifier: "", title: "")
        let generic = Item(identifier: owner, title: "Example")
        let network = Item(identifier: owner, title: "Network")
        /// `at` is where the same element is now, or nil if it's gone.
        func measured(_ index: Int, of before: [Item], now: [Item], at sameElement: Int? = nil) -> Int? {
            MenuBarLayoutSupport.accessibilityIndex(
                itemName: before[index].identifier, owner: owner, name: "Example", isSystemModule: false,
                measured: .init(index: index, among: before), sameElement: sameElement, children: now)
        }
        func remembered(_ itemName: String, now: [Item]) -> Int? {
            MenuBarLayoutSupport.accessibilityIndex(itemName: itemName, owner: owner, name: "Example",
                                                    isSystemModule: false, measured: nil, sameElement: nil, children: now)
        }

        suite.expect(measured(1, of: [primary, secondary], now: [primary, secondary]) == 1
                     && measured(1, of: [primary, secondary], now: [secondary, primary]) == 0,
                     "a unique identifier finds the icon in any order")
        suite.expect(measured(1, of: [primary, secondary], now: [primary]) == nil,
                     "an icon that's gone doesn't match another one")
        suite.expect(measured(0, of: [secondary, secondary], now: [secondary]) == nil
                     && measured(1, of: [secondary, secondary], now: [secondary]) == nil
                     && measured(0, of: [generic, generic], now: [generic]) == nil
                     && measured(0, of: [anonymous, anonymous], now: [anonymous]) == nil,
                     "when one of two identical icons is gone, the other isn't taken for it")
        suite.expect(measured(1, of: [generic, network], now: [network, generic]) == 0
                     && measured(1, of: [generic, network], now: [generic]) == nil,
                     "a unique title tells apart icons that share an identifier")
        suite.expect(measured(0, of: [network, network], now: [network]) == nil,
                     "a title that wasn't unique can't identify an icon later")
        suite.expect(measured(0, of: [generic, network], now: [generic]) == nil,
                     "a generic title can't tell apart icons that share an identifier")
        suite.expect(measured(0, of: [anonymous], now: [anonymous], at: 0) == 0
                     && measured(0, of: [generic, network], now: [network, generic], at: 1) == 1
                     && measured(1, of: [secondary, secondary], now: [secondary, secondary], at: 1) == 1
                     && measured(0, of: [network], now: [Item(identifier: owner, title: "Updated")], at: 0) == 0,
                     "the same element is the same icon, even if it's unnamed, moved, renamed or has a copy")
        suite.expect(measured(0, of: [generic], now: [network]) == nil
                     && measured(0, of: [anonymous], now: [anonymous]) == nil
                     && measured(0, of: [generic], now: [generic]) == nil
                     && measured(1, of: [generic, anonymous], now: [generic, anonymous]) == nil,
                     "a new icon in the same place isn't taken for one that's gone")
        suite.expect(measured(0, of: [primary], now: [secondary], at: 0) == nil
                     && measured(0, of: [primary], now: [secondary, primary], at: 0) == 1,
                     "an element reused for another icon isn't trusted")
        suite.expect(MenuBarLayoutSupport.accessibilityIndex(
            itemName: "Item-0", owner: "", name: "Focus", isSystemModule: false,
            measured: .init(index: 0, among: [Item(identifier: "", title: "Focus")]), sameElement: 0,
            children: [Item(identifier: "", title: "Focus")]
        ) == 0, "an icon listed by its own title still matches")
        suite.expect(measured(0, of: [primary], now: [Item(identifier: primary.identifier.uppercased(), title: "")]) == 0,
                     "identifiers match regardless of case")

        suite.expect(remembered(secondary.identifier, now: [primary, secondary]) == 1
                     && remembered(secondary.identifier, now: [secondary, secondary]) == nil,
                     "a remembered icon needs one exact identifier")
        suite.expect(remembered("Network", now: [generic, network]) == 1
                     && remembered("Network", now: [network, network]) == nil,
                     "or one exact title")
        suite.expect(remembered("Item-0", now: [anonymous]) == nil && remembered("Item-1", now: [primary, secondary]) == nil
                     && remembered("Missing", now: [primary]) == nil && remembered(owner, now: [generic]) == nil,
                     "a remembered icon is never matched by position, by its app or because it's the only one left")
        suite.expect(MenuBarLayoutSupport.accessibilityIndex(
            itemName: "WiFi", owner: "WiFi", name: "Wi-Fi", isSystemModule: true, measured: nil, sameElement: nil,
            children: [Item(identifier: "com.apple.menuextra.sound", title: "Sound"),
                       Item(identifier: "com.apple.menuextra.wifi", title: "Wi-Fi")]
        ) == 1, "Control Center modules can use their exact prefixed identifier")
    }

    // MARK: Layout

    static func layout(_ suite: TestSuite) {
        let upper = CGRect(x: 80, y: 900, width: 1024, height: 768)
        let usable = CGRect(x: 128, y: 900, width: 976, height: 744)
        let frame = MenuBarLayoutSupport.bentoBarFrame(size: CGSize(width: 340, height: 280), visibleFrame: usable,
            anchor: CGRect(x: 650, y: 870, width: 20, height: 24), screen: upper, pointer: CGPoint(x: 700, y: 1658))
        suite.expect(frame.maxX == 700 && frame.maxY == usable.maxY - 6,
                     "a stale anchor on another display leaves the Bento Bar under the invoking pointer")
        let wide = MenuBarLayoutSupport.bentoBarFrame(size: CGSize(width: 1600, height: 40), visibleFrame: usable,
            anchor: nil, screen: upper, pointer: .zero)
        suite.expect(usable.contains(wide) && wide.minX == usable.minX + 8,
                     "a long strip fits inside the usable width of a display with a side Dock")
        let parsed = MenuBarLayoutSupport.parseKey("status:com.foo.app::Item-0")
        suite.expect(parsed?.owner == "com.foo.app" && parsed?.itemName == "Item-0" && parsed?.isModule == false,
                     "status keys split into owner and item")
        suite.expect(MenuBarLayoutSupport.parseKey("module:WiFi")?.isModule == true, "module keys parse")
        suite.expect(MenuBarLayoutSupport.parseKey("status:nope") == nil, "keys without :: are rejected")
        suite.expect(MenuBarLayoutSupport.parseKey("other:x") == nil, "unknown prefixes are rejected")
        suite.expect(MenuBarLayoutSupport.parseKey("status:com.discord::699e-ab::x")?.itemName == "699e-ab::x",
                     "only the first :: splits")

        let raw: [String: Any] = [
            "module:Clock": 0, "module:WiFi": "253", "status:com.a::Item-0": 120.5,
            "status:com.b::Item-0": NSNumber(value: 300), "status:bad": 4, "module:Sound": "x",
        ]
        let entries = MenuBarLayoutSupport.entries(fromAgentPositions: raw)
        suite.expect(entries.map(\.key) == ["module:Clock", "status:com.a::Item-0", "module:WiFi", "status:com.b::Item-0"],
                     "entries sort rightmost first and drop junk: \(entries.map(\.key))")
        let live = MenuBarLayoutSupport.live(entries, runningOwners: ["com.a"])
        suite.expect(live.map(\.key) == ["module:Clock", "status:com.a::Item-0", "module:WiFi"],
                     "items of apps that are not running are dropped; modules stay")

        let legacy = MenuBarLayoutSupport.legacyEntries(owner: "com.x", domain: [
            "NSStatusItem Preferred Position Item-0": 455, "NSStatusItem Visible Item-0": true, "Other": 1,
        ])
        suite.expect(legacy.count == 1 && legacy[0].key == "status:com.x::Item-0" && legacy[0].position == 455,
                     "legacy per-app positions read")

        suite.expect(MenuBarLayoutSupport.section(of: 50, hiddenDivider: 100, alwaysHiddenDivider: 200) == .visible,
                     "right of the divider is visible")
        suite.expect(MenuBarLayoutSupport.section(of: 150, hiddenDivider: 100, alwaysHiddenDivider: 200) == .hidden,
                     "between dividers is hidden")
        suite.expect(MenuBarLayoutSupport.section(of: 250, hiddenDivider: 100, alwaysHiddenDivider: 200) == .alwaysHidden,
                     "past the second divider is always hidden")
        suite.expect(MenuBarLayoutSupport.section(of: 250, hiddenDivider: nil, alwaysHiddenDivider: nil) == .visible,
                     "without dividers everything is visible")

        // Notch: 663.5 pt to the right of the camera housing on a 14" MacBook Pro.
        let row = (0..<25).map { index in
            MenuBarLayoutSupport.Entry(key: "k\(index)", owner: "o\(index)", itemName: "Item-0",
                                       isSystemModule: false, position: Double(index * 30))
        }
        let overflow = MenuBarLayoutSupport.overflowing(row, availableWidth: 663.5)
        suite.expect(overflow.first?.key == "k22", "the first item past 663.5 pt overflows: \(overflow.first?.key ?? "none")")
        suite.expect(overflow.count == 3, "everything left of it overflows too")
        suite.expect(MenuBarLayoutSupport.overflowing(row, availableWidth: 0).isEmpty, "no notch, no overflow")
        suite.expect(MenuBarLayoutSupport.estimatedWidths([row[0], row[1]]) == [30, 30], "widths come from gaps")

        let moved = MenuBarLayoutSupport.moving("k0", nextTo: "k2", leftOfAnchor: true, in: Array(row.prefix(4)))
        let order = moved.sorted { $0.value < $1.value }.map(\.key)
        suite.expect(order == ["k1", "k2", "k0", "k3"], "moving left of an anchor reorders: \(order)")
        let planned = MenuBarLayoutSupport.plannedPositions(orderedKeys: ["a", "b", "a"], widths: ["a": 20], start: 5, gap: 2)
        suite.expect(planned == ["a": 5, "b": 27], "planning packs items and ignores repeats: \(planned)")

        suite.expect(MenuBarItemSpacing.matching(spacing: nil, padding: nil) == .system, "no keys is the default")
        suite.expect(MenuBarItemSpacing.matching(spacing: 8, padding: 6) == .compact, "a stored pair is recognised")
        suite.expect(MenuBarItemSpacing.matching(spacing: 7, padding: 6) == nil, "foreign values are not claimed")
        suite.expect(MenuBarItemSpacing.compact.extraItems(in: 663.5) == 5, "compact fits 5 more beside the notch: \(MenuBarItemSpacing.compact.extraItems(in: 663.5))")
        suite.expect(MenuBarItemSpacing.system.extraItems(in: 663.5) == 0, "default fits nothing extra")
        suite.expect(MenuBarLayoutSupport.displayName(forModule: "WiFi") == "Wi-Fi", "module names are friendly")
        suite.expect(MenuBarLayoutSupport.displayName(forModule: "KeyboardBrightness") == "Keyboard Brightness",
                     "known modules")
        suite.expect(MenuBarLayoutSupport.displayName(forModule: "NewThingModule") == "New Thing Module",
                     "unknown modules split camel case")
        suite.expect(MenuBarLayoutSupport.displayName(forItemName: "com.apple.menuextra.TimeMachine") == "Time Machine",
                     "menu extras get names")
        suite.expect(MenuBarLayoutSupport.matches("wi", names: ["Wi-Fi"]) == 3, "prefix match ranks highest")
        suite.expect(MenuBarLayoutSupport.matches("drive", names: ["Google Drive"]) == 2, "word start ranks next")
        suite.expect(MenuBarLayoutSupport.matches("zz", names: ["Wi-Fi"]) == nil, "non-matches are nil")
        suite.expect(MenuBarLayoutSupport.matches("ZOOM", names: ["us.zoom.xos"]) == 2, "bundle ids match case-insensitively")
    }

    // MARK: Reveal

    static func reveal(_ suite: TestSuite) {
        typealias P = MenuBarRevealPolicy
        suite.expect(P.next(.collapsed, on: .chevronClick) == .revealed, "click reveals")
        suite.expect(P.next(.revealed, on: .chevronClick) == .collapsed, "click again hides")
        suite.expect(P.next(.revealedAll, on: .hotkey) == .collapsed, "hotkey from all hides")
        suite.expect(P.next(.collapsed, on: .chevronOptionClick) == .revealedAll, "option-click shows all")
        suite.expect(P.next(.revealed, on: .chevronOptionClick) == .revealedAll, "option-click from revealed shows all")
        suite.expect(P.next(.revealedAll, on: .chevronOptionClick) == .collapsed, "option-click again hides")
        suite.expect(P.next(.revealedAll, on: .hover) == .revealedAll, "hover never narrows a reveal")
        suite.expect(P.next(.collapsed, on: .scrollReveal) == .revealed, "scroll reveals")
        suite.expect(P.next(.revealed, on: .scrollHide) == .collapsed, "scroll back hides")
        suite.expect(P.next(.collapsed, on: .search) == .revealedAll, "search shows everything")
        suite.expect(P.next(.revealed, on: .rehide) == .collapsed, "rehide collapses")

        suite.expect(P.dividerLengths(for: .collapsed) == (10_000, 10_000), "collapsed pushes both sections off")
        suite.expect(P.dividerLengths(for: .revealed) == (14, 10_000), "revealed keeps always-hidden out")
        suite.expect(P.dividerLengths(for: .revealedAll) == (14, 14), "all shows both")

        let t0 = Date(timeIntervalSinceReferenceDate: 1000)
        func rehide(_ state: MenuBarRevealState = .revealed, after: TimeInterval?, at: TimeInterval,
                    inBar: Bool = false, menu: Bool = false, left: TimeInterval? = nil) -> Bool {
            P.shouldRehide(state: state, revealedAt: t0, now: t0.addingTimeInterval(at), autoRehideAfter: after,
                           pointerInBar: inBar, menuOpen: menu, pointerLeftBarAt: left.map { t0.addingTimeInterval($0) })
        }
        suite.expect(!rehide(after: 10, at: 5), "not before the delay")
        suite.expect(rehide(after: 10, at: 10), "at the delay")
        suite.expect(!rehide(after: 10, at: 60, menu: true), "an open menu holds the reveal")
        suite.expect(!rehide(after: 10, at: 60, inBar: true), "the pointer on the bar holds the reveal")
        suite.expect(!rehide(after: 10, at: 15, left: 8), "the delay restarts when the pointer leaves the bar")
        suite.expect(rehide(after: 10, at: 18, left: 8), "and runs out after it")
        suite.expect(!rehide(after: nil, at: 10_000), "never means never")
        suite.expect(!rehide(.collapsed, after: 1, at: 100), "nothing to rehide when collapsed")

        suite.expect(P.usesBentoBar(strategy: .automatic, screenHasNotch: true, hiddenWidth: 400, freeWidthRightOfNotch: 200),
                     "automatic uses the Bento Bar when the notch would swallow items")
        suite.expect(!P.usesBentoBar(strategy: .automatic, screenHasNotch: true, hiddenWidth: 100, freeWidthRightOfNotch: 200),
                     "automatic expands inline when it fits")
        suite.expect(!P.usesBentoBar(strategy: .automatic, screenHasNotch: false, hiddenWidth: 900, freeWidthRightOfNotch: 0),
                     "displays without a notch expand inline")
        suite.expect(P.usesBentoBar(strategy: .bentoBar, screenHasNotch: false, hiddenWidth: 0, freeWidthRightOfNotch: 0),
                     "always means always")
        suite.expect(MenuBarLayoutProblem.check(chevron: 10, hidden: 20, alwaysHidden: 900, notchFreeWidth: 663) == nil,
                     "a healthy arrangement")
        suite.expect(MenuBarLayoutProblem.check(chevron: 30, hidden: 20, alwaysHidden: 900, notchFreeWidth: 0) == .chevronInsideHidden,
                     "a chevron left of its divider is caught")
        suite.expect(MenuBarLayoutProblem.check(chevron: 10, hidden: 20, alwaysHidden: 15, notchFreeWidth: 0) == .dividersSwapped,
                     "swapped dividers are caught")
        suite.expect(MenuBarLayoutProblem.check(chevron: 700, hidden: 720, alwaysHidden: 900, notchFreeWidth: 663) == .chevronUnderNotch,
                     "a chevron under the notch is caught")
        suite.expect(MenuBarLayoutProblem.check(chevron: nil, hidden: nil, alwaysHidden: nil, notchFreeWidth: 663) == nil,
                     "unknown positions are not a problem")
        suite.expect(PanelTabStripSupport.tabsPerRow(12) == 6, "12 tabs wrap into two rows of 6")
        suite.expect(PanelTabStripSupport.tabsPerRow(17) == 9, "17 tabs wrap 9 + 8")
        suite.expect(PanelTabStripSupport.tabsPerRow(10) == 10 && PanelTabStripSupport.tabsPerRow(0) == 1,
                     "up to 10 tabs stay on one row")
        suite.expect(PanelTabStripSupport.tabsPerRow(25) == 9, "25 tabs make three rows")
        suite.expect(P.sanitizedRehideDelay(7) == 10 && P.sanitizedRehideDelay(0) == 0, "rehide delay sanitizes")
        suite.expect(P.pointerIsInStatusBand(pointerX: 900, pointerYFromTop: 10, barHeight: 24, appMenusEndX: 600),
                     "status band hit")
        suite.expect(!P.pointerIsInStatusBand(pointerX: 300, pointerYFromTop: 10, barHeight: 24, appMenusEndX: 600),
                     "app menus are not the status band")
        suite.expect(!P.pointerIsInStatusBand(pointerX: 900, pointerYFromTop: 40, barHeight: 24, appMenusEndX: 600),
                     "below the bar is not the band")
    }

    final class Manager {
        enum DispatchQueue { static let main = MenuPanelRecoveryTests.Queue() }
        struct Bar { var containsPointer = false }
        var bentoBar = Bar()
        let defaults: UserDefaults
        var state = MenuBarRevealState.collapsed
        var hoverStartedAt: Date?
        var pointerLeftBarAt: Date?
        var revealedAt: Date? = .distantPast
        var rehideTimer: Timer?
        var pointerInBar = true

        init(_ defaults: UserDefaults) { self.defaults = defaults }
        func handle(_ event: MenuBarRevealEvent) { state = MenuBarRevealPolicy.next(state, on: event) }
        func pointerIsInStatusBand() -> Bool { pointerInBar }
        static func clickLandsOnEmptyBar(_ point: NSPoint) -> Bool { true }
        static func aMenuIsOpen() -> Bool { false }
    }

    static func revealTimers(_ suite: TestSuite) {
        let domain = "com.sachinmitra.bento.tests.reveal.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        let manager = Manager(defaults)
        let move = NSEvent.mouseEvent(with: .mouseMoved, location: .zero, modifierFlags: [], timestamp: 0,
                                     windowNumber: 0, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!
        manager.handleGlobal(move)
        Manager.DispatchQueue.main.drainDelayed()
        suite.expect(manager.state == .revealed, "a pointer resting still after a single move reveals the bar")
        manager.state = .collapsed
        manager.handleGlobal(move)
        manager.pointerInBar = false
        manager.handleGlobal(move)
        Manager.DispatchQueue.main.drainDelayed()
        suite.expect(manager.state == .collapsed, "leaving before the hover delay cancels the reveal")

        manager.state = .revealed
        defaults.set(0, forKey: DefaultsKey.menuBarAutoRehideSeconds)
        manager.scheduleRehideTimer()
        suite.expect(manager.rehideTimer == nil, "Never starts no one-second window-list poll")
        defaults.set(3, forKey: DefaultsKey.menuBarAutoRehideSeconds)
        manager.bentoBar.containsPointer = true
        manager.pointerLeftBarAt = .distantPast
        manager.rehideTick()
        manager.bentoBar.containsPointer = false
        manager.rehideTick()
        suite.expect(manager.state == .revealed && manager.pointerLeftBarAt != nil,
                     "leaving the floating strip starts a fresh delay before folding")
    }

    // MARK: Set Up Bento (ws/polish)

    static func setupChecklist(_ suite: TestSuite) {
        typealias S = SetupChecklistSupport
        suite.expect(S.action(for: .granted, canAsk: true) == .none, "an allowed permission has no button")
        suite.expect(S.action(for: .notAsked, canAsk: true) == .ask, "a permission never asked shows the prompt")
        suite.expect(S.action(for: .notAsked, canAsk: false) == .openSettings,
                     "a permission with no prompt API opens System Settings")
        suite.expect(S.action(for: .denied, canAsk: true) == .openSettings,
                     "a refused permission can only be changed in System Settings")
        suite.expect(S.action(for: .unknowable("Asked on first use"), canAsk: false) == .openSettings,
                     "unreadable permissions still offer their pane")
        suite.expect(S.defaultBrowserButton(isDefault: true, routingAvailable: false) == "Set Up…"
                     && S.defaultBrowserButton(isDefault: false, routingAvailable: true) == "Make Default…"
                     && S.defaultBrowserButton(isDefault: true, routingAvailable: true) == nil,
                     "being the system default only completes link setup while routing is installed")
        let enabledManager = S.arrangeMenuBarRoute(managerAvailable: true)
        let disabledManager = S.arrangeMenuBarRoute(managerAvailable: false)
        suite.expect(enabledManager.destination == AppFeature.menuBarManager.settingsDestination
                     && enabledManager.targetFeature == nil,
                     "Arrange Menu Bar opens arrangement controls when their feature is installed")
        suite.expect(disabledManager.destination.page == .features && disabledManager.targetFeature == .menuBarManager,
                     "Arrange Menu Bar offers the manager when only the clock is installed")
        suite.expect(S.browserButtonTitle(isRunning: false, status: .unknowable("Open it to check")) == "Open Browser…"
                     && S.browserButtonTitle(isRunning: true, status: .notAsked) == "Allow…"
                     && S.browserButtonTitle(isRunning: true, status: .granted) == nil,
                     "browser setup opens a stopped target before asking it for automation access")
        struct Step: Identifiable {
            let id: String
            let status: S.Status
        }
        let steps = [
            Step(id: "essential", status: .denied),
            Step(id: "helper", status: .granted),
            Step(id: "localNetwork", status: .unknowable("Asked on first use")),
            Step(id: "browser", status: .notAsked),
            Step(id: "defaultBrowser", status: .notAsked),
        ]
        let visible = S.visibleSteps(steps, remembered: ["defaultBrowser", "helper"]) { $0.status.isOpen }
        suite.expect(visible.map(\.id) == ["essential", "helper", "browser", "defaultBrowser"],
                     "revoked and late-arriving steps use checklist order, alongside remembered steps")
        let approval = Step(id: "helper", status: .unknowable("Waiting for approval"))
        let links = Step(id: "defaultBrowser", status: .notAsked)
        let actionable = S.visibleSteps([approval, links], remembered: []) {
            $0.status.isOpen || $0.id == "helper"
        }
        let progress = S.Progress(actionable.map { $0.status == .granted })
        suite.expect(!progress.isComplete && progress.summary == "0 of 2 ready",
                     "pending helper approval and default-browser setup both keep the checklist open")
        let oneLeft = S.Progress([true, false])
        suite.expect(oneLeft.fraction == 0.5 && !oneLeft.isComplete,
                     "completing one of two listed steps leaves setup halfway done")
        let allDone = S.Progress([true, true])
        suite.expect(allDone.isComplete && allDone.fraction == 1 && S.Progress([]).isComplete,
                     "a finished or empty list shows complete progress")
    }

    // MARK: Clock and calendar

    static func clock(_ suite: TestSuite) {
        typealias C = ClockCalendarSupport
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        calendar.firstWeekday = 1
        calendar.locale = Locale(identifier: "en_US")

        suite.expect(C.sanitizedPattern("  ") == C.defaultPattern, "empty pattern falls back")
        let us = Locale(identifier: "en_US"), gb = Locale(identifier: "en_GB")
        // ICU puts a narrow no-break space before "a"; compare the letters.
        let usTime = C.localePattern("jmm", locale: us).replacingOccurrences(of: "\u{202F}", with: " ")
        suite.expect(usTime == "h:mm a", "the US clock is 12-hour: \(usTime)")
        suite.expect(C.localePattern("jmm", locale: gb) == "HH:mm", "the UK clock is 24-hour")
        suite.expect(C.presets(locale: us).first?.pattern.contains("h:mm") == true,
                     "the first clock preset follows the region")
        suite.expect(!C.localePattern("EEEMMMdjmm", locale: us).contains(","), "menu bar clocks drop commas")
        for locale in [us, gb, Locale(identifier: "de_DE"), Locale(identifier: "ja_JP")] {
            let patterns = C.presets(locale: locale).map(\.pattern)
            suite.expect(Set(patterns).count == patterns.count, "clock presets are unique in \(locale.identifier)")
        }
        suite.expect(C.sanitizedPattern(String(repeating: "H", count: 200)).count == C.maxPatternLength, "patterns are bounded")
        suite.expect(C.showsSeconds("H:mm:ss"), "seconds detected")
        suite.expect(!C.showsSeconds("'seconds' H:mm"), "quoted literals do not count as seconds")
        let date = calendar.date(from: DateComponents(year: 2026, month: 11, day: 26, hour: 9, minute: 41, second: 7))!
        let tick = C.nextTick(after: date, showsSeconds: false, calendar: calendar)
        suite.expect(calendar.component(.minute, from: tick) == 42 && calendar.component(.second, from: tick) == 0,
                     "minute clocks tick on the minute")
        suite.expect(C.nextTick(after: date, showsSeconds: true, calendar: calendar).timeIntervalSince(date) <= 1,
                     "second clocks tick each second")

        let grid = C.monthGrid(for: date, calendar: calendar)
        suite.expect(grid.count == 42, "six weeks")
        suite.expect(calendar.component(.day, from: grid[0]) == 1 && calendar.component(.month, from: grid[0]) == 11,
                     "November 2026 starts on a Sunday")
        calendar.firstWeekday = 2
        let mondayGrid = C.monthGrid(for: date, calendar: calendar)
        suite.expect(calendar.component(.day, from: mondayGrid[0]) == 26 && calendar.component(.month, from: mondayGrid[0]) == 10,
                     "Monday-first grids lead with October 26")
        suite.expect(C.weekdaySymbols(calendar: calendar).first == "M", "symbols follow the first weekday")
        suite.expect(C.weekNumber(of: date, iso: true, calendar: calendar) == 48, "26 Nov 2026 is ISO week 48")
        let newYear = calendar.date(from: DateComponents(year: 2027, month: 1, day: 1))!
        let january = C.monthGrid(for: newYear, calendar: calendar)
        let earlier = calendar.date(byAdding: .day, value: -90, to: newYear)!
        suite.expect(C.eventDays(from: earlier, to: newYear, in: january, calendar: calendar) == january.filter { $0 < newYear },
                     "a long-running event marks the visible grid up to its exclusive midnight end")
        suite.expect(C.eventDays(from: earlier, to: newYear.addingTimeInterval(0.25), in: january, calendar: calendar).last == newYear,
                     "even a fractional second of the final day belongs to the event")
        suite.expect(C.weekNumber(of: newYear, iso: true, calendar: calendar) == 53, "1 Jan 2027 is in ISO week 53 of 2026")

        suite.expect(C.showsSeconds("HH:mm A") && C.showsSeconds("HH:mm.SSS") && !C.showsSeconds("HH:mm 'A'"),
                     "custom milliseconds-in-day and fractional-second patterns tick every second")
        suite.expect(C.decodeWorldClocks("UTC=GMT\nUTC=GMT\n=Asia/Tokyo").map(\.label) == ["UTC", "Tokyo"],
                     "duplicate world clocks collapse and an empty label uses the city name")
        suite.expect(C.decodeWorldClocks("=\nlabel=\n=\nUTC").map(\.identifier) == ["UTC"],
                     "empty or malformed entries cannot crash the clock dropdown")
        let clocks = C.decodeWorldClocks("Tokyo=Asia/Tokyo\nEurope/London\nBad=Not/AZone\n")
        suite.expect(clocks.map(\.label) == ["Tokyo", "London"], "world clocks decode and skip bad zones")
        suite.expect(C.decodeWorldClocks(C.encodeWorldClocks(clocks)) == clocks, "world clocks round-trip")
        suite.expect(C.cityName("America/Los_Angeles") == "Los Angeles", "city names")
        let ny = TimeZone(identifier: "America/New_York")!
        suite.expect(C.offsetText(of: TimeZone(identifier: "Asia/Kolkata")!, relativeTo: ny, at: date) == "+10:30",
                     "half-hour offsets")
        suite.expect(C.offsetText(of: TimeZone(identifier: "America/Los_Angeles")!, relativeTo: ny, at: date) == "−3h",
                     "negative offsets")
        suite.expect(C.offsetText(of: ny, relativeTo: ny, at: date) == "same time", "same zone")
        suite.expect(C.searchTimeZones("tok").first == "Asia/Tokyo", "zone search by city")
        suite.expect(C.searchTimeZones("los ang").first == "America/Los_Angeles", "zone search with spaces")

        let zoom = C.meetingLink(url: nil, location: "Zoom", notes: "Join: https://us02web.zoom.us/j/123456789?pwd=abc thanks")
        suite.expect(zoom?.service == .zoom, "zoom links found in notes")
        suite.expect(zoom?.url.scheme == "zoommtg" && zoom?.url.absoluteString.contains("confno=123456789") == true
                     && zoom?.url.absoluteString.contains("pwd=abc") == true, "zoom opens the app: \(zoom?.url.absoluteString ?? "")")
        suite.expect(C.meetingLink(url: "https://meet.google.com/abc-defg-hij", location: nil, notes: nil)?.service == .meet,
                     "meet links from the URL field")
        suite.expect(C.meetingLink(url: nil, location: "https://teams.microsoft.com/l/meetup-join/x", notes: nil)?.service == .teams,
                     "teams links from the location")
        suite.expect(C.meetingLink(url: "https://example.com", location: "Room 4", notes: "no link") == nil,
                     "ordinary links are not meetings")

        let now = date
        suite.expect(C.startsInText(start: now.addingTimeInterval(-60), end: now.addingTimeInterval(600), now: now) == "now",
                     "ongoing events are now")
        suite.expect(C.startsInText(start: now.addingTimeInterval(299), end: now.addingTimeInterval(900), now: now) == "in 5 min",
                     "minutes round up")
        suite.expect(C.startsInText(start: now.addingTimeInterval(80 * 60), end: now.addingTimeInterval(9000), now: now) == "in 1 h 20 min",
                     "hours and minutes")
        suite.expect(C.startsInText(start: now.addingTimeInterval(4 * 3600), end: now.addingTimeInterval(5 * 3600), now: now) == nil,
                     "far events have no countdown")
    }

    // MARK: Quick events

    static func quickEvents(_ suite: TestSuite) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        // Thursday 26 Nov 2026, 9:41.
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 26, hour: 9, minute: 41))!
        func parse(_ text: String) -> QuickEventDraft? { QuickEventParser.parse(text, now: now, calendar: calendar) }
        func parts(_ date: Date) -> [Int] {
            let c = calendar.dateComponents([.month, .day, .hour, .minute], from: date)
            return [c.month!, c.day!, c.hour!, c.minute!]
        }

        let lunch = parse("Lunch with Sam tomorrow 1pm for 90m @ Cafe Luna")
        suite.expect(lunch?.title == "Lunch with Sam", "title: \(lunch?.title ?? "nil")")
        suite.expect(lunch.map { parts($0.start) } == [11, 27, 13, 0], "tomorrow 1pm")
        suite.expect(lunch.map { $0.end.timeIntervalSince($0.start) } == 5400, "for 90m")
        suite.expect(lunch?.location == "Cafe Luna", "location after @")
        suite.expect(lunch?.allDay == false, "timed")

        let range = parse("Design review fri 3-4:30pm")
        suite.expect(range?.title == "Design review", "range title: \(range?.title ?? "nil")")
        suite.expect(range.map { parts($0.start) } == [11, 27, 15, 0], "fri is tomorrow here: \(range.map { parts($0.start) } ?? [])")
        suite.expect(range.map { parts($0.end) } == [11, 27, 16, 30], "range end")

        let allDay = parse("Mom's birthday dec 3")
        suite.expect(allDay?.allDay == true && allDay.map { parts($0.start) } == [12, 3, 0, 0], "date without time is all day")
        suite.expect(allDay?.title == "Mom's birthday", "all-day title")

        let next = parse("Standup next monday at 9:30")
        suite.expect(next.map { parts($0.start) } == [12, 7, 9, 30], "next monday skips this coming one: \(next.map { parts($0.start) } ?? [])")
        suite.expect(next?.title == "Standup", "standup title")

        let thursday = parse("Gym thursday 6pm")
        suite.expect(thursday.map { parts($0.start) } == [12, 3, 18, 0], "a weekday named on that day means next week")

        let atThree = parse("Call dentist at 3")
        suite.expect(atThree.map { parts($0.start) } == [11, 26, 15, 0], "'at 3' means 3 pm today")

        let past = parse("Coffee 8am")
        suite.expect(past.map { parts($0.start) } == [11, 27, 8, 0], "a time long past today moves to tomorrow")

        let noTime = parse("Think about taxes")
        suite.expect(noTime.map { parts($0.start) } == [11, 26, 10, 0], "no time means the next full hour")

        let iso = parse("Flight 2026-12-24 07:15")
        suite.expect(iso.map { parts($0.start) } == [12, 24, 7, 15], "ISO dates with 24 h times")

        let slash = parse("Pay rent 12/1")
        suite.expect(slash.map { parts($0.start) } == [12, 1, 0, 0] && slash?.allDay == true, "US slash dates")
        for text in ["Call 99999999999999999999 minutes before 5pm", "Call 99999999999999999999 hours after 5pm",
                     "Call 5000 minutes before 5", "Call at 99999999999999999999 minutes past 5"] {
            _ = parse(text)
            _ = QuickEventParser.parse(text, now: now, calendar: calendar, reminder: true)
        }
        suite.expect(parse("Call 10 minutes before 5pm")?.start == parse("Call 4:50pm")?.start,
                     "an absurd offset is survived, and an ordinary one still counts")
        let european = QuickEventParser.parse("Pay rent 1/12", now: now, calendar: calendar, monthFirst: false)
        suite.expect(european.map { parts($0.start) } == [12, 1, 0, 0], "day-first slash dates")

        let inDays = parse("Renew passport in 3 days all day")
        suite.expect(inDays?.allDay == true && inDays.map { parts($0.start) } == [11, 29, 0, 0], "in N days")

        let noon = parse("Team lunch today noon")
        suite.expect(noon.map { parts($0.start) } == [11, 26, 12, 0], "noon")

        suite.expect(parse("   ") == nil, "blank is nothing")
        suite.expect(parse("tomorrow 3pm") == nil, "no title is nothing")
        suite.expect(parse("Budget for Monday friends")?.title == "Budget for friends", "a weekday is a complete word")
        suite.expect(parse("Save money")?.title == "Save money", "ordinary words starting with mon stay in the title")
        suite.expect(parse("Review 3 marketing plans")?.title == "Review 3 marketing plans", "a month prefix in a title is not a date")
        suite.expect(parse("Lunch tomorrow 1pm@Cafe Luna")?.location == "Cafe Luna",
                     "compact location markers still follow the time")
        let dottedLocation = parse("Lunch tomorrow 1pm@St.James")
        suite.expect(dottedLocation?.location == "St.James" && dottedLocation?.title == "Lunch",
                     "a dotted compact location follows an explicit time")
        for (time, start, end) in [("9-11am", 9, 11), ("1 pm", 13, 14)] {
            let draft = parse("Lunch tomorrow " + time + "@St.James")
            suite.expect(draft?.location == "St.James" && draft?.title == "Lunch" && draft?.allDay == false
                         && draft.map { parts($0.start) } == [11, 27, start, 0]
                         && draft.map { parts($0.end) } == [11, 27, end, 0],
                         "a dotted location preserves the time " + time)
        }
        let reservedEmail = parse("Email noon@example.com tomorrow @ Office")
        suite.expect(reservedEmail?.title == "Email noon@example.com" && reservedEmail?.allDay == true
                     && reservedEmail?.location == "Office", "time words inside an email stay in the event title")
        let email = parse("Email editor@example.com tomorrow at noon @ Office")
        suite.expect(email?.title == "Email editor@example.com" && email?.location == "Office", "an email address stays in the title")
        suite.expect(parse("Dinner tonight").map { parts($0.start) } == [11, 26, 20, 0], "tonight is a timed evening event")
        suite.expect(parse("Dinner tonight at 7pm").map { parts($0.start) } == [11, 26, 19, 0], "an explicit time takes priority tonight")
        let middayRange = parse("Lunch tomorrow 11-1pm")
        suite.expect(middayRange.map { parts($0.start) } == [11, 27, 11, 0]
                     && middayRange.map { parts($0.end) } == [11, 27, 13, 0], "implicit AM before an explicit PM end")
        for (text, title) in [("Read pages 30-45 tomorrow", "Read pages 30-45"), ("Review invoices 30-60 tomorrow", "Review invoices 30-60"),
                              ("Meet at 45 Main St", "Meet at 45 Main St")] {
            suite.expect(parse(text)?.title == title, "numbers that can't be times stay in the title: " + text)
        }
        suite.expect(parse("Study 25-30 problems at 3pm")?.title == "Study 25-30 problems"
                     && parse("Study 25-30 problems at 3pm").map { parts($0.start)[2] } == 15,
                     "a real time after numbers that can't be one still counts")
        for (text, title) in [("24/7 coverage meeting at 3pm", "24/7 coverage meeting"),
                              ("50/50 split review at 3pm", "50/50 split review")] {
            suite.expect(parse(text)?.title == title && parse(text).map { parts($0.start) } == [11, 26, 15, 0],
                         "a fraction that can't be a date stays in the title: " + text)
        }
        suite.expect(parse("50/50 review 12/5 at 3pm")?.title == "50/50 review"
                     && parse("50/50 review 12/5 at 3pm").map { parts($0.start) } == [12, 5, 15, 0],
                     "a real date after a fraction still counts")
        suite.expect(QuickEventParser.parse("Trip 24/7", now: now, calendar: calendar, monthFirst: false)
                        .map { parts($0.start) } == [7, 24, 0, 0], "24/7 is July 24 where the day comes first")
        for invalid in ["Dinner 25/12 at 7pm", "Meeting 50/50/26", "Meeting 2026-02-30", "Meeting 2/30", "Meeting tomorrow 10:78", "Meeting 25pm", "Meeting 9am-55pm"] {
            suite.expect(parse(invalid) == nil, "an invalid date or time cannot turn into a different appointment: " + invalid)
        }
        suite.expect(parse("Meeting tomorrow for 0m") == nil, "a zero-length duration does not create a full-day event")
        suite.expect(parse("Meeting tomorrow for 100000000000000000000000000 hours") == nil,
                     "a duration that cannot be represented in whole days cannot create an event")
        let leapDay = parse("Party Feb 29")
        suite.expect(leapDay.map { calendar.component(.year, from: $0.start) } == 2028
                     && leapDay.map { parts($0.start) } == [2, 29, 0, 0], "a yearless leap day uses the next real occurrence")
        let spring = calendar.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 12, minute: 30))!
        let dst = QuickEventParser.parse("Lunch 11am", now: spring, calendar: calendar)
        suite.expect(dst.map { parts($0.start) } == [3, 9, 11, 0], "rollover compares the local wall-clock time on a DST change")
        let overnight = parse("Party sat 10pm-1am")
        suite.expect(overnight.map { parts($0.end) } == [11, 29, 1, 0], "ranges past midnight end the next day")
    }

    // MARK: Weather

    static func weather(_ suite: TestSuite) {
        let location = WeatherLocation(name: "Newark", latitude: 40.73571, longitude: -74.17236, timeZone: nil)
        let url = WeatherSupport.forecastURL(for: location, fahrenheit: true)?.absoluteString ?? ""
        suite.expect(url.hasPrefix("https://api.open-meteo.com/v1/forecast?"), "forecast host")
        suite.expect(url.contains("latitude=40.74") && url.contains("longitude=-74.17"), "coordinates are rounded: \(url)")
        suite.expect(url.contains("temperature_unit=fahrenheit"), "unit is passed")
        suite.expect(WeatherSupport.geocodingURL(for: "x") == nil, "one letter does not geocode")
        suite.expect(WeatherSupport.geocodingURL(for: "San Jose")?.absoluteString.contains("name=San%20Jose") == true,
                     "geocoding query is encoded")

        let json = """
        {"timezone":"America/New_York","current":{"temperature_2m":4.6,"apparent_temperature":1.2,"weather_code":2,"is_day":1,"wind_speed_10m":12.5,"relative_humidity_2m":60},
         "hourly":{"time":[1795600800,1795604400,1795608000],"temperature_2m":[4.0,null,5.5],"weather_code":[2,3,61],"precipitation_probability":[0,10,80],"is_day":[1,1,0]},
         "daily":{"time":[1795582800,1795669200],"weather_code":[61,0],"temperature_2m_max":[7.1,9.0],"temperature_2m_min":[1.0,2.5],"precipitation_probability_max":[80,null],"sunrise":[1795607000,1795693000],"sunset":[1795642000,null]}}
        """
        let now = Date(timeIntervalSince1970: 1795600000)
        let snapshot = WeatherSupport.decodeForecast(Data(json.utf8), location: location, fahrenheit: false, now: now)
        suite.expect(snapshot?.current.temperature == 4.6 && snapshot?.current.weatherCode == 2, "current decodes")
        suite.expect(snapshot?.hours.count == 2, "hours with gaps are skipped")
        suite.expect(snapshot?.days.count == 2 && snapshot?.days[1].sunset == nil, "days decode with nulls")
        suite.expect(snapshot?.location.timeZone == "America/New_York", "time zone filled from the answer")
        suite.expect(WeatherSupport.decodeForecast(Data("{}".utf8), location: location, fahrenheit: false, now: now) == nil,
                     "garbage is nil")

        let geo = WeatherSupport.decodeGeocoding(Data("""
        {"results":[{"name":"Newark","latitude":40.7,"longitude":-74.1,"country":"United States","admin1":"New Jersey","timezone":"America/New_York"}]}
        """.utf8))
        suite.expect(geo.first?.name == "Newark, New Jersey", "geocoding names: \(geo.first?.name ?? "")")
        suite.expect(WeatherSupport.decodeGeocoding(Data("{}".utf8)).isEmpty, "no results")

        if let snapshot {
            suite.expect(WeatherSupport.verdict(for: snapshot, location: location, fahrenheit: false, now: now.addingTimeInterval(60)) == .fresh,
                         "a minute-old reading is fresh")
            suite.expect(WeatherSupport.verdict(for: snapshot, location: location, fahrenheit: false, now: now.addingTimeInterval(3600)) == .stale,
                         "an hour-old reading is stale")
            suite.expect(WeatherSupport.verdict(for: snapshot, location: location, fahrenheit: false, now: now.addingTimeInterval(7 * 3600)) == .missing,
                         "a seven-hour-old reading is gone")
            suite.expect(WeatherSupport.verdict(for: snapshot, location: location, fahrenheit: true, now: now) == .missing,
                         "a unit change refetches")
            if let hour = snapshot.hours.first {
                let nearEnd = hour.time.addingTimeInterval(3599)
                suite.expect(WeatherSupport.upcomingHours(snapshot, now: nearEnd).first == hour,
                             "minute 59 still shows the current hour")
                suite.expect(WeatherSupport.upcomingHours(snapshot, now: hour.time.addingTimeInterval(3600)).first != hour,
                             "at the hour boundary the old hour disappears even with a gap in the forecast")
            }
            var remote = snapshot
            remote.location.timeZone = "Asia/Tokyo"
            let midnight = ISO8601DateFormatter().date(from: "2026-11-27T15:00:00Z")!
            remote.days[0].date = midnight.addingTimeInterval(-86400)
            remote.days[1].date = midnight
            suite.expect(remote.today(at: midnight.addingTimeInterval(60)) == remote.days[1]
                         && remote.calendar.component(.hour, from: midnight) == 0,
                         "cached highs and lows switch days at midnight in the forecast city")
            suite.expect(WeatherSupport.temperatureText(1e100) == "—", "an out-of-range forecast temperature is unavailable")
            var moved = location
            moved.latitude += 1
            suite.expect(WeatherSupport.verdict(for: snapshot, location: moved, fahrenheit: false, now: now) == .missing,
                         "a new place refetches")
            suite.expect(WeatherSupport.upcomingHours(snapshot, now: now).count == 2, "upcoming hours")
        }
        suite.expect(WeatherSupport.verdict(for: nil, location: location, fahrenheit: false, now: now) == .missing, "no cache")
        func mayRequest(after error: Error?, _ seconds: TimeInterval) -> Bool {
            WeatherSupport.mayRequest(lastFailure: now, retryDelay: WeatherSupport.retryDelay(after: error),
                                      now: now.addingTimeInterval(seconds))
        }
        suite.expect(!mayRequest(after: nil, 60) && mayRequest(after: nil, 700), "a failing server is left alone for ten minutes")
        suite.expect(!mayRequest(after: URLError(.notConnectedToInternet), 5)
                     && mayRequest(after: URLError(.notConnectedToInternet), 20) && !mayRequest(after: URLError(.badServerResponse), 60),
                     "no connection only waits a moment")
        suite.expect(WeatherSupport.symbolName(code: 0, isDay: false) == "moon.stars.fill", "clear night")
        suite.expect(WeatherSupport.symbolName(code: 95, isDay: true) == "cloud.bolt.rain.fill", "storms")
        suite.expect(WeatherSupport.description(code: 63) == "Rain", "descriptions")
        suite.expect(WeatherSupport.temperatureText(-0.4) == "0°" && WeatherSupport.temperatureText(21.6) == "22°",
                     "temperatures round without minus zero")
        suite.expect(WeatherSupport.rounded(40.73571) == 40.74, "rounding")
    }
}
