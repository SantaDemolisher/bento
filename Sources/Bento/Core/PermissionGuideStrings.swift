// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Strings for the floating permission guide: the little card that walks the
/// person through System Settings and notices the grant by itself.
struct PermissionGuideStrings {
    let title = "One step left"
    let waiting = "Waiting for the permission…"
    let granted = "Permission granted!"
    /// Shown once the wait has gone on a while: the usual cause is an entry
    /// left by an earlier copy of the app, which macOS shows as on but no
    /// longer honours.
    let staleHint = "Already on in that list? That entry belongs to an earlier copy of the app. Start over to replace it."
    let startOver = "Start over"
    let relaunch = "Relaunch to apply"
}
