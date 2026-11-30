// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

enum FocusUsageKind: String, Codable, Hashable {
    case app, website
}

struct FocusUsageKey: Codable, Hashable {
    let kind: FocusUsageKind
    let target: String
}

struct FocusUsage: Codable, Equatable {
    var seconds: TimeInterval = 0
    var opens = 0
    var name: String
}

struct FocusCompletedSession: Codable, Equatable, Identifiable {
    var id = UUID()
    let startedAt: Date
    let seconds: TimeInterval
    let completed: Bool
    let pomodoro: Bool
}

struct FocusHistory: Codable, Equatable {
    private(set) var days: [String: [FocusUsageKey: FocusUsage]] = [:]
    private(set) var sessions: [FocusCompletedSession] = []

    // Reports keep their local dates when travelling or changing region.
    static func dayKey(_ date: Date, calendar: Calendar = .autoupdatingCurrent) -> String {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let day = gregorian.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", day.year ?? 0, day.month ?? 0, day.day ?? 0)
    }

    mutating func recordOpen(_ key: FocusUsageKey, name: String, at date: Date,
                             calendar: Calendar = .autoupdatingCurrent) {
        days[Self.dayKey(date, calendar: calendar), default: [:]][key, default: FocusUsage(name: name)].opens += 1
    }

    mutating func recordTime(_ key: FocusUsageKey, name: String, from start: Date, to end: Date,
                             calendar: Calendar = .autoupdatingCurrent) {
        var cursor = start
        while cursor < end, let day = calendar.dateInterval(of: .day, for: cursor) {
            let stop = min(day.end, end)
            guard stop > cursor else { break }
            days[Self.dayKey(cursor, calendar: calendar), default: [:]][key, default: FocusUsage(name: name)]
                .seconds += stop.timeIntervalSince(cursor)
            cursor = stop
        }
    }

    mutating func recordSession(_ session: FocusCompletedSession) {
        sessions.append(session)
    }

    mutating func prune(days retention: Int, at date: Date, calendar: Calendar = .autoupdatingCurrent) {
        guard let cutoff = calendar.date(byAdding: .day, value: 1 - max(1, retention),
                                         to: calendar.startOfDay(for: date)) else { return }
        let first = Self.dayKey(cutoff, calendar: calendar)
        days = days.filter { $0.key >= first }
        sessions.removeAll { $0.startedAt < cutoff }
    }

    mutating func clearUsage() {
        days = [:]
    }
}

struct FocusUsageLedger {
    struct Visit: Equatable {
        let key: FocusUsageKey
        let name: String
        var since: Date
    }

    private(set) var app: Visit?
    private(set) var website: Visit?

    mutating func update(_ kind: FocusUsageKind, target: String?, name: String = "", at now: Date,
                         countOpen: Bool, history: inout FocusHistory) {
        let previous = kind == .app ? app : website
        guard previous?.key.target != target else { return }
        Self.close(previous, at: now, history: &history)
        let next = target.map { Visit(key: FocusUsageKey(kind: kind, target: $0), name: name, since: now) }
        if let next, countOpen { history.recordOpen(next.key, name: next.name, at: now) }
        if kind == .app { app = next } else { website = next }
    }

    mutating func checkpoint(at now: Date, history: inout FocusHistory) {
        Self.close(app, at: now, history: &history)
        Self.close(website, at: now, history: &history)
        app?.since = now
        website?.since = now
    }

    func snapshot(at now: Date, history: FocusHistory) -> FocusHistory {
        var result = history
        Self.close(app, at: now, history: &result)
        Self.close(website, at: now, history: &result)
        return result
    }

    private static func close(_ visit: Visit?, at now: Date, history: inout FocusHistory) {
        guard let visit else { return }
        history.recordTime(visit.key, name: visit.name, from: visit.since, to: now)
    }
}

/// Counts time between activity transitions. The host passes the last active
/// date when the display sleeps, the session locks, or input has been idle.
struct FocusEyeBreakClock {
    private var accumulated: TimeInterval = 0
    private var activeSince: Date?

    func elapsed(at now: Date) -> TimeInterval {
        accumulated + (activeSince.map { max(0, now.timeIntervalSince($0)) } ?? 0)
    }

    mutating func resume(at now: Date) {
        if activeSince == nil { activeSince = now }
    }

    mutating func pause(at now: Date) {
        accumulated = elapsed(at: now)
        activeSince = nil
    }

    mutating func snooze(for seconds: TimeInterval, interval: TimeInterval) {
        accumulated = max(0, interval - seconds)
        activeSince = nil
    }
}

/// The helper compiles FocusRules.swift. Keeping this out of it means a change
/// here doesn't make everyone update the helper.
extension FocusConfiguration {
    func dailyLimitReached(for bundleID: String, trackedSeconds: @autoclosure () -> TimeInterval) -> Bool {
        guard tracksApps, let limit = dailyLimitMinutes[bundleID] else { return false }
        return trackedSeconds() >= Double(limit) * 60
    }
}
