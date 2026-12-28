// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

struct FinderRenameFeatureStrings {
    let pageTitle = "Finder shortcuts"
    let hubTitle = "Rename shortcut"
    let hubDescription = "Rename the selected file or folder with a shortcut you choose."
    let enableLabel = "Use a shortcut to rename"
    let caption = "The shortcut only acts in Finder and leaves text fields alone. F2 works as a regular key; on keyboards where it controls brightness, use Fn-F2 or choose another shortcut."
    let shortcutLabel = "Rename"
}

extension FeatureStrings {
    static func finderRename(_ language: AppLanguage) -> FinderRenameFeatureStrings { .enUS }
}

extension FinderRenameFeatureStrings {
    static let enUS = FinderRenameFeatureStrings()
}
