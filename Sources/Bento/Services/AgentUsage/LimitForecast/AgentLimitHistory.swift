// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// Recent readings of each plan limit, one run per window and source, and the windows already
/// warned about. Percentages and times only: no account, project or model use.
struct AgentLimitHistory: Codable, Equatable {
    private struct Run: Codable, Equatable {
        let provider: AgentProvider
        let window: String
        /// When the window last counted from zero.
        let start: Date
        var resets: Date
        let length: TimeInterval
        var readings: [AgentLimitForecast.Reading]
    }

    private struct Warning: Codable, Equatable {
        let provider: AgentProvider
        let resets: Date
        let runsOut: Date
    }

    private var runs: [String: Run] = [:]
    private var warnings: [String: Warning] = [:]

    /// Two readings of one window place its reset within moments of each other.
    private static func same(_ one: Date, _ other: Date) -> Bool { abs(one.timeIntervalSince(other)) <= 120 }

    /// Only a reset the provider gave counts: the Claude app saves none, so Bento places those itself.
    private static func reset(of window: AgentLimitWindow, in limits: AgentLimits) -> (date: Date, length: TimeInterval)? {
        guard limits.source != .claudeApp, window.estimatedResetsAt == nil, let resets = window.resetsAt,
              resets > limits.observedAt, let minutes = window.minutes, minutes > 0 else { return nil }
        return (resets, TimeInterval(minutes) * 60)
    }

    private static func key(_ window: String, _ source: AgentLimits.Source) -> String {
        window + (source == .account ? ".account" : ".log")
    }

    /// Adds a reading. A window that renewed, was reset early or belongs to another account starts over.
    /// True when anything was added.
    mutating func note(_ limits: AgentLimits) -> Bool {
        var changed = false
        for window in limits.windows {
            guard let (resets, length) = Self.reset(of: window, in: limits) else { continue }
            let key = Self.key(window.id, limits.source)
            let reading = AgentLimitForecast.Reading(date: limits.observedAt, used: window.usedPercent)
            if let last = runs[key]?.readings.last, last.date >= reading.date { continue }
            var start = resets.addingTimeInterval(-length)
            if var run = runs[key], Self.same(run.resets, resets), let last = run.readings.last {
                // Sessions side by side report points out of step, as Codex logs a reply's figures only when it
                // ends: just a fall by half and ten points is a reset.
                if reading.used < last.used, reading.used > last.used / 2 || reading.used + 10 > last.used { continue }
                if reading.used >= last.used {
                    // Frequent readings share a place, so a run stays near three hundred.
                    if run.readings.count > 1,
                       last.date.timeIntervalSince(run.readings[run.readings.count - 2].date) < length / 300 {
                        run.readings.removeLast()
                    }
                    run.readings.append(reading)
                    run.resets = resets
                    runs[key] = run
                    changed = true
                    continue
                }
                start = reading.date
                warnings[window.id] = nil
            }
            changed = true
            runs[key] = Run(provider: limits.provider, window: window.id, start: start, resets: resets,
                            length: length, readings: [reading])
        }
        if changed {
            runs = runs.filter { $0.value.resets > limits.observedAt }
            warnings = warnings.filter { $0.value.resets > limits.observedAt }
        }
        return changed
    }

    /// Forgets an account that signed out.
    mutating func clear(_ provider: AgentProvider) {
        runs = runs.filter { $0.value.provider != provider }
        warnings = warnings.filter { $0.value.provider != provider }
    }

    mutating func keep(_ providers: Set<AgentProvider>) {
        AgentProvider.allCases.filter { !providers.contains($0) }.forEach { clear($0) }
    }

    /// What the current readings say, by window. Opening a page reads Codex another way for a moment, so
    /// the other source's run speaks while it agrees.
    func forecasts(_ limits: [AgentProvider: AgentLimits], now: Date) -> [String: AgentLimitForecast] {
        var result: [String: AgentLimitForecast] = [:]
        for reading in limits.values {
            for window in reading.windows {
                guard let (resets, _) = Self.reset(of: window, in: reading) else { continue }
                let own = runs[Self.key(window.id, reading.source)]
                let other = runs[Self.key(window.id, reading.source == .account ? .sessionLog : .account)]
                if let own, let other, Self.disagree(own, other) { continue }
                for run in [own, other].compactMap({ $0 }) {
                    guard Self.same(run.resets, resets), let last = run.readings.last,
                          abs(last.used - window.usedPercent) <= 3,
                          let forecast = AgentLimitForecast(run.readings, start: run.start, resets: run.resets,
                                                            length: run.length),
                          forecast.validUntil > now else { continue }
                    result[window.id] = forecast
                    break
                }
            }
        }
        return result
    }

    /// Whether two sources can't be reading the same window: use only ever rises.
    private static func disagree(_ one: Run, _ other: Run) -> Bool {
        func conflicts(_ run: Run, with latest: Run) -> Bool {
            guard let last = latest.readings.last, last.date >= run.start else { return false }
            // One that ended before the other began was only an older window, or an account signed out since.
            if !same(run.resets, latest.resets) {
                return latest.readings[0].date <= run.readings[run.readings.count - 1].date && run.readings[0].date <= last.date
            }
            let before = run.readings.last { $0.date <= last.date }, after = run.readings.first { $0.date >= last.date }
            return (before?.used ?? 0) > last.used + 2 || (after?.used ?? 100) + 2 < last.used
        }
        return conflicts(one, with: other) || conflicts(other, with: one)
    }

    /// Once per window, and again only when it would run out much sooner than was said.
    func shouldWarn(_ window: String, _ forecast: AgentLimitForecast) -> Bool {
        guard let runsOut = forecast.runsOut else { return false }
        guard let said = warnings[window], Self.same(said.resets, forecast.resets) else { return true }
        return said.runsOut.timeIntervalSince(runsOut) > forecast.length / 10
    }

    mutating func noteWarning(_ window: String, _ forecast: AgentLimitForecast, provider: AgentProvider) {
        guard let runsOut = forecast.runsOut else { return }
        warnings[window] = Warning(provider: provider, resets: forecast.resets, runsOut: runsOut)
    }

    // MARK: File

    /// Beside the saved usage history, and like it only a cache.
    private static var url: URL? {
        guard let bundleID = Bundle.main.bundleIdentifier else { return nil }
        return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appending(path: "\(bundleID)/AgentUsage/limit-readings.json", directoryHint: .notDirectory)
    }

    static func load(for providers: Set<AgentProvider>) -> Self {
        guard let url, let data = try? Data(contentsOf: url),
              var saved = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        saved.keep(providers)
        return saved
    }

    func save() {
        guard let url = Self.url, let data = try? JSONEncoder().encode(self) else { return }
        let folder = url.deletingLastPathComponent()
        if PrivateFileStore.createDirectory(at: folder, container: folder) { _ = PrivateFileStore.write(data, to: url) }
    }

    static func remove() {
        if let url { try? FileManager.default.removeItem(at: url) }
    }
}
