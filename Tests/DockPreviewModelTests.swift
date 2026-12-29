// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
@testable import Bento

/// Dock Preview's sizes, timing, placement and window bookkeeping.
enum DockPreviewModelTests {
    private typealias Support = DockPreviewSupport
    private static let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)

    static func run(_ suite: TestSuite) {
        preferenceChecks(suite)
        cardChecks(suite)
        placementChecks(suite)
        windowChecks(suite)
        DockPreviewScopeTests.run(suite)
    }

    private static func preferenceChecks(_ suite: TestSuite) {
        let resting = DockPreviewPreferences.sanitized(orientation: "left", autohide: true, tileSize: 81,
                                                       magnification: false,
                                                       magnifiedTileSize: 100)
        suite.expect(resting == DockPreviewPreferences(orientation: .left, autohide: true, tileSize: 81,
                                                       magnification: false,
                                                       magnifiedTileSize: 100), "valid Dock values are kept")
        suite.expect(DockPreviewPreferences.sanitized(orientation: "bad", autohide: nil, tileSize: 999,
                                                      magnification: nil,
                                                      magnifiedTileSize: nil)
                        == DockPreviewPreferences(orientation: .bottom, autohide: false, tileSize: 256,
                                                  magnification: false,
                                                  magnifiedTileSize: 128),
                                                      "missing and out-of-range Dock values are repaired")
        let magnified = DockPreviewPreferences(orientation: .bottom, autohide: false, tileSize: 64, magnification: true,
                                               magnifiedTileSize: 128)
        suite.expect(magnified.hoverTileSize == 128 && resting.hoverTileSize == 81,
                     "the hover tile follows the magnified size only while magnification is on")
        let states: [(enabled: Bool, accessibility: Bool, recording: Bool, canRun: Bool,
                      reason: DockPreviewBlockedReason?)] = [
            (false, true, true, false, nil), (true, false, true, false, .missingAccessibility),
            (true, true, false, false, .missingScreenRecording), (true, true, true, true, nil),
        ]
        for preferences in [resting, magnified] {
            for state in states {
                suite.expect(Support.availability(enabled: state.enabled, hasAccessibility: state.accessibility,
                                                  hasScreenRecording: state.recording, preferences: preferences)
                                == DockPreviewAvailability(canRun: state.canRun, blockedReason: state.reason),
                             "Dock Preview needs its switch and both permissions, and names the missing one: \(state)")
            }
        }

        for (stored, kept) in [(0.7, 0.7), (0, Support.backgroundOpacityRange.lowerBound),
                               (-3, Support.backgroundOpacityRange.lowerBound),
                               (4, 1), (.nan, 1), (.infinity, 1)] {
            suite.expect(Support.sanitizedBackgroundOpacity(stored) == kept,
                         "a stored panel opacity of \(stored) reads as \(kept)")
        }
        let range = Support.openDelayMillisecondsRange
        suite.expect(range.contains(Support.defaultOpenDelayMilliseconds), "the default delay is one the field accepts")
        for (stored, kept) in [(350, 350), (-1, range.lowerBound), (0, range.lowerBound), (9_000, range.upperBound)] {
            suite.expect(Support.sanitizedOpenDelay(milliseconds: stored) == kept,
                         "a stored delay of \(stored) ms reads as \(kept)")
        }
        suite.expectClose(Support.openDelay(milliseconds: 250), 0.25, "stored milliseconds drive the timer in seconds")
        for delay in range.map(Support.openDelay) {
            let prefetch = Support.prefetchDelay(openDelay: delay)
            // What opens must still be true, and nothing is read before the pointer has held still.
            suite.expect(Support.switchDelay <= delay && prefetch <= delay && prefetch >= Support.prefetchLead
                            && delay - prefetch <= Support.prefetchLead + 0.0001,
                         "at \(delay)s the window list is read within the lead before opening, and switching is no "
                             + "slower")
        }
        suite.expect(Support.switchDelay + 0.06 < Support.openDelay(milliseconds: range.lowerBound),
                     "a switch, reading its window list inline, still lands before the shortest fresh open")
        suite.expect(Support.mouseMoveSampleInterval > 0 && Support.mouseMoveSampleInterval <= 1.0 / 60
                        && Support.mouseMoveSampleInterval < Support.switchDelay,
                            "mouse movement is sampled faster than hover intent")
    }

    /// The preview size setting sizes the picture, not the writing around it.
    private static func cardChecks(_ suite: TestSuite) {
        let scales = Defaults.allowedPreviewSizes.map { PreviewSizing.scale(for: $0) }
        suite.expect(scales.contains(1)
                        && Set(scales.map { Support.cardPictureSize(scale: $0).width }) == [144, 200, 280, 360],
                     "the four preview sizes are 144, 200, 280 and 360 pt wide")
        for scale in scales {
            let card = Support.cardSize(scale: scale), minimal = Support.cardSize(scale: scale, minimal: true)
            let thumbnail = Support.cardThumbnailSize(scale: scale), picture = Support.cardPictureSize(scale: scale)
            suite.expect([card.width, card.height, minimal.width, minimal.height].allSatisfy { $0 == $0.rounded() },
                         "a card is whole points on both sides at \(scale), minimal or not")
            suite.expect(card.height - thumbnail.height - 13 * scale >= Support.cardTitleHeight,
                         "a card keeps a full title band at \(scale), never a scaled-down one")
            // The well is cut to the shape of the screen the capture came from, so
            // a full-height window fills it instead of sitting between two bars.
            suite.expect(abs(picture.width / picture.height - 1.6) < 0.001 && picture.width < thumbnail.width
                            && picture.height < thumbnail.height,
                                "the picture is 16:10 and inset in its well at \(scale)")
            suite.expect(Support.cardFallbackIconSize(scale: scale) < thumbnail.height,
                         "the stand-in icon fits the well at \(scale)")
        }
        suite.expect(Support.cardTitleHeight >= 20,
                     "the title band holds one line of 12pt semibold beside two 16pt controls")
        // The thumbnail is derived from the card, so a constant changed on its
        // own must not silently eat into it or leave the card short.
        let chrome = Support.cardPadding * 2
        suite.expectClose(Support.cardThumbnailHeight + chrome + Support.cardTitleSpacing + Support.cardTitleHeight,
                          Support.cardHeight, "a card's chrome and thumbnail add up to the card")
        suite.expect(Support.cardThumbnailHeight > Support.cardHeight * 0.7, "the thumbnail keeps most of the card")
        // Minimal previews have no title band, so the card loses its height
        // rather than handing it to a picture too narrow to use it.
        UserDefaults.standard.set(true, forKey: DefaultsKey.minimalWindowPreviews)
        suite.expectClose(Support.cardHeight, Support.cardThumbnailHeight + chrome,
                          "a minimal card is the thumbnail and its padding")
        UserDefaults.standard.removeObject(forKey: DefaultsKey.minimalWindowPreviews)

        for (hovering, selected) in [(false, false), (true, false), (false, true)] {
            suite.expect(Support.showsCardControls(isHovering: hovering,
                                                   isSelected: selected) == (hovering || selected),
                         "the pointer or the selection summons a card's window controls")
        }
        suite.expect(Support.showsCardAppBadge(hasPreview: true) && !Support.showsCardAppBadge(hasPreview: false),
                     "only a card with a capture takes the app's badge: without one the icon is its watermark")
        suite.expect((1..<Support.cardThumbnailWidth).contains(Support.cardTitleTextWidth),
                     "the name's room is the band less the two controls beside it")
    }

    private static func placementChecks(_ suite: TestSuite) {
        let icon = CGRect(x: 660, y: 0, width: 80, height: 80), size = CGSize(width: 400, height: 160)
        func frame(_ anchor: CGRect, _ orientation: DockPreviewOrientation) -> CGRect {
            Support.panelFrame(anchor: anchor, panelSize: size, screenVisibleFrame: screen, orientation: orientation)
        }
        let bottom = frame(icon, .bottom)
        suite.expect(bottom.midX == icon.midX && bottom.minY > icon.maxY,
                     "a bottom panel sits centered above its Dock icon")
        suite.expect(frame(CGRect(x: 0, y: 380, width: 80, height: 80), .left).minX > 80
                        && frame(CGRect(x: 1360, y: 380, width: 80, height: 80), .right).maxX < 1360,
                     "a side panel sits beside the Dock")
        // A neighbouring Dock icon must fall outside the corridor; otherwise
        // returning to the Dock can never hand the session to another app and
        // the panel stays stuck on the previous one.
        let corridor = Support.hoverCorridor(iconFrame: icon, panelFrame: bottom, orientation: .bottom)
        suite.expect(corridor.contains(CGPoint(x: icon.midX, y: (icon.maxY + bottom.minY) / 2))
                        && !corridor.contains(CGPoint(x: icon.maxX + 48, y: 40)),
                     "the corridor keeps the way from icon to panel alive, and no neighbouring icon")
        suite.expect(Support.dockProximityBand(tileSize: 64) >= 160 && Support.dockProximityBand(tileSize: 128) > 128
                        && Support.dockProximityBand(tileSize: 200) > Support.dockProximityBand(tileSize: 64),
                     "the proximity band covers a default and a fully magnified icon, and grows with the tile")

        // The header carries the window counter and the steppers that move
        // between windows, so one window leaves it with nothing to say.
        func panel(_ count: Int, pinned: Bool = false, _ orientation: DockPreviewOrientation = .bottom) -> CGSize {
            Support.panelSize(itemCount: count, screenVisibleFrame: screen, isPinned: pinned, orientation: orientation)
        }
        suite.expect(panel(2).width > panel(1).width, "the panel shrinks when a card is removed")
        suite.expect(!Support.showsPanelHeader(isPinned: false) && Support.showsPanelHeader(isPinned: true),
                     "only a pinned panel has the header that names it and moves it")
        suite.expect(panel(1).height == Support.cardHeight + Support.panelPadding * 2
                        && panel(1, pinned: true).height == panel(1).height + Support.panelHeaderHeight,
                     "a panel is the card and the padding, plus the header when pinned")
        // Cards run along the Dock's own edge; a pinned panel is detached from it.
        for (orientation, pinned, stacks) in [(DockPreviewOrientation.bottom, false, false), (.left, false, true),
                                              (.right, false, true),
                                              (.right, true, false)] {
            suite.expect(Support.stacksVertically(orientation: orientation, isPinned: pinned) == stacks,
                         "a \(orientation) panel \(stacks ? "stacks its cards" : "sets them in a row"), pinned "
                             + "\(pinned)")
        }
        suite.expect(panel(3, .right).width == Support.cardWidth + Support.panelPadding * 2
                        && panel(3, .right).height > panel(3).height && panel(3, .right).width < panel(3).width,
                     "a side panel is one card wide however many windows it holds")
        func visible(_ count: Int) -> Int {
            Support.visibleCardCount(itemCount: count, screenVisibleFrame: screen, orientation: .bottom,
                                     isPinned: false)
        }
        suite.expect(visible(99) < 99 && visible(2) == 2,
                     "the panel reports how many cards it shows before it has to scroll")
        for (orientation, stacks) in [(DockPreviewOrientation.bottom, false), (.left, true)] {
            for count in [1, 2, 99] {
                let shown = Support.visibleCardCount(itemCount: count, screenVisibleFrame: screen,
                                                     orientation: orientation, isPinned: false)
                suite.expect(Support.showsEveryCard(count, in: panel(count, orientation), stacksVertically: stacks)
                                == (shown == count),
                             "\(count) cards at a \(orientation) Dock scroll only when their own panel cuts them off")
            }
        }

        let drop = CGRect(x: -1440, y: 24, width: 1440, height: 876)
        for (pointer, size, origin, name) in [
            (CGPoint(x: -700, y: 500), CGSize(width: 600, height: 400), CGPoint(x: -700, y: 500),
             "inside the screen keeps the pointer"),
            (CGPoint(x: -20, y: 100), CGSize(width: 600, height: 400), CGPoint(x: -600, y: 424),
             "at an edge keeps the window reachable"),
            (CGPoint(x: -700, y: 500), CGSize(width: 1800, height: 1000), CGPoint(x: -1440, y: 900),
             "keeps an oversized title bar on it"),
        ] {
            suite.expect(Support.dragOrigin(pointer: pointer, windowSize: size, visibleFrame: drop) == origin,
                         "a drop \(name)")
        }
        for (hasWindow, isFullscreen) in [(true, false), (true, true), (false, false)] {
            suite.expect(Support.canDragToPlace(hasWindowID: hasWindow,
                                                isFullscreen: isFullscreen) == (hasWindow && !isFullscreen),
                         "a card is dragged unless it has no window or its window owns its Space")
        }
    }

    private static func windowChecks(_ suite: TestSuite) {
        let card = CGRect(x: 0, y: 25, width: 120, height: 80), inside = CGPoint(x: 60, y: 50)
        func handles(_ type: NSEvent.EventType, _ button: Int, _ point: CGPoint, hidden: Bool = false) -> Bool {
            Support.handlesMiddleClick(eventType: type, buttonNumber: button, point: point, visibleRect: card,
                                       isHidden: hidden)
        }
        for type: NSEvent.EventType in [.leftMouseDown, .rightMouseDown, .otherMouseDown, .otherMouseUp, .mouseMoved] {
            for button in 0...4 {
                suite.expect(handles(type, button,
                                     inside) == (button == 2 && [.otherMouseDown, .otherMouseUp].contains(type)),
                             "only middle-button presses and releases belong to a card")
            }
        }
        suite.expect([CGPoint(x: 60, y: 10), CGPoint(x: 130, y: 50),
                      CGPoint(x: 60, y: 110)].allSatisfy { !handles(.otherMouseDown, 2, $0) }
                        && !handles(.otherMouseDown, 2, inside, hidden: true),
                            "clipped, off-card and hidden areas close nothing")

        func window(_ id: CGWindowID) -> SwitcherItem {
            SwitcherItem.window(id: id, title: "Window \(id)", appName: "App", pid: 1, isOnScreen: true, frame: .zero)
        }
        let byUse = [30, 10, 20].map(window)
        suite.expect(Support.orderedWindows(byUse, order: .lastUse).map(\.windowID) == [30, 10, 20]
                        && Support.orderedWindows(byUse, order: .creation).map(\.windowID) == [10, 20, 30]
                        && Support.orderedWindows([], order: .creation).isEmpty,
                            "creation order sorts by window ID, last use is kept")

        var requests: [String] = []
        for (quits, accepts) in [(false, true), (true, true), (true, false)] {
            Support.performCloseAction(quitAppOnClose: quits, requestQuit: { requests.append("quit"); return accepts },
                                       closeWindow: { requests.append("close") })
        }
        suite.expect(requests == ["close", "quit", "quit", "close"],
                     "closing closes a window, or quits and falls back when refused")

        for (selected, ids, text) in [(nil, [11], nil), (nil, [11, 22, 33], "3"), (22, [11, 22, 33], "2/3")]
            as [(CGWindowID?, [CGWindowID], String?)] {
            suite.expect(Support.windowPositionText(selectedWindowID: selected, windowIDs: ids) == text,
                         "the counter for \(selected ?? 0) in \(ids) reads \(text ?? "nothing")")
        }
        for (selected, ids, offset, next) in [(22, [11, 22, 33], 1, 33), (11, [11, 22, 33], -1, 33),
                                              (nil, [11, 22, 33], 1, 11),
                                              (nil, [11, 22, 33], -1, 33), (nil, [], 1, nil)]
            as [(CGWindowID?, [CGWindowID], Int, CGWindowID?)] {
            suite.expect(Support.adjacentWindowID(selectedWindowID: selected, windowIDs: ids, offset: offset) == next,
                         "\(offset) from \(selected ?? 0) in \(ids) wraps to \(next ?? 0)")
        }
        var closings = 0
        let pinned = DockPreviewPinnedPanel(appPID: 1, windows: [window(11), window(22), window(33)], previews: [:],
                                            selectedWindowID: 11, currentAppName: "App") { _ in closings += 1 }
        pinned.selectAdjacentWindow(offset: -1)
        suite.expect(pinned.selectedWindowID == 33, "a pinned preview steps around its windows")
        pinned.preview(window(22))
        pinned.endPreview(window(22))
        pinned.preview(window(44))
        suite.expect(pinned.selectedWindowID == 22, "it keeps its choice when the pointer leaves, among its own windows")
        pinned.togglePinned()
        suite.expect(closings == 1 && pinned.isPinned, "its pin closes it")

        let screen = CGRect(x: 0, y: 0, width: 800, height: 600), pad = Support.edgePadding
        func clamped(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat = 200) -> CGRect {
            Support.clampedPanelFrame(CGRect(x: x, y: y, width: width, height: 100), screenVisibleFrame: screen)
        }
        suite.expect(clamped(300, 200).origin == CGPoint(x: 300, y: 200)
                     && clamped(-50, 900).origin == CGPoint(x: pad, y: 500 - pad)
                     && clamped(700, -9).origin == CGPoint(x: 600 - pad, y: pad)
                     && clamped(90, 200, 900) == CGRect(x: pad, y: 200, width: 900, height: 100),
                     "a panel stays inside its screen, and one too wide for it starts at the left")
        for (closed, ids, selected, remaining, selection) in [
            (22, [11, 22, 33], 22, [11, 33], nil), (22, [11, 22, 33], 11, [11, 33], 11), (44, [44], 44, [], nil),
        ] as [(CGWindowID, [CGWindowID], CGWindowID, [CGWindowID], CGWindowID?)] {
            let state = Support.closeState(afterRemoving: closed, windowIDs: ids, selectedWindowID: selected)
            suite.expect(state.remainingWindowIDs == remaining && state.selectedWindowID == selection
                            && state.shouldEndSession == remaining.isEmpty,
                                "closing \(closed) of \(ids) leaves \(remaining)")
        }

        let shown = window(77), minimized = shown.withMinimized(true), restored = minimized.withMinimized(false)
        suite.expect(minimized.id == shown.id && minimized.windowID == 77 && minimized.isMinimized
                        && !minimized.isOnScreen
                        && restored.id == shown.id && !restored.isMinimized && restored.isOnScreen,
                     "minimizing and restoring keep the window's identity")
        let minimize = DockPreviewMinimizeConfirmation(current: false)
        let restore = DockPreviewMinimizeConfirmation(current: false, pending: minimize)
        let again = DockPreviewMinimizeConfirmation(current: false, pending: restore)
        suite.expect(minimize.minimized && !restore.minimized && again.minimized && again != minimize,
                     "rapid taps reverse the pending intent and give each confirmation its own identity")
        suite.expect(minimize.outcome(observed: nil, attempt: 0, isListed: false) == .finished(nil)
                        && minimize.outcome(observed: nil, attempt: 0) == .retry
                               && restore.outcome(observed: nil, attempt: 0) == .retry
                        && restore.outcome(observed: nil, attempt: 3) == .finished(nil)
                        && restore.outcome(observed: false, attempt: 0) == .finished(false)
                        && restore.outcome(observed: true, attempt: 3) == .finished(true),
                     "an unreadable minimize state is retried, and ends without a state when it stays so or the "
                         + "window is gone")
        for (minimized, selected, kept) in [(true, 78, 78), (false, 78, 78),
                                            (true, 77, nil)] as [(Bool, CGWindowID, CGWindowID?)] {
            suite.expect(DockPreviewMinimizeConfirmation.selection(afterUpdating: 77, minimized: minimized,
                                                                   selected: selected) == kept,
                         "a delayed confirmation keeps a newer selection on another window")
        }
    }
}
