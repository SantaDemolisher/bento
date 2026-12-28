// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Localized strings for the camera preview mirror.
struct CameraPreviewFeatureStrings {
    let pageTitle = "Camera preview"
    let hubDescription = "Opens a floating mirror with your camera"
    let panelCaption = "Check how you look before a call"
    let openButton = "Open preview"
    let cameraMenuLabel = "Camera"
    let deniedMessage = "Camera access for Bento is turned off in System Settings."
    let noCameraMessage = "No camera detected"
    let permName = "Camera"
    let permExplain = "Shows your camera only in the preview window, so you can check how you look before a call. Nothing is recorded or leaves your Mac."
}

extension FeatureStrings {
    static func cameraPreview(_ language: AppLanguage) -> CameraPreviewFeatureStrings { .enUS }
}

extension CameraPreviewFeatureStrings {
    static let enUS = CameraPreviewFeatureStrings()
}
