// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import EventKit

/// Which events the Today tab, the island's calendar and the launcher's schedule list.
enum CalendarEventVisibility {
    static func isShown(status: EKEventStatus, answer: EKParticipantStatus?) -> Bool {
        status != .canceled && answer != .declined
    }
}

extension EKEvent {
    /// Neither canceled nor declined by the person.
    var isShownInBento: Bool {
        CalendarEventVisibility.isShown(status: status, answer: attendees?.first(where: \.isCurrentUser)?.participantStatus)
    }
}
