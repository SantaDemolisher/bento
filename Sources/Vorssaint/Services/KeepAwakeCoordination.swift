// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// Keep Awake decisions that involve other Bento features, kept pure so the
/// rule "one feature never silently undoes another" is testable.
enum KeepAwakeCoordination {
    enum RoutineAction: Equatable {
        /// The running session already lasts at least as long: leave it.
        case keep
        /// No session runs: start one (nil end = until stopped).
        case start(end: Date?)
        /// A shorter timed session runs: move its end later (nil = until stopped).
        case extend(to: Date?)
    }

    /// What a Home routine's Keep Awake step does. `minutes <= 0` asks for a
    /// session until stopped. A routine never shortens a session that runs
    /// longer or without an end, whoever started it.
    static func routineAction(minutes: Int, now: Date, isActive: Bool, currentEnd: Date?) -> RoutineAction {
        let end = minutes > 0 ? now.addingTimeInterval(TimeInterval(minutes) * 60) : nil
        guard isActive else { return .start(end: end) }
        guard let currentEnd else { return .keep }
        guard let end else { return .extend(to: nil) }
        return end > currentEnd ? .extend(to: end) : .keep
    }

    /// Bento's own charge control cuts the adapter off to discharge toward
    /// the charge limit or during a calibration. macOS then reports Battery
    /// Power although the Mac is still plugged in.
    static func isBentoDischargeOnAdapter(state: ChargeEngineState, adapterPresent: Bool) -> Bool {
        adapterPresent && (state == .discharging || state == .calibration)
    }

    /// Keep Awake's "on power": a discharge Bento runs on the adapter is not unplugging.
    static func onExternalPower(reported: Bool, bentoDischargeOnAdapter: Bool) -> Bool {
        reported || bentoDischargeOnAdapter
    }

    /// Keep Awake's "on battery", for battery protection.
    static func onBattery(reported: Bool, bentoDischargeOnAdapter: Bool) -> Bool {
        reported && !bentoDischargeOnAdapter
    }
}
