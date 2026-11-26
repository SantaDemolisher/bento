// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI

final class FocusPausePanel: NSObject, NSWindowDelegate {
    static let shared = FocusPausePanel()
    private var window: NSPanel?

    func present(_ interruption: FocusInterruption, allow: @escaping () -> Void, dismiss: @escaping () -> Void) {
        close()
        let host = NSHostingController(rootView: FocusPauseView(interruption: interruption, allow: allow, dismiss: dismiss))
        let panel = OverlayPanel(contentRect: NSRect(x: 0, y: 0, width: 405, height: 255),
                                 styleMask: [.titled, .closable, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = "Mindful Pause"
        panel.contentViewController = host
        panel.isReleasedWhenClosed = false
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.center()
        panel.delegate = self
        window = panel
        onClose = dismiss
        panel.makeKeyAndOrderFront(nil)
    }

    private var onClose: (() -> Void)?

    func close() {
        window?.delegate = nil
        window?.orderOut(nil)
        window = nil
        onClose = nil
    }

    func windowWillClose(_ notification: Notification) {
        let dismiss = onClose
        window = nil
        onClose = nil
        dismiss?()
    }
}

struct FocusPauseView: View {
    let interruption: FocusInterruption
    let allow: () -> Void
    let dismiss: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
            let time = ContinuousClock.now.duration(to: interruption.readyAt).components
            let remaining = max(0, Double(time.seconds) + Double(time.attoseconds) / 1e18)
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .center, spacing: 12) {
                    Image(systemName: "hand.raised")
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(.indigo)
                        .frame(width: 46, height: 46)
                        .background(.indigo.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(interruption.name).font(.title3.bold()).lineLimit(1)
                        Text(interruption.countedUsage
                             ? "Opens today: \(interruption.opens)"
                             : "Blocked attempts today: \(interruption.opens)")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                if !interruption.preview.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("One thing").font(.caption.weight(.semibold)).foregroundStyle(.indigo)
                        Text(interruption.preview).font(.body).lineLimit(2)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 9))
                }
                Spacer(minLength: 4)
                ProgressView(value: 1 - min(1, remaining / Double(interruption.pauseSeconds)))
                    .tint(.indigo).accessibilityLabel("Pause progress")
                HStack {
                    Button("Go Back", action: dismiss).keyboardShortcut(.cancelAction)
                    Spacer()
                    Button(remaining > 0 ? "Wait \(Int(ceil(remaining))) s" : "Allow \(interruption.accessMinutes) min",
                           action: allow)
                        .buttonStyle(.borderedProminent)
                        .tint(.indigo)
                        .disabled(remaining > 0)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}
