// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Additive selectors on the existing daemon's interface. No raw SMC keys,
/// preferences domains, executable paths or command arguments cross XPC.
struct PowerControlRequest: Codable, Equatable {
    var ceiling: Int
    var inhibitCharging: Bool
    var discharge: Bool
    var keepAwake: Bool
    var led: MagSafeLED?
    // Only the full calibration cycle can request a discharge below 20%.
    var minimumCharge: Int = 20
    /// Bento: sent as the Mac goes to sleep. The helper keeps these settings
    /// instead of restoring when heartbeats stop, until Bento is awake again.
    var holdThroughSleep: Bool?

    var isValid: Bool {
        (20...100).contains(ceiling) && [10, 20].contains(minimumCharge)
            && (!discharge || inhibitCharging)
    }
}

enum MagSafeLED: UInt8, Codable {
    case system = 0, off = 1, green = 3, orange = 4
}

enum ChargeBackend: String, Codable {
    case smc, native, intel
}

struct PowerControlCapabilities: Codable, Equatable {
    var backend: ChargeBackend?
    var canDischarge = false
    var magSafeLED = false
}

enum PowerModeScope: String, Codable, CaseIterable, Identifiable {
    case battery, adapter
    var id: Self { self }
    var pmsetFlag: String { self == .battery ? "-b" : "-c" }
}

enum PowerControlFailure: String, Codable, Error {
    case conflict, busy, unsupported, invalidRequest, telemetry, restoreFailed, writeFailed, overridden
}

struct PowerControlReply: Codable {
    var capabilities = PowerControlCapabilities()
    var failure: PowerControlFailure?
    var conflict: ExternalSMCController?
    var adapterDisconnected: Bool?

    static func encode(_ reply: Self) -> Data {
        (try? JSONEncoder().encode(reply)) ?? Data()
    }
}
