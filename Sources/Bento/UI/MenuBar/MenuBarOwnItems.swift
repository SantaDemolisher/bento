// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import SwiftUI

/// Settings › Menu Bar: everything Bento itself keeps in the bar, each with a way out.
struct MenuBarOwnItemsSection: View {
    @ObservedObject private var pins = MenuBarPins.shared
    @ObservedObject private var routines = HomeRoutineService.shared
    @AppStorage(DefaultsKey.menuBarHideIconWithMetrics) private var hidesIcon = false
    /// Every live item, for the names of the other apps.
    let items: [MenuBarItemInfo]

    var body: some View {
        let shown = pins.pinned
        let readings = shown.contains { if case .metric = $0 { return true }; return false }
        Section {
            row("Bento's icon") {
                Image(nsImage: BlackHoleGlyph.image(active: false) ?? NSImage())
                    .resizable().scaledToFit().foregroundStyle(.primary)
            } trailing: {
                Text("Hide while readings show").foregroundStyle(.secondary).accessibilityHidden(true)
                Toggle("Hide while readings show", isOn: $hidesIcon)
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
                    .disabled(!readings)
            }
            ForEach(shown, id: \.id) { pin in
                removable(pins.title(pin), symbol: pins.symbol(pin)) { pins.set(pin, pinned: false) }
            }
            ForEach(routines.routines.filter { $0.menuBar == true && !$0.steps.isEmpty }) { routine in
                removable(routine.title, symbol: routine.symbolName) { routines.setMenuBar(false, for: routine.id) }
            }
        } header: {
            Text("Bento in your menu bar")
        } footer: {
            if !otherApps.isEmpty {
                Text("Other apps with icons there: \(otherApps.formatted(.list(type: .and).locale(Locale(identifier: "en")))).")
            }
        }
    }

    private var otherApps: [String] {
        Set(items.filter { !$0.isBento && !$0.isSystemModule && $0.pid != nil && !$0.owner.hasPrefix("com.apple.") }
            .map(\.name)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private func removable(_ title: String, symbol: String, remove: @escaping () -> Void) -> some View {
        row(title) { Image(systemName: symbol) } trailing: {
            Button("Remove", action: remove)
                .controlSize(.small)
                .accessibilityLabel("Remove \(title) from the menu bar")
        }
    }

    private func row(_ title: String, @ViewBuilder icon: () -> some View,
                     @ViewBuilder trailing: () -> some View) -> some View {
        HStack(spacing: 8) {
            icon().frame(width: 20, height: 16).foregroundStyle(.secondary).accessibilityHidden(true)
            Text(title).lineLimit(1)
            Spacer()
            trailing()
        }
    }
}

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
