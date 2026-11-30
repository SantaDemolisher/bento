// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

extension GlobalShortcutClaimant {
    /// The owner's name as the conflict line shows it, with device and row
    /// names read from their services.
    var title: String {
        title(L10n.shared.s,
              deviceName: { id in BluetoothPanelService.shared.devices.first { $0.id == id }?.name },
              rowTitle: { CommandBarService.shared.entryTitle(forStableKey: $0) })
    }
}

extension GlobalShortcutRole {
    /// The registry's answer as the conflict message every shortcut field
    /// shows, or nil when nothing else in Bento holds the combination.
    static func claimConflictMessage(for shortcut: GlobalShortcut,
                                     excluding excluded: GlobalShortcutClaimant?,
                                     includeInactive: Bool = true) -> String? {
        claimant(for: shortcut, excluding: excluded, includeInactive: includeInactive)
            .map { String(format: L10n.shared.s.shortcutConflictFormat, $0.title) }
    }
}
