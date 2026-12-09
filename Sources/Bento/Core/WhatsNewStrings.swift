// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

struct WhatsNewStrings {
    let skipPreviewCheckbox: String
    let showPreviewToggle: String
}

extension FeatureStrings {
    static func whatsNew(_ language: AppLanguage) -> WhatsNewStrings {
        switch language {
        case .enUS:
            return WhatsNewStrings(
                skipPreviewCheckbox: "Don’t show what’s new before updating",
                showPreviewToggle: "Show what’s new before updating")
        }
    }
}
