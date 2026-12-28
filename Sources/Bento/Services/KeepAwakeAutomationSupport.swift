// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

enum KeepAwakeAutomationCondition: String, CaseIterable, Hashable {
    case externalDisplay
    case power
    case runningApps
    case agents // Bento: agents-awake
}

enum KeepAwakeAutomationAction: Equatable {
    case none
    case activate
    case deactivate
}

/// Lets a condition keep counting for a while after it stops holding: Power
/// after unplugging, agents after their last turn.
struct KeepAwakeGrace {
    private var lostAt: [KeepAwakeAutomationCondition: ContinuousClock.Instant] = [:]

    /// When each lost condition stops counting. One that did not hold in
    /// `previous` was never lost, so it cannot start a wait.
    mutating func deadlines(enabled: Set<KeepAwakeAutomationCondition>,
                            previous: Set<KeepAwakeAutomationCondition>,
                            matching: Set<KeepAwakeAutomationCondition>,
                            seconds: [KeepAwakeAutomationCondition: Int],
                            now: ContinuousClock.Instant = .now) -> [KeepAwakeAutomationCondition: ContinuousClock.Instant] {
        var deadlines: [KeepAwakeAutomationCondition: ContinuousClock.Instant] = [:]
        for (condition, delay) in seconds {
            guard enabled.contains(condition), !matching.contains(condition), delay > 0 else {
                lostAt[condition] = nil
                continue
            }
            if previous.contains(condition) { lostAt[condition] = now }
            guard let lost = lostAt[condition] else { continue }
            if now < lost + .seconds(delay) { deadlines[condition] = lost + .seconds(delay) } else { lostAt[condition] = nil }
        }
        return deadlines
    }
}

/// A session ended by hand or by heat while its rules still asked for one, so
/// they may not start it again until they have let go. Power, displays and apps
/// do when they no longer hold. Agents pause for every question, so work that
/// begins again counts only after the grace time.
struct KeepAwakeStop {
    let agents: Bool
    var idleSince: ContinuousClock.Instant?

    mutating func isOver(satisfied: Bool, withoutAgents: Bool, agentsGrace: Int, now: ContinuousClock.Instant = .now) -> Bool {
        guard agents else { return !satisfied }
        guard satisfied else {
            idleSince = idleSince ?? now
            return false
        }
        defer { idleSince = nil }
        return idleSince.map { withoutAgents || now - $0 >= .seconds(agentsGrace) } ?? false
    }
}

enum KeepAwakeAutomationSupport {
    private static let screenLockedKey = "CGSSessionScreenIsLocked"

    static func hasExternalDisplay(builtInFlags: [Bool]) -> Bool {
        builtInFlags.contains(false)
    }

    /// Both the published lid policy and live lid assertions must allow sleep.
    /// Docked on AC power (external display) is never forced to sleep; media
    /// idle assertions don't count, and missing facts never authorize sleep.
    static func lidSleepIsAllowed(systemAllowsSleep: Bool?, externalDisplayConnected: Bool?,
                                  connectedToPower: Bool?, assertions: [[String: Any]]?) -> Bool {
        guard systemAllowsSleep == true, let assertions,
              connectedToPower == false || externalDisplayConnected == false else { return false }
        return !assertions.contains { assertion in
            switch assertion["AssertType"] as? String {
            case "UserIsActive", "DisplayWake", "PreventSystemSleep", nil: break
            default: return false
            }
            let appliesToLid = assertion["AppliesOnLidClose"] as? Bool == true
                || assertion["ProcessingHotPlug"] as? Bool == true
            return appliesToLid && assertion["AssertLevel"] as? Int != 0
        }
    }

    static func isScreenLocked(sessionDictionary: [String: Any]?) -> Bool {
        guard let value = sessionDictionary?[screenLockedKey] else { return false }
        if let locked = value as? Bool { return locked }
        return (value as? NSNumber)?.boolValue ?? false
    }

    static func selectedAppsAreRunning(selectedBundleIDs: [String],
                                       runningBundleIDs: [String]) -> Bool {
        guard !selectedBundleIDs.isEmpty else { return false }
        let selected = Set(selectedBundleIDs)
        return runningBundleIDs.contains(where: selected.contains)
    }

    static func matchingConditions(externalDisplayEnabled: Bool,
                                   externalDisplayConnected: Bool,
                                   powerEnabled: Bool,
                                   connectedToPower: Bool,
                                   runningAppsEnabled: Bool,
                                   selectedAppsRunning: Bool,
                                   agentsWorking: Bool = false) -> Set<KeepAwakeAutomationCondition> {
        var matches = Set<KeepAwakeAutomationCondition>()
        if externalDisplayEnabled, externalDisplayConnected {
            matches.insert(.externalDisplay)
        }
        if powerEnabled, connectedToPower {
            matches.insert(.power)
        }
        if runningAppsEnabled, selectedAppsRunning {
            matches.insert(.runningApps)
        }
        if agentsWorking { matches.insert(.agents) }
        return matches
    }

    /// The conditions switched on, whether or not they hold now. An app rule
    /// with no apps chosen, or an agent rule with no agent to follow, doesn't
    /// count, or All could never be satisfied.
    static func enabledConditions(externalDisplayEnabled: Bool,
                                  powerEnabled: Bool,
                                  runningAppsEnabled: Bool,
                                  hasSelectedApps: Bool = true,
                                  agentsTracked: Bool = false) -> Set<KeepAwakeAutomationCondition> {
        var enabled = Set<KeepAwakeAutomationCondition>()
        if externalDisplayEnabled { enabled.insert(.externalDisplay) }
        if powerEnabled { enabled.insert(.power) }
        if runningAppsEnabled, hasSelectedApps { enabled.insert(.runningApps) }
        if agentsTracked { enabled.insert(.agents) }
        return enabled
    }

    /// Any (the default) needs one matching condition; All needs every enabled one.
    static func conditionsSatisfied(matching: Set<KeepAwakeAutomationCondition>,
                                    enabled: Set<KeepAwakeAutomationCondition>,
                                    requireAll: Bool) -> Bool {
        guard !matching.isEmpty else { return false }
        return requireAll ? matching == enabled : true
    }

    /// Maps the wall-clock time of `picked` onto the next occurrence after
    /// `now`, so a time already past today lands on tomorrow.
    static func resolvedUntilDate(picked: Date, now: Date, calendar: Calendar = .current) -> Date {
        let components = calendar.dateComponents([.hour, .minute], from: picked)
        return calendar.nextDate(after: now, matching: components, matchingPolicy: .nextTime) ?? picked
    }

    static func action(featureAvailable: Bool,
                       matchingConditions: Set<KeepAwakeAutomationCondition>,
                       enabledConditions: Set<KeepAwakeAutomationCondition> = [],
                       requireAll: Bool = false,
                       sessionActive: Bool,
                       automaticSessionActive: Bool) -> KeepAwakeAutomationAction {
        guard featureAvailable,
              conditionsSatisfied(matching: matchingConditions,
                                  enabled: enabledConditions,
                                  requireAll: requireAll) else {
            return automaticSessionActive ? .deactivate : .none
        }
        return sessionActive ? .none : .activate
    }
}
