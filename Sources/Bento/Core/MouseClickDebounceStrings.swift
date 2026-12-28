// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

struct MouseClickDebounceStrings {
    let title = "Extra click filter"
    let caption = "Ignores rapid extra clicks from worn mouse buttons without slowing normal clicks."
    let moreOptions = "More options"
    let windowLabel = "Filter window"
    let windowCaption = "A repeated click inside this interval is treated as an accidental duplicate."
}

extension FeatureStrings {
    static func mouseClickDebounce(_ language: AppLanguage) -> MouseClickDebounceStrings { .enUS }
}

extension MouseClickDebounceStrings {
    static let enUS = MouseClickDebounceStrings()
}
