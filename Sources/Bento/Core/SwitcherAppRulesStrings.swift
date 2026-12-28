// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

struct SwitcherAppRulesStrings {
    let listTitle = "Rules by app"
    let addButton = "Add an app…"
    let removeButton = "Remove"
    let behaviorLabel = "Switcher behavior"
    let showWithoutWindows = "Show without windows"
    let windowsOnly = "Windows only"
    let hidden = "Never show"
    let caption = "Choose how each app appears. Apps without a rule use the choice above."
}

extension FeatureStrings {
    static func switcherAppRules(_ language: AppLanguage) -> SwitcherAppRulesStrings { .enUS }
}

extension SwitcherAppRulesStrings {
    static let enUS = SwitcherAppRulesStrings()
}
