// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import SwiftUI

struct SoundInputMeterControl: View {
    let uid: String?
    let muted: Bool
    @StateObject private var meter = SoundInputMeter()

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 7) {
                Text("Input level")
                    .foregroundStyle(.secondary)
                ProgressView(value: meter.level)
                    .progressViewStyle(.linear)
                    .accessibilityLabel("Microphone input level")
                    .opacity(meter.state == .measuring ? 1 : 0.35)
                Button(active ? "Stop" : "Measure") {
                    if active { meter.stop() }
                    else if let uid { meter.start(uid: uid) }
                }
                .disabled(uid == nil || muted)
                .accessibilityLabel(active ? "Stop measuring microphone" : "Measure microphone input level")
            }
            if meter.state == .denied {
                Button("Microphone Privacy Settings…") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Microphone") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
            if meter.state == .unavailable {
                Text("This device’s input level is unavailable.").foregroundStyle(.secondary)
            }
        }
        .font(.system(size: 10.5))
        .controlSize(.small)
        .onDisappear(perform: meter.stop)
        .onChange(of: uid) { _, _ in meter.stop() }
        .onChange(of: muted) { _, muted in if muted { meter.stop() } }
    }

    private var active: Bool { meter.state == .measuring || meter.state == .starting }
}
