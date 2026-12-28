// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

struct RecorderExportFormatStrings {
    let format = "Export format"
    let video = "Video"
    let gifSize = "GIF size"
    let customSize = "Custom size"
    let frameRate = "Frame rate"
}

extension FeatureStrings {
    static func recorderExportFormat(_ language: AppLanguage) -> RecorderExportFormatStrings {
        switch language {
        case .enUS:
            return RecorderExportFormatStrings()
        }
    }
}
