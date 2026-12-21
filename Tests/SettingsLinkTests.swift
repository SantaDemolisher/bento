// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// Bento: settingslinks — every panel tab's Settings button opens that tab's
/// own settings. The tabs are the production enum, generated from source, so
/// a new tab cannot quietly fall back to General.
enum SettingsLinkTests {
    typealias Tab = MenuPanelSectionGateContract.PanelSectionID

    static func run(_ suite: TestSuite) {
        tabDestinations(suite)
        hostedTools(suite)
        routing(suite)
    }

    private static func tabDestinations(_ suite: TestSuite) {
        for tab in Tab.allCases {
            let destination = tab.settingsDestination
            suite.expect(destination != FeatureSettingsDestination(.general),
                         "the \(tab.rawValue) tab opens its own settings, not General")
            suite.expect(destination.hasValidSectionAnchor,
                         "the \(tab.rawValue) tab's section belongs to its page")
            // The tab is on screen whenever one of its gate features is
            // installed, so that alone has to keep its settings page.
            for feature in tab.featureGate {
                let only = tab.settingsDestination(isAvailable: { $0 == feature })
                suite.expect(FeatureVisibilitySupport.isPageVisible(only.page, isAvailable: { $0 == feature }),
                             "with only \(feature.rawValue) installed, the \(tab.rawValue) tab's settings page shows")
                // An anchor that belongs to another, uninstalled feature
                // would have no sidebar row and fall back to the page top.
                let anchorOwners = AppFeature.allCases.filter { $0.settingsDestination == only }
                suite.expect(only.sectionAnchor == nil || anchorOwners.isEmpty || anchorOwners.contains(feature),
                             "with only \(feature.rawValue) installed, the \(tab.rawValue) tab opens that feature's section")
            }
        }
        let expected: [(Tab, FeatureSettingsDestination)] = [
            (.keepAwake, FeatureSettingsDestination(.energy, sectionAnchor: .keepAwake)),
            (.brightness, FeatureSettingsDestination(.energy, sectionAnchor: .brightness)),
            (.home, FeatureSettingsDestination(.energy, sectionAnchor: .homeRoutines)),
            (.focus, FeatureSettingsDestination(.focus)),
            (.mixer, FeatureSettingsDestination(.general, sectionAnchor: .mixer)),
            (.wifi, FeatureSettingsDestination(.general, sectionAnchor: .wifiPanel)),
            (.bluetooth, FeatureSettingsDestination(.general, sectionAnchor: .bluetoothPanel)),
            (.system, FeatureSettingsDestination(.monitor)),
            (.network, FeatureSettingsDestination(.monitor)),
            (.disk, FeatureSettingsDestination(.monitor)),
            (.power, FeatureSettingsDestination(.monitor, sectionAnchor: .charging)),
            (.fanControl, FeatureSettingsDestination(.monitor, sectionAnchor: .fanControl)),
            (.toggles, FeatureSettingsDestination(.quickTools, sectionAnchor: .quickToggles)),
            (.wallpaper, FeatureSettingsDestination(.quickTools, sectionAnchor: .wallpaper)),
            (.utilities, FeatureSettingsDestination(.features)),
            (.controls, FeatureSettingsDestination(.features)),
            (.today, FeatureSettingsDestination(.menuBar, sectionAnchor: .menuBarToday)),
            (.weather, FeatureSettingsDestination(.menuBar, sectionAnchor: .menuBarWeather)),
            (.overview, FeatureSettingsDestination(.general, sectionAnchor: .panelConfiguration)),
        ]
        for (tab, destination) in expected {
            suite.expect(tab.settingsDestination == destination,
                         "the \(tab.rawValue) tab opens \(destination.page) \(destination.sectionAnchor?.rawValue ?? "")")
        }
        suite.expect(Set(expected.map(\.0)) == Set(Tab.allCases),
                     "every panel tab has a pinned Settings destination in this test")
    }

    private static func hostedTools(_ suite: TestSuite) {
        let cleaner = AppFeature.cleaner.settingsDestination
        suite.expect(Tab.settingsDestination(showing: .utilities, hosting: cleaner) == cleaner,
                     "a tool hosted in the panel opens its own page")
        suite.expect(Tab.settingsDestination(showing: .power) == Tab.power.settingsDestination,
                     "with nothing hosted, the tab's own settings open")
        suite.expect(Tab.settingsDestination(showing: .home, isAvailable: { $0 == .autoClicker })
                        == AppFeature.autoClicker.settingsDestination,
                     "a Home tab showing only the Auto Clicker opens the Auto Clicker's settings")
    }

    private static func routing(_ suite: TestSuite) {
        let router = SettingsRouter()
        router.request(FeatureSettingsDestination(.general, sectionAnchor: .mixer))
        let first = router.requestID
        router.request(FeatureSettingsDestination(.general, sectionAnchor: .mixer))
        suite.expect(router.requestID != first
                        && router.pendingDestinationRequest?.destination.sectionAnchor == .mixer,
                     "asking again for the page already showing re-lands on its section")
        router.request(FeatureSettingsDestination(.general))
        suite.expect(router.page == .general && router.destination.sectionAnchor == nil,
                     "General Settings from the panel leaves a General tool for the General page")
        router.request(FeatureSettingsDestination(.menuBar, sectionAnchor: .menuBarWeather))
        suite.expect(router.page == .menuBar && router.destination.sectionAnchor == .menuBarWeather,
                     "the weather placeholder lands on the Menu Bar page's weather section")
    }
}
