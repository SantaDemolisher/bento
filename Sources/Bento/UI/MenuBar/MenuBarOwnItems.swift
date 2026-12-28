// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import SwiftUI

/// Under "Hide the menu bar icon": which readings still keep Bento in the bar.
struct MenuBarReadingsKeepItemRow: View {
    @ObservedObject private var pins = MenuBarPins.shared
    var defaults = UserDefaults.standard

    var body: some View {
        let readings = MenuBarMetric.keepingItem(in: defaults)
        if !readings.isEmpty {
            HStack(spacing: 8) {
                Text(Self.message(readings.map { $0.title(L10n.shared.s) }))
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button(readings.count == 1 ? "Remove It" : "Remove Them") {
                    for reading in readings { pins.set(.metric(reading.rawValue), pinned: false) }
                }
                .controlSize(.small)
            }
            .padding(.leading, settingsRowTextInset)
        }
    }

    static func message(_ names: [String]) -> String {
        names.formatted(.list(type: .and).locale(Locale(identifier: "en")))
            + (names.count == 1 ? " is" : " are") + " keeping Bento in the menu bar."
    }
}
