// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

struct RecorderExportFormatStrings {
    let format: String
    let video: String
    let gifSize: String
    let customSize: String
    let frameRate: String
}

extension FeatureStrings {
    static func recorderExportFormat(_ language: AppLanguage) -> RecorderExportFormatStrings {
        switch language {
        case .enUS:
            return RecorderExportFormatStrings(
                format: "Export format",
                video: "Video",
                gifSize: "GIF size",
                customSize: "Custom size",
                frameRate: "Frame rate")
        }
    }
}
