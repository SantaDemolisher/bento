// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

struct WindowMaximizerExclusionStrings {
    let listTitle = "Keep full screen in these apps"
    let addButton = "Add an app…"
    let removeButton = "Remove"
    let caption = "The green button keeps its macOS behavior in these apps, so games, emulators and video players can still enter full screen."
}

extension FeatureStrings {
    static func windowMaximizerExclusions(_ language: AppLanguage) -> WindowMaximizerExclusionStrings { .enUS }
}

extension WindowMaximizerExclusionStrings {
    static let enUS = WindowMaximizerExclusionStrings()
}
