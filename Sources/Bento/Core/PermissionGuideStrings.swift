// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Strings for the floating permission guide: the little card that walks the
/// person through System Settings and notices the grant by itself. Same
/// contract as the other FeatureStrings structs: memberwise init in
/// declaration order, one static per language, all in this file.
struct PermissionGuideStrings {
    let title = "One step left"
    let stepOpen = "macOS opened System Settings on the right list."
    let stepToggle = "Turn Bento on in that list."
    let stepReturn = "Come back. This card notices by itself."
    let waiting = "Waiting for the permission…"
    let granted = "Permission granted!"
    let closeHelp = "Close"
    /// Shown once the wait has gone on a while: the usual cause is an entry
    /// left by an earlier copy of the app, which macOS shows as on but no
    /// longer honours.
    let staleHint = "Already on in that list? That entry belongs to an earlier copy of the app. Start over to replace it."
    let startOver = "Start over"
    let relaunch = "Relaunch to apply"
}

extension FeatureStrings {
    static func permissionGuide(_ language: AppLanguage) -> PermissionGuideStrings { .enUS }
}


extension PermissionGuideStrings {
    static let enUS = PermissionGuideStrings()
}
