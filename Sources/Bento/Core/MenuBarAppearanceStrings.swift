// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

struct MenuBarAppearanceStrings {
    let label = "Usage display"
    let values = "Values"
    let bars = "Bars"
    let caption = "Bars apply to CPU, GPU, memory and disk usage. Other readings stay numeric."
    let customize = "Bar colors and limits"
    let normalColor = "Normal color"
    let mediumColor = "Medium color"
    let highColor = "High color"
    let mediumFrom = "Medium from"
    let highFrom = "High from"
}

extension FeatureStrings {
    static func menuBarAppearance(_ language: AppLanguage) -> MenuBarAppearanceStrings { .enUS }
}

extension MenuBarAppearanceStrings {
    static let enUS = MenuBarAppearanceStrings()
}
