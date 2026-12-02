// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

#if BENTO_DEVELOPMENT
import AppKit
import SwiftUI

/// Dev-only: `BentoDeveloper --launcher-bench` times opening the launcher and
/// typing in it, from the search to the drawn frame, and prints JSON. Its
/// window is invisible and never takes the keyboard, so it can run while
/// someone uses the Mac. Build with BENTO_DEV_OPTIMIZE=1. Main-thread CPU time
/// is the steadier number on a busy Mac. Wall time also counts waiting for
/// other apps. Opening covers Home's preparation and frame, not the window
/// itself: `LauncherDevHook` times that. The terminal's permissions apply,
/// so with Accessibility allowed there it reads other apps as the app does.
enum LauncherBench {
    static let flag = "--launcher-bench"

    private static let queries = ["safari", "system settings", "google chrome", "screen recording", "battery",
                                  "keep awake", "100 usd to eur", "how do magnets work", "dark mode", "12*7+3"]

    private struct Samples {
        var wall: [Double] = []
        var cpu: [Double] = []

        mutating func measure(_ work: () -> Void) {
            let wallStart = CACurrentMediaTime()
            let cpuStart = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            work()
            cpu.append(Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - cpuStart) / 1_000_000)
            wall.append((CACurrentMediaTime() - wallStart) * 1000)
        }

        var report: [String: Any] {
            func describe(_ values: [Double]) -> [Double] {
                var ring = LauncherSampleRing(capacity: max(values.count, 1))
                values.forEach { ring.append($0) }
                let summary = ring.summary
                return [summary.median, summary.p95, summary.max].map { ($0 * 10).rounded() / 10 }
            }
            return ["count": wall.count, "wall_ms_median_p95_max": describe(wall),
                    "cpu_ms_median_p95_max": describe(cpu)]
        }
    }

    @MainActor
    static func runAndExit() -> Never {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let service = CommandBarService.shared
        // The first opening also starts every background read. The pause lets
        // a profiler attach before it.
        settle(1)
        var first = Samples()
        first.measure { service.openForBench() }
        settle(4)

        let host = NSHostingController(rootView: CommandBarView(presentation: .window))
        host.sizingOptions = .preferredContentSize
        let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: CommandBarView.width, height: 380),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = host
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.orderFrontRegardless()
        func draw() {
            // SwiftUI applies its changes as the main loop goes round.
            RunLoop.main.run(mode: .default, before: .distantPast)
            host.view.layoutSubtreeIfNeeded()
            window.setContentSize(host.view.fittingSize)
            window.displayIfNeeded()
            CATransaction.flush()
        }
        draw()
        settle(1)

        var open = Samples(), home = Samples(), firstKey = Samples(), keys = Samples()
        for round in 0..<3 {
            for query in queries {
                service.query = ""
                open.measure { service.openForBench() }
                home.measure(draw)
                settle(0.4)
                for length in 1...query.count {
                    let text = String(query.prefix(length))
                    let key = { service.query = text; draw() }
                    // The first round also loads icons. Later ones are what
                    // typing feels like from then on.
                    if length == 1 { firstKey.measure(key) } else if round > 0 { keys.measure(key) } else { key() }
                    settle(0.02)
                }
            }
        }
        let report: [String: Any] = [
            "accessibility": AXIsProcessTrusted(), "rows": service.rows.count,
            "first_opening": first.report, "opening": open.report, "home_frame": home.report,
            "first_key": firstKey.report, "later_keys": keys.report,
        ]
        if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]),
           let text = String(data: data, encoding: .utf8) { print(text) }
        exit(EXIT_SUCCESS)
    }

    private static func settle(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }
}
#endif
