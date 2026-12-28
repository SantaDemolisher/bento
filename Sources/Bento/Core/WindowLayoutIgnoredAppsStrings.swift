// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

struct WindowLayoutIgnoredAppsStrings {
    let sectionTitle = "Ignore apps"
    let listTitle = "Pause in these apps"
    let addButton = "Add an app…"
    let removeButton = "Remove"
    let caption = "Window Layout does not use mouse or keyboard input while one of these apps is focused."
}

extension FeatureStrings {
    static func windowLayoutIgnoredApps(_ language: AppLanguage) -> WindowLayoutIgnoredAppsStrings { .enUS }
}

extension WindowLayoutIgnoredAppsStrings {
    static let enUS = WindowLayoutIgnoredAppsStrings()
}
