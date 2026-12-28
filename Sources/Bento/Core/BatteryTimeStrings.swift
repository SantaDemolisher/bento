// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

struct BatteryTimeFeatureStrings {
    let title = "Battery time remaining"
    let systemEstimate = "System estimate"
    let calculating = "Calculating…"
}

extension FeatureStrings {
    static func batteryTime(_ language: AppLanguage) -> BatteryTimeFeatureStrings { .enUS }
}

extension BatteryTimeFeatureStrings {
    static let enUS = BatteryTimeFeatureStrings()
}
