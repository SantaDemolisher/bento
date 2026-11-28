// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// Decides which Do Not Disturb shortcut a Focus session may run, so a session
/// only ever undoes a Focus change it made itself.
///
/// macOS gives Bento no reliable way to read the current Focus (its store sits
/// behind Full Disk Access and a private format), so ownership is tracked
/// instead. The end shortcut runs only after this session ran the start
/// shortcut, and never once something else in Bento (a Home routine's Focus
/// step) has set the Focus: that Focus is left exactly as the other feature
/// set it, through pauses and breaks and when the session ends.
struct FocusDNDOwnership: Equatable {
    /// How long a Focus set elsewhere while no session runs keeps the next
    /// session's hands off Do Not Disturb. Long enough for an evening routine
    /// to cover the night, short enough that tomorrow's sessions work again.
    static let claimLifetime: TimeInterval = 8 * 3600

    /// The end shortcut owed for the start shortcut this session ran; empty
    /// when no end shortcut is configured, nil when nothing is owed.
    private(set) var owedEndShortcut: String?
    private(set) var claimedAt: Date?
    /// The claim overlaps the live session, so it holds until that session ends.
    private(set) var claimHeld = false

    func focusSetElsewhere(at now: Date) -> Bool {
        claimHeld || claimedAt.map { now.timeIntervalSince($0) < Self.claimLifetime } == true
    }

    /// The start shortcut to run as a session starts or resumes, or nil.
    mutating func begin(start: String, end: String, now: Date) -> String? {
        let start = start.trimmingCharacters(in: .whitespacesAndNewlines)
        guard owedEndShortcut == nil, !start.isEmpty else { return nil }
        if focusSetElsewhere(at: now) {
            claimHeld = true
            return nil
        }
        owedEndShortcut = end.trimmingCharacters(in: .whitespacesAndNewlines)
        return start
    }

    /// The end shortcut to run as a session pauses or goes on a break, or nil.
    mutating func release() -> String? {
        guard let owed = owedEndShortcut else { return nil }
        owedEndShortcut = nil
        return claimHeld || owed.isEmpty ? nil : owed
    }

    /// The end shortcut to run as the session ends for good, or nil. Claims
    /// that overlapped the session end with it.
    mutating func sessionEnded() -> String? {
        let owed = release()
        claimedAt = nil
        claimHeld = false
        return owed
    }

    /// Another Bento feature set the Focus. During a live session (running,
    /// paused or between Pomodoro phases) the claim lasts until it ends.
    mutating func noteFocusSetElsewhere(at now: Date, sessionLive: Bool) {
        claimedAt = now
        if sessionLive { claimHeld = true }
    }
}
