// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

struct RecorderExportStrings {
    let speed = "Export speed"
    let custom = "Custom speed"
    let duration = "Export duration"
    let previewNote = "Applies to video and GIF. The editing preview stays at 1×; the original recording is unchanged."
}

extension FeatureStrings {
    static func recorderExport(_ language: AppLanguage) -> RecorderExportStrings {
        switch language {
        case .enUS:
            return RecorderExportStrings()
        }
    }
}
