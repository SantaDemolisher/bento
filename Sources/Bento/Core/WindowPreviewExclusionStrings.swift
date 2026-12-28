// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

struct WindowPreviewExclusionStrings {
    let sectionTitle = "Window thumbnails"
    let listTitle = "Pause in these apps"
    let addButton = "Add an app…"
    let removeButton = "Remove"
    let caption = "Window thumbnails stop while one of these apps is in front."
}

extension FeatureStrings {
    static func windowPreviewExclusions(_ language: AppLanguage) -> WindowPreviewExclusionStrings { .enUS }
}

extension WindowPreviewExclusionStrings {
    static let enUS = WindowPreviewExclusionStrings()
}
