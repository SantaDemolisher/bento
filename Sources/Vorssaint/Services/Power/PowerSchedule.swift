// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

enum ScheduledActionKind: Int, Codable, CaseIterable, Identifiable {
    case setChargeLimit = 0
    case topUp = 1
    case pauseCharging = 2
    case discharge = 3
    case calibrate = 4
    case enableLowPowerMode = 5
    case disableLowPowerMode = 6
    /// Bento: ends a pause, top-up or discharge. Without it a scheduled
    /// pause held the battery where it was until someone unplugged.
    case resumeChargeLimit = 7
    var id: Int { rawValue }
    var label: String {
        switch self {
        case .setChargeLimit: return "Set charge limit"
        case .topUp: return "Top up to 100%"
        case .pauseCharging: return "Pause charging"
        case .discharge: return "Discharge to limit"
        case .calibrate: return "Run calibration"
        case .enableLowPowerMode: return "Enable Low Power Mode"
        case .disableLowPowerMode: return "Disable Low Power Mode"
        case .resumeChargeLimit: return "Resume charge limit"
        }
    }
}

enum ScheduleRepeat: Int, Codable, CaseIterable, Identifiable {
    case once = 0, daily = 1, weekdays = 2, weekly = 3, biweekly = 4, monthly = 5, yearly = 6
    var id: Int { rawValue }
    var label: String {
        switch self {
        case .once: return "Don't repeat"
        case .daily: return "Daily"
        case .weekdays: return "Every weekday"
        case .weekly: return "Weekly"
        case .biweekly: return "Every 2 weeks"
        case .monthly: return "Monthly"
        case .yearly: return "Yearly"
        }
    }
}

struct ScheduledTask: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var action: ScheduledActionKind
    var limitValue: Int = 100          // for setChargeLimit
    var fireDate: Date
    var repeatRule: ScheduleRepeat
    var enabled = true

    static func due(in tasks: [Self], at now: Date) -> [(task: Self, latest: Date, next: Date?)] {
        tasks.filter { $0.enabled && $0.fireDate <= now }.map { task in
            let dates = ScheduleMath.occurrences(from: task.fireDate, rule: task.repeatRule.rawValue, through: now)
            return (task: task, latest: dates.latest, next: dates.next)
        }.sorted { $0.latest < $1.latest }
    }

    static var templates: [ScheduledTask] {
        let cal = Calendar.current
        func next(weekday: Int, hour: Int) -> Date {
            var comp = DateComponents()
            comp.weekday = weekday
            comp.hour = hour
            comp.minute = 0
            return cal.nextDate(after: Date(), matching: comp, matchingPolicy: .nextTime) ?? Date()
        }
        return [
            ScheduledTask(name: "Monday Morning Top-Up", action: .topUp,
                          fireDate: next(weekday: 2, hour: 5), repeatRule: .weekly),
            ScheduledTask(name: "Weekend Full Charge", action: .topUp,
                          fireDate: next(weekday: 7, hour: 7), repeatRule: .weekly),
            ScheduledTask(name: "Biweekly Calibration", action: .calibrate,
                          fireDate: next(weekday: 4, hour: 9), repeatRule: .biweekly),
            ScheduledTask(name: "Monthly Calibration", action: .calibrate,
                          fireDate: next(weekday: 4, hour: 9), repeatRule: .monthly),
        ]
    }
}

struct ScheduleLogEntry: Codable, Identifiable {
    var id = UUID()
    var date: Date
    var taskName: String
    var outcome: String
}

/// Bento: scheduled charging tasks the Mac slept through still run when it
/// wakes, within half a day.
enum ScheduleCatchUp {
    static let chargingWindow: TimeInterval = 12 * 3600

    static func isChargingTask(_ action: ScheduledActionKind) -> Bool {
        [.topUp, .calibrate, .setChargeLimit, .resumeChargeLimit].contains(action)
    }
}
