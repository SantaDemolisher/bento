// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

/// Shown instead of refusing a combination macOS uses; the row decides what accepting does.
struct SystemShortcutTakeOverOffer: View {
    let shortcut: GlobalShortcut
    let onAccept: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(String(format: L10n.s.shortcutTakeOverOffer, shortcut.displayString))
                .font(.caption)
            HStack {
                Spacer()
                Button("Don’t take over", action: onDismiss)
                Button("Take over while Bento runs", action: onAccept)
            }
            Text("macOS gets the key back whenever Bento is not running or this feature is off.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
