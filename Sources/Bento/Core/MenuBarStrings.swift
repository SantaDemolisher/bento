// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// ws/menubar strings. English only by design (see AGENTS.md): every
/// language gets the English text.
struct MenuBarFeatureStrings {
    let managerTitle = "Menu Bar Manager"
    let managerHubDescription = "Hide menu bar icons behind a chevron, keep items under the notch reachable and search every item."
    let managerHubDescriptionWithoutHiding = "Search and open every menu bar icon, change their spacing, and jump to macOS’s own list to remove them."
    let clockTitle = "Clock, Today & Weather"
    let clockHubDescription = "A custom menu bar clock with a month calendar, agenda with join buttons and world clocks, and the weather as its own menu bar item and tab."
    let pageTitle = "Menu Bar"
    let todayTitle = "Today"
    let todayPanelDescription = "Date, calendar, agenda and world clocks"
    let weatherTitle = "Weather"
    let weatherPanelDescription = "Current conditions, the next hours and the days ahead"
}

extension MenuBarFeatureStrings {
    /// macOS 27 took away the chevron, so there it isn't promised.
    func managerDescription(canHide: Bool = MenuBarHidingSupport.isSupported()) -> String {
        canHide ? managerHubDescription : managerHubDescriptionWithoutHiding
    }
}

extension FeatureStrings {
    static func menuBar(_ language: AppLanguage) -> MenuBarFeatureStrings {
        .english
    }
}

extension MenuBarFeatureStrings {
    static let english = MenuBarFeatureStrings()
}
