// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

struct RecentCaptureStrings {
    let title = "Recent captures"
    let empty = "Take a screenshot or save a recording to find it here."
    let screenshot = "Screenshot"
    let recording = "Recording"
    let restore = "Restore"
    let open = "Open"
    let remove = "Remove from history"
    let clear = "Clear history"
    // Bento: screenshot-names
    let showInFinder = "Show in Finder"
    let search = "Search names and text in recent captures"
    let clearSearch = "Clear search"
    let noMatch = "No recent capture has these words."
}

extension FeatureStrings {
    static func recentCaptures(_ language: AppLanguage) -> RecentCaptureStrings { .enUS }
}

extension RecentCaptureStrings {
    static let enUS = RecentCaptureStrings()
}
