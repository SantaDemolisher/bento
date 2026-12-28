// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

struct DiskExclusionStrings {
    let listTitle = "Excluded drives"
    let addButton = "Add drive…"
    let otherDrive = "Other drive name…"
    let removeButton = "Remove"
    let customPlaceholder = "Drive or volume name"
    let caption = "Drives in this list are never unmounted when using Eject all disks."
}

extension FeatureStrings {
    static func diskExclusions(_ language: AppLanguage) -> DiskExclusionStrings { .enUS }
}

extension DiskExclusionStrings {
    static let enUS = DiskExclusionStrings()
}
