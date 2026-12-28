// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

struct ShortcutSettingsStrings {
    let active = "Active"
    let inactive = "Inactive"
    let superKeyAlternativeFormat = "or %@"
}

extension FeatureStrings {
    static func shortcuts(_ language: AppLanguage) -> ShortcutSettingsStrings { .enUS }
}

extension ShortcutSettingsStrings {
    static let enUS = ShortcutSettingsStrings()
}
