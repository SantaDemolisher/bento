// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation
import QuartzCore

/// Latency of the launcher, kept in memory only. Every keystroke ranks the
/// whole pool on the main thread, so the time that pass takes is the number
/// that decides whether typing feels instant; opening is measured from the
/// shortcut to the first committed frame. Nothing here is written anywhere
/// unless a Developer build is asked for a report.
final class LauncherMetrics {
    static let shared = LauncherMetrics()

    struct Summary: Equatable {
        let count: Int
        let median: Double
        let p95: Double
        let max: Double

        static let empty = Summary(count: 0, median: 0, p95: 0, max: 0)
    }

    /// Milliseconds the ranking pass took for a changed query.
    private(set) var keystrokeRanking = LauncherSampleRing(capacity: 400)
    /// Milliseconds from a changed query to the frame that shows it.
    private(set) var keystrokeToFrame = LauncherSampleRing(capacity: 400)
    /// Milliseconds from the shortcut to the panel being ordered in.
    private(set) var openToOrdered = LauncherSampleRing(capacity: 100)
    /// Milliseconds from the shortcut to the first committed frame.
    private(set) var openToFirstFrame = LauncherSampleRing(capacity: 100)
    /// Milliseconds from the shortcut to the frame with Home's rows in it.
    private(set) var openToHome = LauncherSampleRing(capacity: 100)
    /// How many rows the last ranking pass considered.
    private(set) var lastPoolSize = 0

    static func now() -> CFTimeInterval { CACurrentMediaTime() }

    func recordRanking(since start: CFTimeInterval, poolSize: Int) {
        keystrokeRanking.append((Self.now() - start) * 1000)
        lastPoolSize = poolSize
    }

    func recordKeystrokeFrame(since start: CFTimeInterval) {
        keystrokeToFrame.append((Self.now() - start) * 1000)
    }

    func recordOpen(ordered: CFTimeInterval, start: CFTimeInterval) {
        openToOrdered.append((ordered - start) * 1000)
    }

    func recordOpenFrame(since start: CFTimeInterval) {
        openToFirstFrame.append((Self.now() - start) * 1000)
    }

    func recordOpenHome(since start: CFTimeInterval) {
        openToHome.append((Self.now() - start) * 1000)
    }

    func reset() {
        keystrokeRanking = LauncherSampleRing(capacity: 400)
        keystrokeToFrame = LauncherSampleRing(capacity: 400)
        openToOrdered = LauncherSampleRing(capacity: 100)
        openToFirstFrame = LauncherSampleRing(capacity: 100)
        openToHome = LauncherSampleRing(capacity: 100)
    }

    /// Runs `body` once, right after Core Animation committed the frame the
    /// current main-loop turn produced: the honest "it is on screen now".
    static func afterNextCommit(_ body: @escaping () -> Void) {
        var fired = false
        let observer = CFRunLoopObserverCreateWithHandler(
            kCFAllocatorDefault, CFRunLoopActivity.beforeWaiting.rawValue, false,
            // After Core Animation's own commit observer (order 2,000,000).
            Int.max - 1
        ) { observer, _ in
            guard !fired else { return }
            fired = true
            CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes)
            body()
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }

    func report() -> [String: Any] {
        func describe(_ ring: LauncherSampleRing) -> [String: Any] {
            let summary = ring.summary
            return ["count": summary.count,
                    "median_ms": Self.round(summary.median),
                    "p95_ms": Self.round(summary.p95),
                    "max_ms": Self.round(summary.max)]
        }
        return [
            "keystroke_ranking": describe(keystrokeRanking),
            "keystroke_to_frame": describe(keystrokeToFrame),
            "open_to_ordered": describe(openToOrdered),
            "open_to_first_frame": describe(openToFirstFrame),
            "open_to_home_frame": describe(openToHome),
            "last_pool_size": lastPoolSize,
        ]
    }

    private static func round(_ value: Double) -> Double {
        (value * 100).rounded() / 100
    }
}

/// A fixed number of the latest samples. Pure, so the percentiles are pinned
/// by tests.
struct LauncherSampleRing: Equatable {
    let capacity: Int
    private(set) var samples: [Double] = []
    private var next = 0

    init(capacity: Int) {
        self.capacity = max(1, capacity)
    }

    mutating func append(_ value: Double) {
        guard value.isFinite else { return }
        if samples.count < capacity {
            samples.append(value)
        } else {
            samples[next] = value
        }
        next = (next + 1) % capacity
    }

    var summary: LauncherMetrics.Summary {
        guard !samples.isEmpty else { return .empty }
        let sorted = samples.sorted()
        func percentile(_ p: Double) -> Double {
            let rank = Int((p * Double(sorted.count - 1)).rounded())
            return sorted[min(max(rank, 0), sorted.count - 1)]
        }
        return LauncherMetrics.Summary(count: sorted.count,
                                       median: percentile(0.5),
                                       p95: percentile(0.95),
                                       max: sorted.last ?? 0)
    }
}
