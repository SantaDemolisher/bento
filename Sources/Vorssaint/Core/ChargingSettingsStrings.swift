// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

struct ChargingSettingsStrings {
    let charging: String
    let manageCharging: String
    let powerSources: String
    let schedule: String

    static func localized(_ language: AppLanguage) -> Self {
        let locale = Locale(identifier: language.rawValue)
        return Self(
            charging: String(localized: "Charging", locale: locale),
            manageCharging: String(localized: "Manage charging with Bento", locale: locale),
            powerSources: String(localized: "Power sources", locale: locale),
            schedule: String(localized: "Schedule", locale: locale))
    }
}
