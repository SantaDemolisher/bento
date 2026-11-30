// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import CoreGraphics
import Foundation

enum DuplicateMenuBarReviewTests {
    static func run(_ suite: TestSuite) {
        typealias Review = DuplicateMenuBarReview
        let icons = Review.Icon.allCases
        for icon in icons {
            for installed in [false, true] {
                for visible in [false, true] {
                    for usable in [false, true] {
                        let offered = Review.offers(icon, installed: { $0 == icon && installed },
                                                    visible: { $0 == icon && visible }, usable: { $0 == icon && usable })
                        suite.expect(offered == (installed && visible && usable),
                                     "\(icon.title) requires installation, panel visibility and usable controls")
                    }
                }
            }
        }
        suite.expect(Review.showInOnboarding(firstRunMode: true, hasOnboarded: false), "first setup gets the card")
        suite.expect(!Review.showInOnboarding(firstRunMode: false, hasOnboarded: false), "tour replay never gets the card")
        suite.expect(!Review.showInOnboarding(firstRunMode: true, hasOnboarded: true), "existing setup never gets the card")
        suite.expect(Review().isEmpty, "nothing to offer hides the card")

        var review = Review(eligible: icons)
        suite.expect(review.rows == icons && review.cannotCheck && !review.isEmpty, "without accessibility, list only unverified replacements")
        review.update([.wifi: .showing, .bluetooth: .unknown, .sound: .absent, .battery: .absent])
        suite.expect(review.rows == [.wifi] && review.cannotCheck, "with access, only list exact visible items and acknowledge uncertainty")
        review.update([.wifi: .absent, .bluetooth: .absent, .sound: .absent, .battery: .absent])
        suite.expect(review.rows == [.wifi] && review.status(for: .wifi)?.rawValue == "No longer showing", "disappearance is observed without attributing intent")
        suite.expect(!review.cannotCheck && !review.hasShowingIcons, "a complete empty check can say none are showing")
        review.update([:])
        suite.expect(review.rows == icons && review.cannotCheck && review.status(for: .wifi) == nil, "withdrawn access clears verified statuses")

        let bar = CGRect(x: 0, y: 0, width: 1000, height: 30)
        let notch = CGRect(x: 450, y: 0, width: 100, height: 30)
        let frame = CGRect(x: 550, y: 1, width: 25, height: 28)
        for icon in icons {
            let id = icon.identifier
            let clock: (String?, CGRect?) = ("com.apple.menuextra.clock", nil)
            func check(_ items: [(String?, CGRect?)]) -> Review.Visibility {
                Review.visibility(of: id, items: items, menuBars: [bar], notches: [notch])
            }
            suite.expect(check([(id, frame)]) == .showing, "\(icon.title) requires an exact, visible match")
            suite.expect(check([(id + "Other", frame), clock]) == .unknown, "an unfamiliar identifier is neither a match nor proof of absence")
            suite.expect(check([(id, frame), (nil, frame)]) == .showing, "an unreadable neighbor doesn't hide an exact match")
            suite.expect(check([(id, frame), (id, frame)]) == .unknown, "non-unique match cannot be confirmed")
            suite.expect(check([(nil, frame), clock]) == .unknown, "unreadable identity prevents an absence claim")
            suite.expect(check([clock, ("com.apple.menuextra.controlcenter", frame),
                                ("live-activity-pill-com.example", frame)]) == .absent, "a missing icon is absent among known items")
            suite.expect(check([]) == .unknown, "an empty menu bar couldn't be read, because the clock is always there")
            suite.expect(check([(id, nil)]) == .unknown, "an unreadable position is unknown")
            suite.expect(check([(id, .zero)]) == .unknown, "empty frames are unknown")
            suite.expect(check([(id, frame.offsetBy(dx: -10, dy: 0)), (nil, frame), clock]) == .unknown,
                         "a hidden match proves nothing while another item is unreadable")
            suite.expect(check([(id, frame.offsetBy(dx: -10, dy: 0)), clock]) == .absent, "notch overlap hides the icon")
            suite.expect(check([(id, frame.offsetBy(dx: 440, dy: 0)), clock]) == .absent, "partly off screen is not confirmed")
            suite.expect(check([(id, frame.offsetBy(dx: 0, dy: 40)), clock]) == .absent, "an on-screen item outside the menu bar does not count")
        }

        // Measured on macOS 27.2.1: lowercase names, and a 33-point item in a 32-point bar.
        suite.expect(icons.map(\.identifier) == ["wifi", "bluetooth", "sound", "battery"].map { "com.apple.menuextra." + $0 },
                     "identifiers are lowercase, as macOS writes them")
        let notched = CGRect(x: 0, y: 950, width: 1512, height: 32)
        suite.expect(Review.visibility(of: "com.apple.menuextra.sound",
                                       items: [("com.apple.menuextra.sound", CGRect(x: 1312, y: 949, width: 26, height: 33)),
                                               ("com.apple.menuextra.clock", nil)],
                                       menuBars: [notched],
                                       notches: [CGRect(x: 663.5, y: 950, width: 185, height: 32)]) == .showing,
                     "an item a point taller than the menu bar is showing")

        for (version, pane) in [(14, "Control Center"), (15, "Control Center"), (26, "Menu Bar"), (27, "Menu Bar")] {
            let page = Review.SettingsPage(majorVersion: version)
            var opened: URL?
            let failure = page.open { opened = $0; return false }
            suite.expect(opened?.absoluteString == "x-apple.systempreferences:com.apple.ControlCenter-Settings.extension", "macOS \(version) opens the page by the identifier it kept")
            suite.expect(failure == "Open System Settings › \(pane).", "failure gives the matching manual path")
            suite.expect(page.open { _ in true } == nil, "successful open clears fallback")
        }
    }
}
