// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

struct AppearanceStrings {
    let label = "Appearance"
    let system = "System"
    let light = "Light"
    let dark = "Dark"
    let liquidGlass = "Liquid Glass"
}

extension FeatureStrings {
    static func appearance(_ language: AppLanguage) -> AppearanceStrings { .enUS }
}

extension AppearanceStrings {
    static let enUS = AppearanceStrings()
}
