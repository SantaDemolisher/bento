// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// ws/menubar strings. English only by design (see AGENTS.md): every
/// language gets the English text.
struct MenuBarFeatureStrings {
    let managerTitle: String
    let managerHubDescription: String
    let clockTitle: String
    let clockHubDescription: String
    let pageTitle: String
    let todayTitle: String
    let todayPanelDescription: String
    let weatherTitle: String
    let weatherPanelDescription: String
}

extension FeatureStrings {
    static func menuBar(_ language: AppLanguage) -> MenuBarFeatureStrings {
        .english
    }
}

extension MenuBarFeatureStrings {
    static let english = MenuBarFeatureStrings(
        managerTitle: "Menu Bar Manager",
        managerHubDescription: "Hide menu bar icons behind a chevron, keep items under the notch reachable and search every item.",
        clockTitle: "Clock, Today & Weather",
        clockHubDescription: "A custom menu bar clock with a month calendar, agenda with join buttons and world clocks, and the weather as its own menu bar item and tab.",
        pageTitle: "Menu Bar",
        todayTitle: "Today",
        todayPanelDescription: "Date, calendar, agenda and world clocks",
        weatherTitle: "Weather",
        weatherPanelDescription: "Current conditions, the next hours and the days ahead"
    )
}
