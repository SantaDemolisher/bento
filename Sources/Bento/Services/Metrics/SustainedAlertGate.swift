// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Decides when a reading over its limit deserves a notification.
///
/// A single sample proves nothing: a short burst can push the hottest core
/// sensor or the CPU load past the limit and be gone again before the panel
/// is even open. The alert waits for the reading to hold across separate
/// samples, one gate per metric.
struct SustainedAlertGate {
    /// How long the reading has to hold.
    static let sustainedSeconds: TimeInterval = 12

    private var heldSince: TimeInterval?
    private var lastReadingAt: TimeInterval?

    /// `readAt` is when the metric was actually read.
    mutating func shouldAlert(reading: Double?,
                              threshold: Double,
                              readAt: TimeInterval?) -> Bool {
        guard let reading, let readAt, reading >= threshold else {
            reset()
            return false
        }
        guard readAt != lastReadingAt else { return false }
        lastReadingAt = readAt
        guard let since = heldSince else {
            heldSince = readAt
            return false
        }
        return readAt - since >= Self.sustainedSeconds
    }

    mutating func reset() {
        heldSince = nil
        lastReadingAt = nil
    }
}
