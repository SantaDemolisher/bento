// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Phases of a full calibration cycle.
enum CalibrationPhase: Int, Codable, Sendable, CaseIterable {
    case idle = 0
    case chargingToFull = 1
    case holdingAtFull = 2
    case dischargingToLow = 3
    case waitingAtLow = 4
    case rechargingToFull = 5
    case returningToLimit = 6

    var label: String {
        switch self {
        case .idle: return "Idle"
        case .chargingToFull: return "Charging to 100%"
        case .holdingAtFull: return "Holding at 100%"
        case .dischargingToLow: return "Discharging"
        case .waitingAtLow: return "Resting at low charge"
        case .rechargingToFull: return "Recharging to 100%"
        case .returningToLimit: return "Returning to limit"
        }
    }
}

struct CalibrationInput: Sendable {
    var phase: CalibrationPhase
    /// Raw hardware state of charge; calibration never uses the smoothed value.
    var percent: Int
    var externalConnected: Bool
    var dischargeTo: Int
    var restoreLimit: Int
    /// True once the current phase's timer has elapsed.
    var deadlinePassed: Bool
    var canDischarge: Bool
    var canHoldAtLow: Bool
    /// The battery reports itself full and has stopped taking current. Raw
    /// state of charge routinely tops out at 99, so waiting for a literal 100
    /// would leave the cycle stuck at "charging to 100%" forever.
    var fullyCharged: Bool

    init(phase: CalibrationPhase, percent: Int, externalConnected: Bool = true,
                dischargeTo: Int = 10, restoreLimit: Int = 80,
                deadlinePassed: Bool = false, canDischarge: Bool = true,
                fullyCharged: Bool = false, canHoldAtLow: Bool = true) {
        self.phase = phase
        self.percent = percent
        self.externalConnected = externalConnected
        self.dischargeTo = dischargeTo
        self.restoreLimit = restoreLimit
        self.deadlinePassed = deadlinePassed
        self.canDischarge = canDischarge
        self.fullyCharged = fullyCharged
        self.canHoldAtLow = canHoldAtLow
    }

    /// What "topped up" means in practice.
    var isFull: Bool { percent >= 100 || (fullyCharged && percent >= 95) }
}

struct CalibrationDecision: Equatable, Sendable {
    var nextPhase: CalibrationPhase
    var inhibitCharging: Bool
    var discharge: Bool
    var ceiling: Int
    /// Set when entering a phase that waits on a timer.
    var startsHoldTimer = false
    var startsRestTimer = false
    var aborted = false
    var completed = false
}

/// The calibration cycle: charge to full → hold → drain low → rest → recharge
/// → restore the user's limit. Pure, so the whole multi-hour cycle is testable.
enum CalibrationMachine {
    static func step(_ input: CalibrationInput) -> CalibrationDecision {
        // Losing the adapter aborts at any phase; we can't finish on battery.
        guard input.externalConnected || input.phase == .idle else {
            return CalibrationDecision(
                nextPhase: .idle, inhibitCharging: false, discharge: false,
                ceiling: input.restoreLimit, aborted: true)
        }

        switch input.phase {
        case .idle:
            return CalibrationDecision(
                nextPhase: .idle, inhibitCharging: false, discharge: false,
                ceiling: input.restoreLimit)

        case .chargingToFull:
            if input.isFull {
                return CalibrationDecision(
                    nextPhase: .holdingAtFull, inhibitCharging: false, discharge: false,
                    ceiling: 100, startsHoldTimer: true)
            }
            return CalibrationDecision(
                nextPhase: .chargingToFull, inhibitCharging: false, discharge: false,
                ceiling: 100)

        case .holdingAtFull:
            if input.deadlinePassed {
                return CalibrationDecision(
                    nextPhase: .dischargingToLow, inhibitCharging: true,
                    discharge: input.canDischarge, ceiling: input.dischargeTo)
            }
            return CalibrationDecision(
                nextPhase: .holdingAtFull, inhibitCharging: false, discharge: false,
                ceiling: 100)

        case .dischargingToLow:
            if input.percent <= input.dischargeTo {
                if !input.canHoldAtLow {
                    return CalibrationDecision(nextPhase: .rechargingToFull, inhibitCharging: false,
                                               discharge: false, ceiling: 100)
                }
                return CalibrationDecision(
                    nextPhase: .waitingAtLow, inhibitCharging: true, discharge: false,
                    ceiling: input.dischargeTo, startsRestTimer: true)
            }
            return CalibrationDecision(
                nextPhase: .dischargingToLow, inhibitCharging: true,
                discharge: input.canDischarge, ceiling: input.dischargeTo)

        case .waitingAtLow:
            if !input.canHoldAtLow || input.deadlinePassed {
                return CalibrationDecision(
                    nextPhase: .rechargingToFull, inhibitCharging: false, discharge: false,
                    ceiling: 100)
            }
            return CalibrationDecision(
                nextPhase: .waitingAtLow, inhibitCharging: true, discharge: false,
                ceiling: input.dischargeTo)

        case .rechargingToFull:
            if input.isFull {
                return CalibrationDecision(
                    nextPhase: .returningToLimit, inhibitCharging: true, discharge: false,
                    ceiling: input.restoreLimit)
            }
            return CalibrationDecision(
                nextPhase: .rechargingToFull, inhibitCharging: false, discharge: false,
                ceiling: 100)

        case .returningToLimit:
            if input.percent > input.restoreLimit && input.canDischarge {
                return CalibrationDecision(
                    nextPhase: .returningToLimit, inhibitCharging: true, discharge: true,
                    ceiling: input.restoreLimit)
            }
            return CalibrationDecision(
                nextPhase: .idle, inhibitCharging: input.percent >= input.restoreLimit,
                discharge: false, ceiling: input.restoreLimit, completed: true)
        }
    }
}
