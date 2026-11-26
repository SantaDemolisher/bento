// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

struct BluetoothPanelDevice: Identifiable, Equatable {
    let id: String
    let name: String
    let symbol: String
    let connected: Bool

    func battery(in sample: PeripheralBatterySample, observedSince date: TimeInterval) -> PeripheralBatteryDevice? {
        battery(in: sample.devices.filter { (sample.observedAt[$0.id] ?? -.infinity) >= date })
    }

    func battery(in devices: [PeripheralBatteryDevice]) -> PeripheralBatteryDevice? {
        guard connected else { return nil }
        let exact = devices.first { device in
            device.id.hasPrefix("Bluetooth:")
                && Self.addressKey(String(device.id.dropFirst("Bluetooth:".count))) == Self.addressKey(id)
        }
        if let exact { return exact }
        let matches = devices.filter {
            !$0.id.hasPrefix("Bluetooth:") && $0.name.caseInsensitiveCompare(name) == .orderedSame
        }
        return matches.count == 1 ? matches.first : nil
    }

    private static func addressKey(_ address: String) -> String {
        address.lowercased().filter(\.isHexDigit)
    }
}
