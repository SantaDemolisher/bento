// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

enum FocusDomain {
    /// Settings accept a hostname or a pasted web URL. The helper accepts only
    /// the canonical hostname that this function returns, never URL syntax.
    static func normalize(_ input: String) -> String? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let url = URL(string: text.contains("://") ? text : "https://" + text)
        guard let url, ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              url.user == nil, url.password == nil,
              let host = url.host(percentEncoded: false)?.lowercased() else { return nil }
        let domain = host.hasSuffix(".") ? String(host.dropLast()) : host
        return isCanonical(domain) ? domain : nil
    }

    static func isCanonical(_ domain: String) -> Bool {
        let labels = domain.split(separator: ".", omittingEmptySubsequences: false)
        guard domain.utf8.count <= 253, labels.count >= 2, let last = labels.last,
              last.utf8.contains(where: { (97...122).contains($0) }),
              !["local", "localhost"].contains(last) else { return false }
        return labels.allSatisfy { label in
            (1...63).contains(label.utf8.count) && label.first != "-" && label.last != "-"
                && label.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }
        }
    }

    static func matches(_ host: String, domain: String, includeSubdomains: Bool) -> Bool {
        host == domain || (includeSubdomains && host.hasSuffix("." + domain))
    }
}

enum FocusRuleAction: String, Codable, CaseIterable, Identifiable {
    case pause, hide, quit, redirect

    var id: Self { self }

    var label: String {
        switch self {
        case .pause: return "Mindful pause"
        case .hide: return "Hide app"
        case .quit: return "Request app quit"
        case .redirect: return "Redirect tab"
        }
    }
}

struct FocusRule: Codable, Identifiable, Equatable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case website, app
        var id: Self { self }
    }

    var id = UUID()
    var kind: Kind
    var target: String
    var name: String
    var action: FocusRuleAction = .pause
    var enabled = true
    var includesSubdomains = false

    var displayName: String { name.isEmpty ? target : name }

    func matches(bundleID: String?, host: String?) -> Bool {
        switch kind {
        case .app: return bundleID == target
        case .website:
            return host.map { FocusDomain.matches($0, domain: target,
                                                  includeSubdomains: includesSubdomains) } ?? false
        }
    }

    var isValid: Bool {
        switch kind {
        case .app: return !target.isEmpty && action != .redirect
        case .website: return FocusDomain.isCanonical(target) && [.pause, .redirect].contains(action)
        }
    }
}

struct FocusSchedule: Codable, Identifiable, Equatable {
    var id = UUID()
    var weekdays: Set<Int> = [2, 3, 4, 5, 6] // Calendar weekday numbering, independent of locale.
    var startMinute = 9 * 60
    var endMinute = 15 * 60
    var ruleIDs: Set<UUID> = []

    var isValid: Bool {
        !weekdays.isEmpty && weekdays.allSatisfy { (1...7).contains($0) }
            && (0..<1440).contains(startMinute) && (0..<1440).contains(endMinute)
            && startMinute != endMinute
    }

    func contains(_ now: Date, calendar: Calendar) -> Bool {
        guard isValid else { return false }
        let parts = calendar.dateComponents([.hour, .minute, .weekday], from: now)
        guard let hour = parts.hour, let minute = parts.minute, let weekday = parts.weekday else { return false }
        let current = hour * 60 + minute
        if startMinute < endMinute {
            return weekdays.contains(weekday) && current >= startMinute && current < endMinute
        }
        return (current >= startMinute && weekdays.contains(weekday))
            || (current < endMinute && weekdays.contains((weekday + 5) % 7 + 1))
    }

    func nextBoundary(after now: Date, calendar: Calendar) -> Date? {
        guard isValid else { return nil }
        let next = weekdays.flatMap { weekday in
            [
                DateComponents(hour: startMinute / 60, minute: startMinute % 60, weekday: weekday),
                DateComponents(hour: endMinute / 60, minute: endMinute % 60,
                               weekday: endMinute < startMinute ? weekday % 7 + 1 : weekday)
            ].flatMap { components in
                [Calendar.RepeatedTimePolicy.first, .last].compactMap { occurrence in
                    calendar.nextDate(after: now, matching: components, matchingPolicy: .nextTime,
                                      repeatedTimePolicy: occurrence)
                }
            }
        }.min()
        // A clock rollback can cross a wall-clock boundary even though the
        // clock never reaches the configured end minute.
        if let transition = calendar.timeZone.nextDaylightSavingTimeTransition(after: now),
           let next, transition < next,
           contains(transition.addingTimeInterval(-1), calendar: calendar) != contains(transition, calendar: calendar) {
            return transition
        }
        return next
    }
}

struct FocusConfiguration: Codable, Equatable {
    var rules: [FocusRule] = []
    var allowedDomains: [String] = []
    var schedules: [FocusSchedule] = []
    var dailyLimitMinutes: [String: Int] = [:]
    var pauseSeconds = 10
    var accessMinutes = 5
    var retentionDays = 30
    var intention = ""
    var focusMinutes = 25
    var flipDNDOn = ""
    var flipDNDOff = ""
    var blocksDuringSessions = true
    var tracksApps = false
    var tracksWebsites = false
    var showsAgenda = false
    var eyeBreakMinutes: Int?
    var eyeBreakSeconds: Int?
    var strictEyeBreaks: Bool?

    static func decode(_ encoded: String?) -> Self {
        guard let encoded, let data = encoded.data(using: .utf8),
              var value = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        value.rules = Array(value.rules.filter(\.isValid).prefix(128))
        var seen = Set<UUID>()
        value.rules = value.rules.filter { seen.insert($0.id).inserted }
        value.allowedDomains = Array(value.allowedDomains.filter(FocusDomain.isCanonical).prefix(128))
        value.schedules = Array(value.schedules.filter(\.isValid).prefix(64))
        seen = []
        value.schedules = value.schedules.filter { seen.insert($0.id).inserted }
        value.dailyLimitMinutes = value.dailyLimitMinutes.filter { (1...1440).contains($0.value) }
        value.pauseSeconds = min(120, max(3, value.pauseSeconds))
        value.accessMinutes = min(60, max(1, value.accessMinutes))
        value.retentionDays = min(365, max(1, value.retentionDays))
        value.focusMinutes = min(180, max(1, value.focusMinutes))
        value.eyeBreakMinutes = value.eyeBreakMinutes.map { min(60, max(5, $0)) }
        value.eyeBreakSeconds = value.eyeBreakSeconds.map { min(120, max(10, $0)) }
        value.intention = String(value.intention.prefix(180))
        return value
    }

    func encode() -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(self)).flatMap { String(data: $0, encoding: .utf8) }
    }

    func isAllowed(_ host: String) -> Bool {
        allowedDomains.contains { FocusDomain.matches(host, domain: $0, includeSubdomains: true) }
    }

    func dailyLimitReached(for bundleID: String, trackedSeconds: @autoclosure () -> TimeInterval) -> Bool {
        guard tracksApps, let limit = dailyLimitMinutes[bundleID] else { return false }
        return trackedSeconds() >= Double(limit) * 60
    }

    func activeRules(at now: Date, calendar: Calendar = .autoupdatingCurrent, session: Bool) -> [FocusRule] {
        let scheduled = schedules.filter { $0.contains(now, calendar: calendar) }
            .reduce(into: Set<UUID>()) { $0.formUnion($1.ruleIDs) }
        return rules.filter { $0.enabled && ((session && blocksDuringSessions) || scheduled.contains($0.id)) }
    }

    /// A protected site may depend on its parent domain for sign-in or redirects.
    var hardDomains: [String] {
        Set(rules.filter { rule in
            rule.enabled && rule.kind == .website && !isAllowed(rule.target)
                && !allowedDomains.contains {
                    FocusDomain.matches($0, domain: rule.target, includeSubdomains: true)
                }
        }.map(\.target)).sorted()
    }
}
