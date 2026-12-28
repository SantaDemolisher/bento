// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

struct ClipboardIgnoredAppsStrings {
    let listTitle = "Apps to skip"
    let addButton = "Add an app…"
    let removeButton = "Remove"
    let caption = "Nothing you copy in these apps is saved to the history."
}

extension FeatureStrings {
    static func clipboardIgnoredApps(_ language: AppLanguage) -> ClipboardIgnoredAppsStrings { .enUS }
}

extension ClipboardIgnoredAppsStrings {
    static let enUS = ClipboardIgnoredAppsStrings()
}
