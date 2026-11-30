// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// The engine state, matching the states the automation surface exposes.
enum ChargeEngineState: String, Codable, Sendable {
    case charging = "Charging"
    case pause = "Pause"
    case sailing = "Sailing"
    case discharging = "Discharging"
    case topUp = "Topup"
    case heatProtect = "HeatProtect"
    case calibration = "Calibration"
    case intelMode = "IntelMode"
    case exit = "Exit"

    var label: String {
        switch self {
        case .charging: return "Charging"
        case .pause: return "Holding at limit"
        case .sailing: return "Sailing"
        case .discharging: return "Discharging"
        case .topUp: return "Topping up"
        case .heatProtect: return "Heat protection"
        case .calibration: return "Calibrating"
        case .intelMode: return "Intel mode"
        case .exit: return "Inactive"
        }
    }
}

/// Everything the charging decision depends on. Pure data, so the decision
/// itself can be exercised without hardware, XPC, or a run loop.
struct PolicyInput: Sendable {
    // Telemetry
    var percent: Int
    var temperature: Double?
    var externalConnected: Bool
    var fullyCharged = false

    // User configuration
    var limit: Int
    var topUpTarget: Int
    var automaticDischarge: Bool
    var sailingEnabled: Bool
    var sailingLevel: Int
    var heatProtectionEnabled: Bool
    var maxTemperature: Int

    // Manual overrides
    var topUpActive: Bool
    var pausedAtPercent: Int?
    var manualDischargeTarget: Int?

    // State carried between ticks
    var sailingActive: Bool
    var heatPaused: Bool

    // Hardware capability
    var canDischarge: Bool

    init(percent: Int, temperature: Double? = 25, externalConnected: Bool = true,
                limit: Int = 80, topUpTarget: Int = 100, automaticDischarge: Bool = false,
                sailingEnabled: Bool = false, sailingLevel: Int = 5,
                heatProtectionEnabled: Bool = false, maxTemperature: Int = 35,
                topUpActive: Bool = false, pausedAtPercent: Int? = nil,
                manualDischargeTarget: Int? = nil, sailingActive: Bool = false,
                heatPaused: Bool = false, canDischarge: Bool = true, fullyCharged: Bool = false) {
        self.percent = percent
        self.temperature = temperature
        self.externalConnected = externalConnected
        self.limit = limit
        self.topUpTarget = topUpTarget
        self.automaticDischarge = automaticDischarge
        self.sailingEnabled = sailingEnabled
        self.sailingLevel = sailingLevel
        self.heatProtectionEnabled = heatProtectionEnabled
        self.maxTemperature = maxTemperature
        self.topUpActive = topUpActive
        self.pausedAtPercent = pausedAtPercent
        self.manualDischargeTarget = manualDischargeTarget
        self.sailingActive = sailingActive
        self.heatPaused = heatPaused
        self.canDischarge = canDischarge
        self.fullyCharged = fullyCharged
    }
}

/// What the engine should do this tick.
struct PolicyDecision: Equatable, Sendable {
    var inhibitCharging: Bool
    var discharge: Bool
    /// The percentage the OS-native limiter should be pinned to. On the SMC
    /// backend this is advisory; `inhibitCharging` does the work.
    var ceiling: Int
    var state: ChargeEngineState
    var sailingActive: Bool
    var heatPaused: Bool
    /// Signals to the caller that a one-shot override has finished.
    var topUpFinished = false
    var dischargeFinished = false
    var heatProtectionEnded = false
    var heatProtectionBegan = false
}

/// The pure charging decision. Order of precedence, highest first:
/// heat protection → manual pause → top-up → manual discharge → limit policy.
enum ChargePolicy {
    /// Below this the battery always recharges, whatever sailing says.
    static let sailingHardFloor = 20
    /// Degrees of hysteresis before charging resumes after a heat pause.
    static let heatHysteresis = 2.0

    static func decide(_ input: PolicyInput) -> PolicyDecision {
        var sailing = input.sailingActive
        var heatPaused = input.heatPaused
        var heatBegan = false
        var heatEnded = false

        // 1. Heat protection outranks everything.
        if input.heatProtectionEnabled {
            if let temperature = input.temperature {
                let threshold = Double(input.maxTemperature)
                if heatPaused {
                    if temperature <= threshold - heatHysteresis {
                        heatPaused = false
                        heatEnded = true
                    }
                } else if temperature >= threshold {
                    heatPaused = true
                    heatBegan = true
                }
            }
            // With no reading we can neither trip nor release: an unknown
            // temperature must not be read as cold, and a pause already in
            // effect stays until a reading proves the battery cooled.
            if heatPaused {
                return PolicyDecision(
                    inhibitCharging: true, discharge: false,
                    ceiling: min(input.percent, input.limit),
                    state: .heatProtect, sailingActive: sailing, heatPaused: true,
                    heatProtectionBegan: heatBegan)
            }
        } else {
            heatPaused = false
        }

        // 2. Manual pause pins the battery where it is.
        if let pin = input.pausedAtPercent {
            return PolicyDecision(
                inhibitCharging: input.percent >= pin, discharge: false,
                ceiling: pin, state: .pause,
                sailingActive: false, heatPaused: false,
                heatProtectionEnded: heatEnded)
        }

        // 3. Top-up runs to its target, then reports completion.
        let full = input.percent >= 100 || (input.fullyCharged && input.percent >= 95)
        if input.topUpActive {
            if input.percent < input.topUpTarget && !full {
                return PolicyDecision(
                    inhibitCharging: false, discharge: false,
                    ceiling: input.topUpTarget, state: .topUp,
                    sailingActive: false, heatPaused: false,
                    heatProtectionEnded: heatEnded)
            }
            return PolicyDecision(
                inhibitCharging: true, discharge: false,
                ceiling: input.limit, state: .pause,
                sailingActive: false, heatPaused: false,
                topUpFinished: true, heatProtectionEnded: heatEnded)
        }

        // 4. Manual discharge to an explicit target (needs adapter + hardware).
        if let target = input.manualDischargeTarget {
            if input.percent > target && input.externalConnected && input.canDischarge {
                return PolicyDecision(
                    inhibitCharging: true, discharge: true,
                    ceiling: target, state: .discharging,
                    sailingActive: false, heatPaused: false,
                    heatProtectionEnded: heatEnded)
            }
            return PolicyDecision(
                inhibitCharging: input.percent >= input.limit, discharge: false,
                ceiling: input.limit, state: .pause,
                sailingActive: false, heatPaused: false,
                dischargeFinished: true, heatProtectionEnded: heatEnded)
        }

        // 5. Limit disabled → behave like a stock Mac.
        if input.limit >= 100 {
            return PolicyDecision(
                inhibitCharging: false, discharge: false, ceiling: 100,
                state: full ? .pause : .charging,
                sailingActive: false, heatPaused: false,
                heatProtectionEnded: heatEnded)
        }

        // 6. Normal limit policy.
        let resumeAt = max(input.limit - input.sailingLevel, sailingHardFloor)
        let canSail = input.sailingEnabled && resumeAt < input.limit
        if input.percent > input.limit {
            let shouldDrain = input.automaticDischarge && input.externalConnected && input.canDischarge
            return PolicyDecision(
                inhibitCharging: true, discharge: shouldDrain,
                ceiling: input.limit,
                state: shouldDrain ? .discharging : .pause,
                sailingActive: canSail, heatPaused: false,
                heatProtectionEnded: heatEnded)
        }

        if input.percent == input.limit {
            sailing = canSail
            return PolicyDecision(
                inhibitCharging: true, discharge: false, ceiling: input.limit,
                state: .pause, sailingActive: sailing, heatPaused: false,
                heatProtectionEnded: heatEnded)
        }

        // Below the limit: keep charging off while sailing down to the floor.
        if canSail && sailing && input.percent > resumeAt {
            return PolicyDecision(
                inhibitCharging: true, discharge: false, ceiling: resumeAt,
                state: .sailing, sailingActive: true, heatPaused: false,
                heatProtectionEnded: heatEnded)
        }

        return PolicyDecision(
            inhibitCharging: false, discharge: false, ceiling: input.limit,
            state: .charging, sailingActive: false, heatPaused: false,
            heatProtectionEnded: heatEnded)
    }
}

/// Repeat rules for scheduled tasks, and the date math behind them.
enum ScheduleMath {
    static func nextFireDate(after date: Date, rule: Int, reference: Date,
                                    calendar: Calendar = .current) -> Date? {
        occurrences(from: date, rule: rule, through: reference, calendar: calendar).next
    }

    /// Resolve the latest due occurrence and the following one together. A task
    /// stored several repeats ago can still have fallen due just before wake.
    static func occurrences(from date: Date, rule: Int, through reference: Date,
                            calendar: Calendar = .current) -> (latest: Date, next: Date?) {
        let unit: Calendar.Component
        let stride: Int
        switch rule {
        case 1, 2: (unit, stride) = (.day, 1)
        case 3, 4: (unit, stride) = (.day, rule == 3 ? 7 : 14)
        case 5: (unit, stride) = (.month, 1)
        case 6: (unit, stride) = (.year, 1)
        default: return (date, nil)
        }

        // Advance from each occurrence, just as an awake Mac would. A short
        // month or DST change can shift all the occurrences that follow it.
        var cursor = date
        var latest = date
        while let candidate = calendar.date(byAdding: unit, value: stride, to: cursor), candidate > cursor {
            cursor = candidate
            if rule == 2 && calendar.isDateInWeekend(candidate) { continue }
            if candidate > reference { return (latest, candidate) }
            latest = candidate
        }
        return (latest, nil)
    }
}

/// Bento: the charge limits each backend can hold. macOS's own limiter (the
/// native backend) accepts 80–100%; the SMC and Intel paths go down to 20%.
enum ChargeLimitRange {
    static func range(for backend: ChargeBackend?) -> ClosedRange<Int> {
        backend == .native ? 80...100 : 20...100
    }

    static func sailingBand(_ requested: Int, limit: Int, backend: ChargeBackend?) -> Int {
        guard backend != .intel else { return 0 }
        return max(0, min(requested, limit - range(for: backend).lowerBound))
    }

    static func clamp(_ limit: Int, backend: ChargeBackend?) -> Int {
        let range = range(for: backend)
        return min(range.upperBound, max(range.lowerBound, limit))
    }
}

/// Bento: heat protection during calibration. The charge and hold phases
/// pause while the battery is at or above the user's threshold and resume
/// once it is the usual hysteresis below; draining and resting are left
/// alone, since they cool the battery.
enum CalibrationHeat {
    static func updateHold(deadline: inout Date?, remaining: inout TimeInterval?, paused: Bool, now: Date) {
        if paused, let end = deadline {
            remaining = max(0, end.timeIntervalSince(now))
            deadline = nil
        } else if !paused, let interval = remaining {
            deadline = now.addingTimeInterval(interval)
            remaining = nil
        }
    }

    static func paused(phase: CalibrationPhase, temperature: Double?, enabled: Bool,
                       maximum: Int, wasPaused: Bool) -> Bool {
        let heating: Set<CalibrationPhase> = [.chargingToFull, .holdingAtFull, .rechargingToFull]
        guard enabled, heating.contains(phase) else { return false }
        guard let temperature else { return wasPaused }
        let threshold = Double(maximum)
        return wasPaused ? temperature > threshold - ChargePolicy.heatHysteresis : temperature >= threshold
    }
}

/// Bento: what the helper should hold while the Mac sleeps. A discharge
/// cannot be supervised asleep, so it becomes a hold at the current level;
/// everything else (a top-up, a pause, calibration) carries on. "Pause while
/// asleep" only replaces the request when nothing else was asked for.
enum SleepHoldRequest {
    static func make(last: PowerControlRequest?, pauseForSleep: Bool, pauseCeiling: Int,
                     pauseLED: MagSafeLED?) -> PowerControlRequest? {
        var request: PowerControlRequest
        if pauseForSleep {
            request = PowerControlRequest(ceiling: pauseCeiling, inhibitCharging: true, discharge: false,
                                          keepAwake: false, led: pauseLED)
        } else if let last {
            request = last
            request.discharge = false
        } else {
            return nil
        }
        request.keepAwake = false
        request.holdThroughSleep = true
        return request
    }
}
