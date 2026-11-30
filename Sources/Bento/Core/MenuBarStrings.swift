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
        clockTitle: "Clock & Today",
        clockHubDescription: "A custom menu bar clock with a month calendar, agenda with join buttons, world clocks and weather.",
        pageTitle: "Menu Bar",
        todayTitle: "Today",
        todayPanelDescription: "Date, calendar, agenda, world clocks and weather"
    )
}
