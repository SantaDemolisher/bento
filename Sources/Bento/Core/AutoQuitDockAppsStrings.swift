// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

struct AutoQuitDockAppsStrings {
    let listTitle = "Menu bar apps to quit"
    let caption = "Menu bar apps stay open by default. Apps you select here can quit after their last window closes while they are in the Dock. Exceptions still keep them open."
    let addButton = "Add an app…"
    let removeButton = "Remove"
    let emptyNote = "No menu bar apps available to add."
}

extension FeatureStrings {
    static func autoQuitDockApps(_ language: AppLanguage) -> AutoQuitDockAppsStrings { .enUS }
}

extension AutoQuitDockAppsStrings {
    static let enUS = AutoQuitDockAppsStrings()
}
