// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// Bento: refine — panel overview, labeled navigation, the Wi-Fi menu bar
/// metric, and settings routing from outside the window.
enum RefineTests {
    static func run(_ suite: TestSuite) {
        settingsRouting(suite)
    }

    private static func settingsRouting(_ suite: TestSuite) {
        let router = SettingsRouter()
        router.request(FeatureSettingsDestination(.monitor))
        let before = router.requestID
        router.page = .setup
        suite.expect(router.page == .setup && router.requestID != before,
                     "a plain page assignment is a route the open window reacts to")
        suite.expect(router.isSidebarEcho(of: FeatureSettingsDestination(.monitor)),
                     "right after an outside route, the list re-reporting the old row is an echo")
        suite.expect(!router.isSidebarEcho(of: FeatureSettingsDestination(.setup)),
                     "the row of the page just routed to is never an echo")
        suite.expect(!router.isSidebarEcho(of: FeatureSettingsDestination(.monitor), now: Date().addingTimeInterval(2)),
                     "a click a moment later is a real pick")
        router.requestFromSidebar(FeatureSettingsDestination(.general), sidebarFeature: nil)
        suite.expect(router.page == .general && !router.isSidebarEcho(of: FeatureSettingsDestination(.monitor)),
                     "after the sidebar routes, the next click is never mistaken for an echo")
        let unchanged = router.requestID
        router.page = .general
        suite.expect(router.requestID == unchanged, "assigning the current page does not re-route")
        router.request(FeatureSettingsDestination(.setup))
        router.goBack()
        suite.expect(router.page == .general, "history still walks back across a launcher route")
    }
}
