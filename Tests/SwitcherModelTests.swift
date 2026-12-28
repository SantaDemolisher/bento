// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import Carbon.HIToolbox
@testable import Bento

/// The switcher's settings, its sizes, and how a selection moves through a list.
enum SwitcherModelTests {
    private typealias Support = SwitcherSupport
    private typealias Row = SwitcherIconRowLayout
    private static let laptop = CGRect(x: 0, y: 0, width: 1440, height: 900)

    static func run(_ suite: TestSuite) {
        settingChecks(suite)
        itemChecks(suite)
        dockIconChecks(suite)
        gridChecks(suite)
        withPreviewSizes(suite)
        iconRowChecks(suite)
        iconRowPreviewChecks(suite)
        pagerChecks(suite)
        groupChecks(suite)
        selectionChecks(suite)
        searchChecks(suite)
        captureChecks(suite)
        titleChecks(suite)
    }

    private static func window(_ id: CGWindowID, _ pid: pid_t, _ title: String = "", app: String = "App",
                               onScreen: Bool = true,
                               frame: CGRect = .zero) -> SwitcherItem {
        .window(id: id, title: title, appName: app, pid: pid, isOnScreen: onScreen, frame: frame)
    }

    private static func settingChecks(_ suite: TestSuite) {
        let range = Support.appearanceDelayMillisecondsRange
        suite.expect(range.contains(Support.defaultAppearanceDelayMilliseconds), "the slider accepts the default delay")
        for (stored, kept) in [(0, 0), (125, 125), (-1, range.lowerBound), (9_000, range.upperBound)] {
            suite.expect(Support.sanitizedAppearanceDelay(milliseconds: stored) == kept,
                         "a delay of \(stored) ms reads as \(kept)")
        }
        for (stored, cap) in [(0, nil), (-3, nil), (1, 2), (6, 6), (9, 9), (10, 10), (11, 10), (99, 10)] {
            suite.expect(Support.sanitizedMaxColumns(stored) == cap,
                         "a column cap of \(stored) reads as \(cap ?? 0), zero being Auto")
        }
        for (enabled, simple, dock, needed) in [(true, true, false, false), (true, false, false, true),
                                                (false, true, true, true),
                                                (false, false, false, false)] {
            suite.expect(Support.needsScreenRecording(switcherEnabled: enabled, simpleMode: simple,
                                                      dockPreviewEnabled: dock) == needed,
                         "Screen Recording is asked for only where previews are captured")
        }
        for (stored, takeover, mode) in [(nil, false, .finder), ("", false, .finder), ("bogus", false, .finder),
                                         ("off", false, .off),
                                         ("finder", false, .finder), ("all", false, .all), ("off", true, .all)]
            as [(String?, Bool, SwitcherWindowlessApps)] {
            suite.expect(SwitcherWindowlessApps.mode(storedValue: stored, takeOverSystemShortcuts: takeover) == mode,
                         "apps without windows: '\(stored ?? "nil")' reads as \(mode), and a takeover keeps every app "
                             + "reachable")
        }
        suite.expect(SwitcherWindowlessApps.migrated(showsWindowlessFinder: true) == .finder
                        && SwitcherWindowlessApps.migrated(showsWindowlessFinder: false) == .off,
                            "the old Finder toggle keeps its meaning")
        suite.expect(WindowSwitchMinimizedPlacement.allCases.map(\.rawValue) == ["normal", "end", "hidden"]
                        && SwitcherScreenPlacement.allCases.map(\.rawValue) == ["pointer", "menuBar", "activeWindow"],
                     "the stored values of both placements are stable")
        let rules = SwitcherAppRule.rules(storedValue: [" com.example.editor ": "showWithoutWindows",
                                                        "com.example.notes": "hidden",
                                                        "com.example.broken": "unknown", "": "windowsOnly"])
        suite.expect(rules == ["com.example.editor": .showWithoutWindows, "com.example.notes": .hidden]
                        && SwitcherAppRule.storedValue(rules) == ["com.example.editor": "showWithoutWindows",
                                                                  "com.example.notes": "hidden"],
                     "app rules trim their app and drop unreadable entries")

        let defaults = MemoryDefaults(), preferences = SwitcherPreferences(defaults: defaults)
        for (key, value, expected) in [(DefaultsKey.switcherScreenPlacement, "bogus", "pointer"),
                                       (DefaultsKey.switcherScreenPlacement, "menuBar", "menuBar")] {
            defaults.set(value, forKey: key)
            suite.expect(preferences.screenPlacement.rawValue == expected,
                         "a stored screen '\(value)' reads as \(expected)")
        }
        for simple in [false, true] {
            for merges in [false, true] {
                for iconRow in [false, true] {
                    defaults.set(simple, forKey: DefaultsKey.switcherSimpleMode)
                    defaults.set(merges, forKey: DefaultsKey.switcherMergeTabs)
                    defaults.set(iconRow, forKey: DefaultsKey.switcherIconRowMode)
                    let name = "simple \(simple), one entry per app \(merges), icon row \(iconRow)"
                    suite.expect(preferences.usesIconRow == (simple || iconRow),
                                 "\(name): simple mode always uses the icon row")
                    suite.expect(preferences.usesWindowRow(in: .allApps) == (simple && !merges)
                                    && preferences.usesWindowRow(in: .frontmostApp) == simple,
                                 "\(name): only the all-apps row groups windows, and a window session never does")
                    suite.expect(preferences.usesIndividualWindows(in: .allApps) == (!merges && (simple || !iconRow))
                                    && preferences.usesIndividualWindows(in: .allWindows)
                                    && !preferences.usesIndividualWindows(in: .frontmostApp),
                                        "\(name): what the shortcut steps through")
                }
            }
        }
    }

    private static func itemChecks(_ suite: TestSuite) {
        let owned = SwitcherItem.window(id: 77, title: "Project", appName: "Primary", pid: 101, windowOwnerPID: 202,
                                        isOnScreen: true,
                                        frame: .zero)
        let entry = SwitcherItem.appOnly(appName: "Primary", pid: 101, isAppHidden: true)
        suite.expect(owned.pid == 101 && owned.windowOwnerPID == 202 && owned.previewWindowID == 77,
                     "an embedded helper's window belongs to its app and keeps its owner")
        suite.expect(owned.windowLabel(noOpenWindow: "None") == "Project"
                        && entry.windowLabel(noOpenWindow: "None") == "None"
                        && owned.windowDetail(noOpenWindow: "None") == "Project"
                               && entry.windowDetail(noOpenWindow: "None") == "None"
                        && window(1, 1, "app").windowDetail(noOpenWindow: "None") == nil
                               && window(1, 1, "").displayTitle == "App",
                     "a label names the window, or says there is none, without repeating the app")
        suite.expect(owned.spokenLabel(noOpenWindow: "None", hiddenApp: "Hidden",
                                       otherDesktop: "Elsewhere") == "Project, Primary"
                        && entry.spokenLabel(noOpenWindow: "None", hiddenApp: "Hidden",
                                             otherDesktop: "Elsewhere") == "Primary, None, Hidden",
                     "the spoken label names the window, its app and why it is not here")

        // Issue #656: a hidden app's windows and other desktops keep their state through every change.
        for (name, change) in [("hidden app", \SwitcherItem.isAppHidden), ("other desktop", \.isOnHiddenSpace)] {
            var item = owned
            item[keyPath: change] = true
            item.isOnScreen = false
            let minimized = item.withMinimized(true)
            suite.expect(minimized[keyPath: change] && minimized.windowOwnerPID == 202
                            && !minimized.withMinimized(false).isOnScreen,
                         "\(name): minimizing and restoring a window puts it on no screen")
            for follows in [false, true] {
                suite.expect(item.isMinimizedForPlacement(treatHiddenAppsLikeMinimized: follows) == (follows
                           && item.isAppHidden)
                                && minimized.isMinimizedForPlacement(treatHiddenAppsLikeMinimized: follows),
                             "\(name): a hidden app is placed like a minimized window only by choice, a minimized one "
                                 + "always")
            }
        }
        suite.expect(entry.isMinimizedForPlacement(treatHiddenAppsLikeMinimized: true),
                     "and so is its entry without windows")
    }

    private static func dockIconChecks(_ suite: TestSuite) {
        let files = FileManager.default
        let bundle = files.temporaryDirectory.appendingPathComponent("bento-dock-icon-\(UUID().uuidString).app")
        let resources = bundle.appendingPathComponent("Contents/Resources")
        defer { try? files.removeItem(at: bundle) }
        try! files.createDirectory(at: resources, withIntermediateDirectories: true)
        let light = resources.appendingPathComponent("chosen-light.png"),
            dark = resources.appendingPathComponent("chosen-dark-color.png")
        let outside = bundle.appendingPathComponent("outside.png")
        for url in [light, dark, outside] { files.createFile(atPath: url.path, contents: Data([0])) }
        func icon(_ name: String, dark: Bool, in bundle: URL) -> URL? {
            SwitcherAppIconCache.declaredDockIconURL(bundleURL: bundle, resourceName: name, darkMode: dark)
        }
        for (name, isDark, expected) in [("chosen-light.png", true, dark), ("chosen-light.png", false, light),
                                         ("chosen-dark-color.png", false, light)] {
            suite.expect(icon(name, dark: isDark, in: bundle) == expected,
                         "\(name) resolves for \(isDark ? "dark" : "light") mode")
        }
        try! files.createSymbolicLink(at: resources.appendingPathComponent("escape.png"), withDestinationURL: outside)
        for name in ["../../outside.png", outside.path, "escape.png", ".", "", "missing.png"] {
            suite.expect(icon(name, dark: true, in: bundle) == nil,
                         "an icon that is missing or outside the app's resources is refused: \(name)")
        }
        try! files.removeItem(at: dark)
        suite.expect(icon("chosen-light.png", dark: true, in: bundle) == light,
                     "the declared icon stands in for a missing sibling")
        let linked = bundle.appendingPathComponent("Linked.app/Contents")
        try! files.createDirectory(at: linked, withIntermediateDirectories: true)
        try! files.createSymbolicLink(at: linked.appendingPathComponent("Resources"), withDestinationURL: resources)
        suite.expect(icon("chosen-light.png", dark: false, in: linked.deletingLastPathComponent()) == nil,
                     "a Resources folder that leads out of the app is refused")
    }

    // MARK: - The grid

    private static func gridChecks(_ suite: TestSuite) {
        // Auto evens the rows out; a cap only narrows that, so six windows on a
        // laptop that fits five stay 3 + 3, not 5 + 1.
        for (count, fits, cap, columns) in [
            (10, 8, nil, 5), (9, 8, nil, 5), (17, 8, nil, 6), (8, 8, nil, 8), (3, 8, nil, 3), (16, 8, nil, 8),
            (4, 15, 3, 3), (7, 15, 3, 3), (20, 15, 6, 6), (2, 15, 3, 2), (4, 2, 3, 2), (6, 5, 8, 3), (5, 4, 8, 3),
                (12, 10, 8, 6),
            (20, 4, 8, 4), (20, 11, 8, 8), (30, 15, 9, 9), (30, 15, 10, 10), (0, 0, nil, 1),
        ] as [(Int, Int, Int?, Int)] {
            suite.expect(SwitcherGrid.columnCount(itemCount: count, fitByWidth: fits, userMax: cap) == columns,
                         "\(count) cards where \(fits) fit, capped at \(cap ?? 0), take \(columns) columns")
        }
        for (index, down, next) in [(1, true, 6), (4, true, 7), (7, true, 7), (6, false, 1), (2, false, 2)] {
            suite.expect(SwitcherGrid.index(index, of: 8, columns: 5, movingDown: down) == next,
                         "from \(index) of 8 in 5 columns \(down ? "down" : "up") lands on \(next)")
        }
        for frame in [laptop, CGRect(x: 0, y: 0, width: 3440, height: 1440),
                      CGRect(x: 0, y: 0, width: 800, height: 600)] {
            for count in [1, 7, 40] {
                let grid = SwitcherGrid.compute(count: count, screenVisibleFrame: frame)
                let searching = SwitcherGrid.compute(count: count, screenVisibleFrame: frame, searchTopInset: 60)
                suite.expect(grid.panelSize.width <= frame.width && grid.panelSize.height <= frame.height
                                && grid.columns * grid.rows >= count && (1...grid.rows).contains(grid.visibleRows)
                                && searching.panelSize.height + 60 <= frame.height && searching.columns == grid.columns,
                             "\(count) cards and the search field fit \(Int(frame.width))x\(Int(frame.height))")
            }
        }
        for (query, pinned, padding, inset) in [("", false, 20, 0), ("a", false, 20, 28), ("", true, 20, 28),
                                                ("a", true, 60, 0)]
            as [(String, Bool, CGFloat, CGFloat)] {
            suite.expect(SwitcherSearchLayout.topInset(query: query, isPinned: pinned,
                                                       contentPadding: padding) == inset,
                         "search '\(query)', pinned \(pinned), takes \(inset) pt above \(padding) pt of padding")
        }
    }

    /// Runs `body` at every preview size, in the test executable's own defaults.
    private static func withPreviewSizes(_ suite: TestSuite) {
        let keys = [DefaultsKey.previewSize, DefaultsKey.switcherPreviewSize]
        defer { keys.forEach(UserDefaults.standard.removeObject) }
        var cards: [CGFloat] = []
        for size in Defaults.allowedPreviewSizes {
            UserDefaults.standard.set(size, forKey: DefaultsKey.switcherPreviewSize)
            let chrome = SwitcherGridCard.height - SwitcherGridCard.thumbnailHeight
            suite.expectClose(chrome,
                              SwitcherGridCard.padding * 2 + SwitcherGridCard.titleSpacing + SwitcherGridCard.titleHeight,
                              "at \(size) a grid card spends the same on its two lines of text")
            suite.expect(SwitcherGridCard.titleHeight >= 31
                            && SwitcherGridCard.fallbackIconSize < SwitcherGridCard.thumbnailHeight,
                         "at \(size) the title fits and the stand-in icon stays inside its thumbnail (#793)")
            suite.expect(Row.appEntryIconSize < Row.previewCardHeight && Row.scale <= 1.15,
                         "at \(size) the icon row stays compact")
            let tile = Row.selectedIconSize + Row.iconTileSpacing + Row.iconTitleHeight + Row.iconTileVerticalPadding * 2
            suite.expectClose(Row.rowHeight - tile, Row.iconTileVerticalMargin * 2,
                              "at \(size) the selection outline fits its row")
            cards.append(SwitcherGridCard.height / PreviewSizing.switcherScale)
            for width in [640.0, 800, 1440] {
                for hints in [false, true] {
                    let frame = CGRect(x: 0, y: 0, width: width, height: 900)
                    let layouts = [1, 2, 8].map {
                        Row.compute(iconCount: 2, selectedWindowCount: $0, maximumWindowCount: 8,
                                    screenVisibleFrame: frame,
                                    showsShortcutHints: hints)
                    }
                    let widths = layouts.map { $0.panelSize(simpleMode: false, windowRow: false).width }
                    suite.expect(Set(widths).count == 1 && widths[0] <= width * 0.96,
                                 "at \(size) on \(width) pt a short row stays put while the selection changes apps")
                    suite.expect(layouts[1].previewFitsWithoutScrolling(cardCount: 2)
                                    && !layouts[2].previewFitsWithoutScrolling(cardCount: 8)
                                    && layouts[0].previewContentWidth == Row.previewCardWidth,
                                 "at \(size) on \(width) pt a pair shows whole, many scroll and one stays compact")
                }
            }
        }
        suite.expect(cards.allSatisfy { abs($0 - cards[0]) < 0.001 }, "a grid card's height follows the preview size")
        UserDefaults.standard.set("small", forKey: DefaultsKey.previewSize)
        suite.expect(PreviewSizing.scale == 0.75 && PreviewSizing.switcherScale > 1,
                     "the switcher and Dock Preview each follow their own size")
        // Small keeps the Dock card no bigger than the 172.5x150.5 it was before whole points.
        let card = DockPreviewSupport.cardSize(scale: 0.75)
        suite.expect(card.width <= 172.5 && card.height <= 150.5 && DockPreviewSupport.cardSpacing < 8
                        && DockPreviewSupport.panelPadding < 10
                        && DockPreviewSupport.cardPadding < 10 && DockPreviewSupport.cardTitleSpacing < 7
                        && DockPreviewSupport.cardThumbnailInset < 5,
                            "Small keeps every Dock Preview gap under the Normal one")
        UserDefaults.standard.set("xlarge", forKey: DefaultsKey.switcherPreviewSize)
        let six = Row.compute(iconCount: 6, selectedWindowCount: 1,
                              screenVisibleFrame: laptop).panelSize(simpleMode: false, windowRow: false)
        let one = Row.compute(iconCount: 1, selectedWindowCount: 1, screenVisibleFrame: laptop)
        suite.expect(six.width < 950 && six.height < 540
                        && one.panelSize(simpleMode: false, windowRow: false).width < 430,
                     "extra large previews leave no giant empty backdrop")
    }

    // MARK: - The icon row

    private static func iconRowChecks(_ suite: TestSuite) {
        typealias Size = (simple: Bool, windowRow: Bool, above: CGFloat)
        for hints in [true, false] {
            let layout = Row.compute(iconCount: 6, selectedWindowCount: 1, screenVisibleFrame: laptop,
                                     showsShortcutHints: hints)
            suite.expect(layout.visibleIconCount == 6 && !layout.isWrapped, "six icons fit one row")
            for (simple, windowRow, above) in [(false, false, Row.previewHeight + Row.previewGap),
                                               (true, false, Row.simpleTitleHeight + Row.simpleTitleGap),
                                                   (true, true, 0)] as [Size] {
                let size = layout.panelSize(simpleMode: simple, windowRow: windowRow)
                suite.expectClose(size.height,
                                  above + Row.rowHeight + (hints ? Row.hintGap + Row.hintHeight : 0) + Row.padding * 2,
                                  "simple \(simple), window row \(windowRow), hints \(hints): the panel holds just "
                                      + "its parts")
                suite.expect(size.width == layout.contentWidth(simpleMode: simple,
                                                               windowRow: windowRow) + Row.padding * 2
                                && size.width >= layout.appRowSurfaceWidth + Row.padding * 2
                                && (windowRow || !simple
                                       || size.width >= layout.simpleTitleSurfaceWidth + Row.padding * 2)
                                && (!hints || size.width >= Row.hintBarWidth + Row.padding * 2)
                                       && size.width <= laptop.width,
                             "simple \(simple), window row \(windowRow), hints \(hints): the panel is as wide as its "
                                 + "widest row")
            }
        }
        // Fewer apps than the hint bar is wide once laid rows out against a width the panel never had.
        let two = Row.compute(iconCount: 2, selectedWindowCount: 1, screenVisibleFrame: laptop,
                              showsShortcutHints: false)
        suite.expect(two.appRowSurfaceWidth < Row.hintBarWidth
                        && two.contentWidth(simpleMode: true, windowRow: true) == two.appRowSurfaceWidth,
                            "two apps need no hint bar's width")
        let pair = Row.compute(iconCount: 1, selectedWindowCount: 2, screenVisibleFrame: laptop,
                               showsShortcutHints: false)
        suite.expect(pair.simpleTitleSurfaceWidth >= Row.simpleTitleChipMaxWidth * 2 + Row.simpleTitleSpacing
                        && pair.panelSize(simpleMode: true,
                                          windowRow: false).width == pair.simpleTitleSurfaceWidth + Row.padding * 2,
                     "a grouped simple panel leaves both window titles visible")
        let titles = Row.compute(iconCount: 3, selectedWindowCount: 1, screenVisibleFrame: laptop,
                                 tileWidth: Row.windowTileWidth)
        suite.expect(titles.appRowContentWidth >= 3 * Row.windowTileWidth,
                     "a window row gives every title its own tile")

        // A cap wraps onto more rows; Auto keeps one row that pages sideways.
        let ultrawide = CGRect(x: 0, y: 0, width: 5120, height: 1415)
        func compute(_ count: Int, on screen: CGRect, cap: Int?, tile: CGFloat = Row.appTileWidth) -> Row {
            Row.compute(iconCount: count, selectedWindowCount: 1, screenVisibleFrame: screen, tileWidth: tile,
                        maxColumns: cap)
        }
        for (count, screen, cap, columns, rows) in [(30, ultrawide, 9, 9, 4), (30, ultrawide, 10, 10, 3),
                                                    (4, ultrawide, 3, 3, 2),
                                                    (30, ultrawide, 8, 8, 4), (30, laptop, 8, 8, 4),
                                                    (30, CGRect(x: 0, y: 0, width: 3440, height: 1440), 8, 8, 4)] {
            let layout = compute(count, on: screen, cap: cap),
                size = layout.panelSize(simpleMode: false, windowRow: false)
            suite.expect(layout.isWrapped && layout.columns == columns && layout.rows == rows
                            && layout.visibleIconCount == count
                            && size.width <= screen.width && size.height <= screen.height,
                         "\(count) icons capped at \(cap) wrap into \(rows) rows of \(columns) inside "
                             + "\(Int(screen.width)) pt")
        }
        let auto = compute(30, on: ultrawide, cap: nil)
        suite.expect(!auto.isWrapped && auto.iconAreaHeight == Row.rowHeight
                        && compute(5, on: ultrawide, cap: 8) == compute(5, on: ultrawide, cap: nil),
                     "Auto stays one row, and so does a row under its cap")
        let narrow = compute(30, on: CGRect(x: 0, y: 0, width: 600, height: 900), cap: 8, tile: Row.windowTileWidth)
        suite.expect(narrow.isWrapped && narrow.columns < 8
                        && narrow.panelSize(simpleMode: false, windowRow: false).width <= 600,
                     "a display that cannot fit the cap takes fewer columns")
        let short = compute(60, on: CGRect(x: 0, y: 0, width: 5120, height: 700), cap: 4)
        suite.expect(short.rows == 15 && (1..<15).contains(short.visibleRows)
                        && short.panelSize(simpleMode: false, windowRow: false).height <= 700,
                            "rows beyond a short screen scroll")
    }

    private static func iconRowPreviewChecks(_ suite: TestSuite) {
        let four = Row.compute(iconCount: 1, selectedWindowCount: 4, maximumWindowCount: 4, sessionScope: .frontmostApp,
                               screenVisibleFrame: laptop)
        let twenty = Row.compute(iconCount: 1, selectedWindowCount: 20, maximumWindowCount: 20,
                                 sessionScope: .frontmostApp,
                                 screenVisibleFrame: CGRect(x: 0, y: 0, width: 640, height: 900))
        suite.expect(four.previewFitsWithoutScrolling(cardCount: 4)
                        && !twenty.previewFitsWithoutScrolling(cardCount: 20)
                        && twenty.panelSize(simpleMode: false, windowRow: false).width <= 640,
                     "a window session shows every preview the display has room for")
        // A capped strip holds fewer cards than it looks like, because the row spaces them.
        let capped = Row.compute(iconCount: 6, selectedWindowCount: 8, screenVisibleFrame: laptop)
        let fitting = Int((capped.previewContentWidth + Row.spacing) / (Row.previewCardWidth + Row.spacing))
        suite.expect(capped.previewFitsWithoutScrolling(cardCount: fitting)
                        && !capped.previewFitsWithoutScrolling(cardCount: fitting + 1),
                     "the strip counts card spacing before it stops scrolling")
        suite.expectClose(capped.appRowSurfaceWidth, capped.appRowContentWidth + Row.rowHorizontalPadding * 2,
                          "the icon surface is padded")
        suite.expectClose(capped.previewSurfaceWidth,
                          min(capped.previewContentWidth + Row.previewPanelPadding * 2, 1440 * 0.96 - Row.padding * 2),
                          "and so is the preview surface")

        // Issue #128: the strip sits under the selected icon, inside the panel.
        let seven = Row.compute(iconCount: 7, selectedWindowCount: 2, screenVisibleFrame: laptop)
        for app in 0..<7 {
            let place = seven.previewPlacement(selectedApp: app, of: 7)
            let rowLeading = (place.contentWidth - seven.appRowSurfaceWidth) / 2 + Row.rowHorizontalPadding
            let icon = rowLeading + CGFloat(app) * (Row.appTileWidth + Row.spacing) + Row.appTileWidth / 2
            let leading = min(max(0, icon - seven.previewSurfaceWidth / 2),
                              place.contentWidth - seven.previewSurfaceWidth)
            suite.expectClose(place.leading, leading, "the strip follows icon \(app) as far as the panel's edges")
        }
        let paging = Row.compute(iconCount: 40, selectedWindowCount: 12, screenVisibleFrame: laptop)
        let centered = paging.previewPlacement(selectedApp: 1, of: 40)
        suite.expectClose(centered.leading, (centered.contentWidth - paging.previewSurfaceWidth) / 2,
                          "a row that pages keeps the strip centered")
        let wrapped = Row.compute(iconCount: 30, selectedWindowCount: 1, screenVisibleFrame: laptop, maxColumns: 8)
        suite.expect(wrapped.previewPlacement(selectedApp: 9, of: 30) == wrapped.previewPlacement(selectedApp: 1,
                of: 30),
                     "on wrapped rows the strip sits over the icon's column")
    }

    private static func pagerChecks(_ suite: TestSuite) {
        typealias Pager = SwitcherIconPager
        suite.expect(Pager.hoverInterval > Pager.repeatInterval && Pager.repeatInterval >= Pager.animationDuration
                        && Pager.animationDuration > 0.15, "an edge hover waits, then steps no faster than the slide")
        for (count, first, clamped) in [(12, -2, 0), (12, 20, 6), (5, 3, 0)] {
            suite.expect(Pager(count: count, visible: 6, first: first).first == clamped,
                         "\(count) icons never scroll past either end")
        }
        for (first, index, revealed) in [(0, 8, 3), (3, 1, 1), (3, 4, 3)] {
            suite.expect(Pager(count: 12, visible: 6, first: first).revealing(index).first == revealed,
                         "revealing \(index) from \(first) slides just far enough")
        }
        for (count, first, hovered, next) in [(12, 0, 5, (1, 6)), (12, 3, 3, (2, 2)), (12, 0, 2, nil), (12, 6, 5, nil),
                                              (5, 0, 3, nil),
                                              (12, 6, 11, nil), (12, 0, 0, nil)] as [(Int, Int, Int,
                                                      (first: Int, icon: Int)?)] {
            let step = Pager(count: count, visible: 6, first: first).stepped(hovering: hovered)
            suite.expect(step?.pager.first == next?.first && step?.icon == next?.icon,
                         "hovering \(hovered) of \(count) from \(first) steps only at an edge with more behind it")
        }
    }

    // MARK: - Moving through apps and windows

    private static let grouped = [window(1, 101), window(2, 101), window(3, 202)]

    private static func groupChecks(_ suite: TestSuite) {
        var elsewhere = window(5, 101, onScreen: false), movie = window(7, 202, onScreen: false)
        elsewhere.isOnHiddenSpace = true
        elsewhere.isFullscreen = true
        movie.isOnHiddenSpace = true
        func representatives(_ items: [SwitcherItem], here: Bool = false) -> [Int] {
            Support.appGroups(items: items, currentSpaceOnly: here).map(\.representativeIndex)
        }
        let groups = Support.appGroups(items: grouped)
        suite.expect(groups.map(\.pid) == [101, 202] && groups.map(\.windowCount) == [2, 1]
                        && representatives(grouped) == [0, 2],
                     "the icon row has one entry per app")
        // Current-desktop mode still lists fullscreen windows from other
        // desktops, but the row must keep picking an app's window here.
        let mixed = [grouped[2], elsewhere, grouped[0]]
        suite.expect(representatives(mixed, here: true) == [0, 2] && representatives(mixed) == [0, 1]
                        && representatives([grouped[2], elsewhere], here: true) == [0, 1]
                        && Support.nextAppSelectionIndex(items: mixed, selectedIndex: 0, delta: 1,
                                                         currentSpaceOnly: true) == 2,
                     "with one desktop a window here stands for its app before a fullscreen one elsewhere")
        let below = [grouped[0], window(6, 303), movie, grouped[2]]
        for (here, target) in [(true, 3), (false, 2)] {
            suite.expect(Support.iconRowSelectionIndex(after: 0, items: below, windowRow: false, columns: 2,
                                                       movingDown: true,
                                                       currentSpaceOnly: here) == target,
                                                           "a step down a row does the same")
        }

        let gamma = SwitcherItem.appOnly(appName: "Gamma", pid: 303),
            delta = SwitcherItem.appOnly(appName: "Delta", pid: 404)
        var hidden = window(4, 505, onScreen: false)
        hidden.isAppHidden = true
        for (items, dividers, name) in [
            ([], [], "an empty row"), (grouped, [], "only apps with windows"),
                ([gamma, delta], [], "only apps without"),
            (grouped + [gamma, delta], [303], "windowless apps last"),
                ([grouped[0], gamma, grouped[2], delta], [303, 202, 404], "mixed apps"),
            ([gamma, grouped[0]], [101], "a windowless app first"),
                ([grouped[0].withMinimized(true), hidden, gamma], [303], "minimized and hidden"),
            ([.appOnly(appName: "Alpha", pid: 101)] + grouped + [gamma], [303], "an app with an entry and windows"),
        ] as [([SwitcherItem], Set<pid_t>, String)] {
            suite.expect(Support.windowlessAppDividerPIDs(items: items) == dividers,
                         "dividers for \(name) go before \(dividers)")
        }

        let apps = (1...25).map { window(CGWindowID($0 * 10), pid_t($0)) }
        let expanded = Support.expandGroupedWindows(orderedWindows: [apps[0], window(11, 1),
                                                                     window(12, 1)] + apps.dropFirst(),
                                                    representatives: Array(apps.prefix(24)))
        suite.expect(expanded.count == 26 && expanded.prefix(3).map(\.windowID) == [10, 11, 12]
                        && !expanded.contains { $0.pid == 25 },
                     "every backing window is expanded without bringing a capped app back")
    }

    private static func selectionChecks(_ suite: TestSuite) {
        for (pids, listed, reversed, start, name) in [
            ([101, 202, 303], true, false, 1, "one step past the window in front"),
                ([101], true, false, 0, "the only entry there is"),
            ([101, 202, 303], true, true, 2, "the far end when opened backward"),
            ([202, 303], false, false, 0, "the first entry when the app in front has no window (#324)"),
            ([101, 101, 202], false, false, 2, "past the windows the front app left minimized or elsewhere"),
            ([202, 303, 101, 101], false, true, 1, "past them backward too"),
                ([101, 101], false, true, 1, "its own last window otherwise"),
            ([101, 101], false, false, 0, "its first when all belong to it"),
                ([], false, false, 0, "in range with nothing to show"),
        ] as [([pid_t], Bool, Bool, Int, String)] {
            suite.expect(Support.initialSelectionPosition(pids: pids, hasForegroundEntry: listed, frontmostPID: 101,
                                                          reversed: reversed)
                            == start, "a session starts on \(name)")
        }
        // Holding the key stops at the ends, like the system switcher.
        for (index, delta, wraps, next) in [(0, 1, true, 2), (2, -1, true, 0), (2, 1, true, 0), (2, 1, false, 2),
                                            (0, -1, false, 0),
                                            (1, -1, false, 1), (0, 1, false, 2)] {
            suite.expect(Support.nextAppSelectionIndex(items: grouped, selectedIndex: index, delta: delta,
                                                       wrapping: wraps) == next,
                         "\(delta) app from \(index), wrapping \(wraps), is \(next)")
        }
        suite.expect(Support.nextAppSelectionIndex(items: Array(grouped.prefix(2)), selectedIndex: 1, delta: 1) == 1,
                     "with one app the exact window stays selected")
        for (index, delta, next) in [(0, 1, 1), (1, 1, 0), (0, -1, 1), (2, 1, 2)] {
            suite.expect(Support.nextWindowSelectionIndexWithinApp(items: grouped, selectedIndex: index,
                                                                   delta: delta) == next,
                         "\(delta) window from \(index) within its app is \(next)")
        }
        // Alpha Beta / Gamma Delta / Epsilon, and 0 1 2 / 3 4 5 / 6.
        let wrapped = [(1, 101), (2, 101), (3, 202), (4, 303), (5, 303), (6, 404), (7, 505)].map { window($0.0, $0.1) }
        for (windowRow, index, down, next) in [
            (false, 1, true, 3), (false, 2, true, 5), (false, 4, false, 0), (false, 5, true, 6), (false, 0, false, nil),
                (false, 1, false, nil),
            (false, 6, true, nil), (false, 9, true, nil), (true, 1, true, 4), (true, 4, false, 1), (true, 5, true, 6),
                (true, 2, false, nil),
            (true, 6, true, nil),
        ] as [(Bool, Int, Bool, Int?)] {
            suite.expect(Support.iconRowSelectionIndex(after: index, items: wrapped, windowRow: windowRow,
                                                       columns: windowRow ? 3 : 2,
                                                       movingDown: down) == next,
                         "\(down ? "down" : "up") from \(index) on wrapped \(windowRow ? "windows" : "apps") is "
                             + "\(next ?? -1)")
        }
        for (index, gone, settled) in [(1, ["b"], 1), (2, ["c"], 1), (0, ["b"], 0), (2, ["a"], 1),
                                       (1, ["a", "b", "c"], nil), (0, ["x"], 0)]
            as [(Int, Set<String>, Int?)] {
            suite.expect(Support.selectionIndex(index, in: ["a", "b", "c"], without: gone) == settled,
                         "without \(gone.sorted()) the selection at \(index) settles on \(settled ?? -1)")
        }

        let left = CGRect(x: 0, y: 0, width: 1920, height: 1080),
            right = CGRect(x: 1920, y: 0, width: 1440, height: 900)
        // Window-server coordinates grow downward, so a lower display has a positive y.
        let lower = CGRect(x: 0, y: 1080, width: 1920, height: 1080)
        for (frame, displays, index) in [
            (CGRect(x: 2000, y: 100, width: 800, height: 600), [left, right], 1),
                (CGRect(x: 1500, y: 100, width: 1000, height: 600), [left, right], 1),
            (CGRect(x: 1500, y: 100, width: 700, height: 600), [left, right], 0),
                (CGRect(x: 200, y: 1300, width: 800, height: 600), [left, lower], 1),
            (CGRect(x: 200, y: -800, width: 800, height: 600), [left, lower], nil),
                (CGRect(x: 5000, y: 0, width: 8, height: 6), [left, right], nil),
            (.zero, [left, right], nil), (left, [], nil),
        ] as [(CGRect, [CGRect], Int?)] {
            suite.expect(Support.displayIndex(showingMostOf: frame, displayBounds: displays) == index,
                         "\(frame) belongs to the display showing most of it, \(index ?? -1)")
        }
    }

    private static func searchChecks(_ suite: TestSuite) {
        let items = [window(1, 1, "Relatório Final", app: "Pages"), window(2, 2, "Inbox", app: "Mail"),
                     window(3, 3, "", app: "Notes")]
        for (query, found) in [("", [1, 2, 3]), ("relatorio", [1]), ("FINAL pages", [1]), ("  mail ", [2]),
                               ("notes", [3]), ("inbox pages", [])]
            as [(String, [CGWindowID])] {
            suite.expect(Support.searchResults(items, query: query).compactMap(\.windowID) == found,
                         "searching '\(query)' finds \(found): every word, whatever its case and accents, in the "
                             + "title or the app")
        }
    }

    // MARK: - Judging captures

    private static func captureChecks(_ suite: TestSuite) {
        let java = "/Users/tester/Library/Java/JavaVirtualMachines/temurin-25.jdk/Contents/Home/bin/java"
        // A JVM that AWT registers reports the bundle identifier of Java's
        // launcher, the same for every program, so a runtime is told apart by its path.
        for (id, path, listed, pauses) in [
            ("com.example.focused", nil, ["com.example.focused"], true),
                ("com.example.other", nil, ["com.example.focused"], false),
            (nil, nil, ["com.example.focused"], false),
                (nil, "/games/emulator", ["com.example.focused", "/games/emulator"], true),
            (nil, "/bin/other", ["/games/emulator"], false), ("net.java.openjdk.java", java, [java], true),
            ("net.java.openjdk.java", java.replacingOccurrences(of: "temurin-25", with: "zulu-21"), [java], false),
            ("com.example.focused", "/Applications/Focused.app/Contents/MacOS/Focused", ["com.example.focused", java],
             true),
        ] as [(String?, String?, [String], Bool)] {
            suite.expect(Support.shouldPausePreviewCapture(frontmostBundleIdentifier: id, frontmostExecutablePath: path,
                                                           excludedBundleIdentifiers: listed) == pauses,
                         "captures \(pauses ? "pause" : "go on") for \(id ?? path ?? "no app") with \(listed) listed")
        }
        var pathWasRead = false
        _ = Support.shouldPausePreviewCapture(frontmostBundleIdentifier: "com.example.other",
                                              frontmostExecutablePath: { pathWasRead = true; return "/x" }(),
                                              excludedBundleIdentifiers: ["com.example.focused"])
        suite.expect(!pathWasRead, "an app's path is not read while no program is listed by its path")
        // Each list pauses only its own captures.
        let provider = PreviewPauseHost.self
        provider.UserDefaults.standard.lists = [DefaultsKey.windowPreviewExcludedApps: ["com.example.vault"],
                                                DefaultsKey.switcherPreviewExcludedApps: ["com.example.game", java]]
        for (id, path, dock, switcher) in [("com.example.vault", nil, true, false),
                                           ("com.example.game", nil, false, true),
                                           (nil, java, false, true), ("net.java.openjdk.cmd", java, false, true)]
            as [(String?, String?, Bool, Bool)] {
            provider.NSWorkspace.shared.frontmostApplication = .init(bundleIdentifier: id,
                                                                     executableURL: path.map(URL.init(fileURLWithPath:)))
            suite.expect(provider.captureIsPaused(excludedAppsKey: DefaultsKey.windowPreviewExcludedApps) == dock
                            && provider.captureIsPaused(excludedAppsKey: DefaultsKey.switcherPreviewExcludedApps) == switcher,
                         "\(id ?? path ?? "") pauses the captures of the list it is on")
        }

        func grid(_ draw: (CGContext, CGRect) -> Void) -> [Double] {
            let context = CGContext(data: nil, width: 320, height: 200, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.setFillColor(CGColor(gray: 0.4, alpha: 1))
            draw(context, CGRect(x: 0, y: 0, width: 320, height: 200))
            return Support.alphaGrid(of: context.makeImage()!)!
        }
        let captures: [(name: String, grid: [Double], transformed: Bool)] = [
            ("an opaque window", grid { $0.fill($1) }, false),
            ("a window with rounded corners", grid {
                $0.addPath(CGPath(roundedRect: $1, cornerWidth: 12, cornerHeight: 12, transform: nil))
                $0.fillPath()
            }, false),
            ("the small sheared snapshot Stage Manager renders for a parked window", grid {
                $0.concatenate(CGAffineTransform(a: 0.35, b: 0.12, c: -0.18, d: 0.35, tx: 112, ty: 60))
                $0.fill($1)
            }, true),
            // Only the two corners outside the parallelogram stay transparent.
            ("a sheared capture that fills its bounds", grid {
                $0.addLines(between: [CGPoint(x: 80, y: 0), CGPoint(x: 320, y: 0), CGPoint(x: 240, y: $1.height),
                                      CGPoint(x: 0, y: $1.height)])
                $0.fillPath()
            }, true),
            ("a malformed grid", [], false),
        ]
        for capture in captures {
            suite.expect(Support.captureLooksTransformed(alphaGrid: capture.grid) == capture.transformed,
                         "\(capture.name) is \(capture.transformed ? "rejected" : "kept")")
        }
        // Pixels measured on a 620 by 452 point window: whole, hanging over the bottom edge and past the side.
        let window = CGSize(width: 620, height: 452)
        for (width, height, size, covers) in [(1240, 904, window, true), (1240, 144, window, false),
                                              (120, 904, window, false), (620, 452, window, true),
                                              (2200, 424, CGSize(width: 1100, height: 212), true),
                                                  (1240, 144, .zero, true), (0, 904, window, true)] {
            suite.expect(Support.captureCoversWindow(imageWidth: width, imageHeight: height,
                                                     windowSize: size) == covers,
                         "\(width)x\(height) pixels \(covers ? "can be" : "are not") the whole of \(size), at any "
                             + "display scale")
        }

        for (ids, active, touched, limit, victims) in [([1, 2, 3], [], [:], 3, []),
                                                       ([1, 2, 3, 4], [1], [2: 10, 3: 5, 4: 20], 3, [3]),
                                                       ([1, 2, 3, 4], [3], [1: 1, 2: 2, 4: 4], 2, [1, 2])]
            as [(Set<CGWindowID>, Set<CGWindowID>, [CGWindowID: TimeInterval], Int, [CGWindowID])] {
            suite.expect(Support.staleCacheVictims(ids: ids, active: active, lastTouched: touched,
                                                   limit: limit) == victims,
                         "over \(limit) previews the oldest go, never one being refreshed: \(victims)")
        }
        for (sizes, active, victims) in [([1: 30, 2: 30], [], []), ([1: 60, 2: 60, 3: 60], [], [1, 2]),
                                         ([1: 60, 2: 60, 3: 60], [1], [2, 3])]
            as [([CGWindowID: Int], Set<CGWindowID>, [CGWindowID])] {
            suite.expect(Support.cacheByteBudgetVictims(sizes: sizes, active: active, lastTouched: [1: 1, 2: 2, 3: 3],
                                                        budget: 100) == victims,
                         "over 100 bytes the oldest go until the rest fit: \(victims)")
        }

        // Rows shift right going down: the corners must be the parallelogram's
        // extremes so that rectification can undo it.
        var sheared = [UInt8](repeating: 0, count: 120 * 100)
        for y in 0..<100 { for x in (y / 5)..<(80 + y / 5) { sheared[y * 120 + x] = 255 } }
        let corners = Support.opaqueQuadCorners(alpha: sheared, width: 120, height: 100)
        suite.expect(corners?.topLeft == .zero && corners?.topRight == CGPoint(x: 79, y: 0)
                        && corners?.bottomRight == CGPoint(x: 98, y: 99)
                        && corners?.bottomLeft == CGPoint(x: 19, y: 99),
                            "quad corners land on the sheared mask's extremes")
        suite.expect(Support.opaqueQuadCorners(alpha: [UInt8](repeating: 0, count: 120 * 100), width: 120,
                                               height: 100) == nil,
                     "an empty capture has no corners")
    }

    private static func titleChecks(_ suite: TestSuite) {
        let long = String(repeating: "measurement ", count: 8), band = DockPreviewSupport.cardTitleTextWidth
        suite.expect(ScrollingTitle.lineWidth("Preferences",
                                              weight: .semibold) > ScrollingTitle.lineWidth("Preferences",
                                                      weight: .regular),
                     "the selected card's heavier name is measured as the heavier name")
        for (title, width, hovered, reduced, moves) in [("Mail", band, true, false, false),
                                                        (long, band, true, false, true), (long, 0, true, false, false),
                                                        (long, band, false, false, false),
                                                            (long, band, true, true, false)] {
            suite.expect(ScrollingTitle.moves(title, weight: .regular, width: width, isHovered: hovered,
                                              reduceMotion: reduced) == moves,
                         "'\(title.prefix(12))' in \(width) pt, hovered \(hovered), reduced motion \(reduced), moves: "
                             + "\(moves)")
        }
    }
}

/// Hosts the production pause check with in-memory preferences and a scripted
/// frontmost app.
enum PreviewPauseHost {
    final class UserDefaults {
        static let standard = UserDefaults()
        var lists: [String: [String]] = [:]
        func stringArray(forKey key: String) -> [String]? { lists[key] }
    }

    final class NSWorkspace {
        struct App { let bundleIdentifier: String?; var executableURL: URL? }
        static let shared = NSWorkspace()
        var frontmostApplication: App?
    }
}
