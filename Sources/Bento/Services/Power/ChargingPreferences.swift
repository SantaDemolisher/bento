// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

enum ChargeLEDMode: String, Codable, CaseIterable, Identifiable {
    case system, state, off
    var id: Self { self }
    var label: String {
        switch self {
        case .system: return "System default"
        case .state: return "Show charge state"
        case .off: return "Always off"
        }
    }
}

enum PowerModePreference: String, Codable, CaseIterable, Identifiable {
    case system, lowPower, normal
    var id: Self { self }
    var label: String {
        switch self {
        case .system: return "Leave unchanged"
        case .lowPower: return "Low Power"
        case .normal: return "Normal"
        }
    }

    var enabled: Bool? {
        switch self {
        case .system: return nil
        case .lowPower: return true
        case .normal: return false
        }
    }
}

struct ChargingPreferences: Codable, Equatable {
    var limit = 80
    var sailing = false
    var sailingBand = 5
    var automaticDischarge = false
    var heatProtection = true
    // Bento: 40 °C. At 35 °C a healthy battery resting on the charger (often
    // 35–37 °C) tripped heat protection, so charging, top-up and calibration
    // stalled.
    var maximumTemperature = 40
    var ledMode = ChargeLEDMode.system
    var keepAwakeUntilLimit = false
    var pauseWhileSleeping = false
    var batteryMode = PowerModePreference.system
    var adapterMode = PowerModePreference.system
    var catchUp = false
    /// Bento: set once the old 35 °C default has been moved to 40 °C, so a
    /// 35 °C the user picks afterwards is kept.
    var heatDefaultUpdated: Bool? = true

    static func decode(_ data: Data?) -> Self {
        guard let data, var values = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        values.limit = min(100, max(20, values.limit))
        values.sailingBand = min(30, max(1, values.sailingBand))
        values.maximumTemperature = min(50, max(25, values.maximumTemperature))
        if values.heatDefaultUpdated != true {
            if values.maximumTemperature == 35 { values.maximumTemperature = 40 }
            values.heatDefaultUpdated = true
        }
        return values
    }
}
