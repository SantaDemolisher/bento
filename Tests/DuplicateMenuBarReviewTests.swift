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
        suite.expect(Review.showInOnboarding(firstRunMode: true, hasOnboarded: false, eligible: icons), "first setup gets the card")
        suite.expect(!Review.showInOnboarding(firstRunMode: false, hasOnboarded: false, eligible: icons), "tour replay never gets the card")
        suite.expect(!Review.showInOnboarding(firstRunMode: true, hasOnboarded: true, eligible: icons), "existing setup never gets the card")
        suite.expect(!Review.showInOnboarding(firstRunMode: true, hasOnboarded: false, eligible: []), "nothing to offer hides the card")

        var review = Review(eligible: icons)
        suite.expect(review.rows == icons && review.cannotCheck, "without accessibility, list only unverified replacements")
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
            func check(_ items: [(String?, CGRect?)]) -> Review.Visibility {
                Review.visibility(of: id, items: items, menuBars: [bar], notches: [notch])
            }
            suite.expect(check([(id, frame)]) == .showing, "\(icon.title) requires an exact, visible match")
            suite.expect(check([(id + "Other", frame)]) == .absent, "identifier substrings do not match")
            suite.expect(check([(id, frame), (id, frame)]) == .unknown, "non-unique match cannot be confirmed")
            suite.expect(check([(nil, frame)]) == .unknown, "unreadable identity prevents an absence claim")
            suite.expect(check([]) == .absent, "a missing icon is absent")
            suite.expect(check([(id, nil)]) == .unknown, "an unreadable position is unknown")
            suite.expect(check([(id, .zero)]) == .unknown, "empty frames are unknown")
            suite.expect(check([(id, frame.offsetBy(dx: -10, dy: 0))]) == .absent, "notch overlap hides the icon")
            suite.expect(check([(id, frame.offsetBy(dx: 440, dy: 0))]) == .absent, "partly off screen is not confirmed")
            suite.expect(check([(id, frame.offsetBy(dx: 0, dy: 40))]) == .absent, "an on-screen item outside the menu bar does not count")
        }

        for (version, pane) in [(14, "Control Center"), (15, "Control Center"), (26, "Menu Bar"), (27, "Menu Bar")] {
            let page = Review.SettingsPage(majorVersion: version)
            var opened: URL?
            let failure = page.open { opened = $0; return false }
            let identifier = pane.replacingOccurrences(of: " ", with: "")
            suite.expect(opened?.absoluteString == "x-apple.systempreferences:com.apple.\(identifier)-Settings.extension", "macOS \(version) opens the proper pane")
            suite.expect(failure == "Open System Settings › \(pane).", "failure gives the matching manual path")
            suite.expect(page.open { _ in true } == nil, "successful open clears fallback")
        }
    }
}
