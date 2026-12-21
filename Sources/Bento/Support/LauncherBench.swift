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
        var instructions: [Double] = []

        mutating func measure(_ work: () -> Void) {
            let wallStart = CACurrentMediaTime()
            let before = LauncherBench.instructionCount()
            let cpuStart = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            work()
            cpu.append(Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - cpuStart) / 1_000_000)
            wall.append((CACurrentMediaTime() - wallStart) * 1000)
            instructions.append((LauncherBench.instructionCount() - before) / 1_000_000)
        }

        mutating func add(_ other: Samples) {
            wall += other.wall
            cpu += other.cpu
            instructions += other.instructions
        }

        var report: [String: Any] {
            func describe(_ values: [Double]) -> [Double] {
                var ring = LauncherSampleRing(capacity: max(values.count, 1))
                values.forEach { ring.append($0) }
                let summary = ring.summary
                return [summary.median, summary.p95, summary.max].map { ($0 * 10).rounded() / 10 }
            }
            return ["count": wall.count, "wall_ms_median_p95_max": describe(wall),
                    "cpu_ms_median_p95_max": describe(cpu),
                    "million_instructions_median_p95_max": describe(instructions)]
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
        // `--launcher-bench ask <file>` prints what each line of the file
        // would list, to compare wordings between two builds.
        if let index = CommandLine.arguments.firstIndex(of: "ask"), CommandLine.arguments.indices.contains(index + 1) {
            answer(CommandLine.arguments[index + 1], service)
        }

        let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: CommandBarView.width, height: 380),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = CommandBarPanelContent.host(presentation: .window) { [weak window] height in
            window?.setContentSize(NSSize(width: CommandBarView.width, height: height))
        }
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.orderFrontRegardless()
        func draw() {
            // SwiftUI applies its changes as the main loop goes round.
            RunLoop.main.run(mode: .default, before: .distantPast)
            window.displayIfNeeded()
            CATransaction.flush()
        }
        draw()
        settle(1)

        // `--launcher-bench typing` only types, for a profiler.
        if CommandLine.arguments.contains("typing") {
            service.openForBench()
            for _ in 0..<12 {
                for query in queries {
                    for length in 1...query.count {
                        service.query = String(query.prefix(length))
                        draw()
                        settle(0.004)
                    }
                }
            }
            exit(EXIT_SUCCESS)
        }

        // `--launcher-bench parts` splits a later key into its steps.
        if CommandLine.arguments.contains("parts") {
            service.openForBench()
            var search = Samples(), layout = Samples(), display = Samples(), commit = Samples(), after = Samples()
            for round in 0..<3 {
                for query in queries {
                    for length in 1...query.count {
                        let text = String(query.prefix(length))
                        var parts = (Samples(), Samples(), Samples(), Samples(), Samples())
                        parts.0.measure { service.query = text }
                        parts.1.measure { RunLoop.main.run(mode: .default, before: .distantPast) }
                        parts.2.measure { window.displayIfNeeded() }
                        parts.3.measure { CATransaction.flush() }
                        parts.4.measure { settle(0.02) }
                        if round > 0, length > 1 {
                            search.add(parts.0); layout.add(parts.1); display.add(parts.2); commit.add(parts.3)
                            after.add(parts.4)
                        }
                    }
                }
            }
            for (name, part) in [("search", search), ("layout", layout), ("display", display), ("commit", commit), ("after", after)] {
                print(name, part.report)
            }
            exit(EXIT_SUCCESS)
        }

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

    @MainActor
    private static func answer(_ path: String, _ service: CommandBarService) -> Never {
        let lines = ((try? String(contentsOfFile: path, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
        for line in lines {
            let started = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            service.query = line
            let cost = Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - started) / 1_000_000
            let rows = service.rows.prefix(4).map { "\($0.title) [\($0.id.prefix(34))]" }
            print(String(format: "%.1f ms  ", locale: Locale(identifier: "en_US_POSIX"), cost) + line + "  →  " + rows.joined(separator: " | "))
        }
        exit(EXIT_SUCCESS)
    }

    /// Work done by the whole process. It barely moves with the Mac's load.
    fileprivate static func instructionCount() -> Double {
        var usage = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &usage) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) }
        }
        return result == 0 ? Double(usage.ri_instructions) : 0
    }

    private static func settle(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }
}
#endif
