// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

struct ClipboardRetentionStrings {
    let title = "Keep items for"
    let forever = "Forever"
    let oneDay = "1 day"
    let daysFormat = "%d days"
    let caption = "Older items are removed even below the limit. Pinned items are always kept."

    func label(days: Int) -> String {
        switch days {
        case 0: return forever
        case 1: return oneDay
        default: return String(format: daysFormat, days)
        }
    }
}

extension FeatureStrings {
    static func clipboardRetention(_ language: AppLanguage) -> ClipboardRetentionStrings { .enUS }
}

extension ClipboardRetentionStrings {
    static let enUS = ClipboardRetentionStrings()
}
