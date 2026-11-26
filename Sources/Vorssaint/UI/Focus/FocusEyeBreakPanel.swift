// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI

final class FocusEyeBreakPanel {
    private let panel: NSPanel

    init?(end: ContinuousClock.Instant, seconds: Int, strict: Bool,
          skip: @escaping () -> Void, snooze: @escaping () -> Void) {
        guard let screen = NSScreen.main else { return nil }
        let frame = screen.visibleFrame
        let width: CGFloat = 320
        let height: CGFloat = 196
        let rect = NSRect(x: frame.maxX - width - 20, y: frame.maxY - height - 20,
                          width: width, height: height)
        panel = OverlayPanel(contentRect: rect, styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        panel.title = "Eye break"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isReleasedWhenClosed = false
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.contentViewController = NSHostingController(rootView: FocusEyeBreakView(
            end: end, seconds: seconds, strict: strict, skip: skip, snooze: snooze
        ))
        panel.setFrame(rect, display: false)
        panel.orderFrontRegardless()
    }

    func close() { panel.close() }
}

struct FocusEyeBreakView: View {
    let end: ContinuousClock.Instant
    let seconds: Int
    let strict: Bool
    let skip: () -> Void
    let snooze: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Rest your eyes", systemImage: "eye")
                .font(.title3.weight(.semibold))
            Text("Look at something about 20 feet away.")
                .font(.subheadline).foregroundStyle(.secondary)
            TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                let remaining = ContinuousClock.now.duration(to: end).components
                let value = max(0, Double(remaining.seconds) + Double(remaining.attoseconds) / 1e18)
                ProgressView(value: 1 - min(1, value / Double(seconds))) {
                    Text("\(Int(ceil(value))) seconds remaining")
                        .monospacedDigit().font(.caption.weight(.medium))
                }
                .tint(.indigo)
            }
            if !strict {
                HStack {
                    Spacer()
                    Button("Skip", action: skip)
                    Button("Snooze 5 min", action: snooze)
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}
