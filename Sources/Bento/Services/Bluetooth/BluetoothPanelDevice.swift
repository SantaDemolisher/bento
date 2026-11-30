// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

struct BluetoothPanelDevice: Identifiable, Equatable {
    let id: String
    let name: String
    let symbol: String
    let connected: Bool
    /// Bento: livefix — when the Mac last used this device (IOBluetooth's
    /// recent access date); nil when the system has none.
    var lastUsed: Date? = nil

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

/// Bento: livefix — a Mac collects paired devices for years. The panel lists
/// what is connected, then the few used most recently, and folds the rest
/// behind "Show all N devices".
enum BluetoothDeviceListPolicy {
    static let recentLimit = 3

    /// Connected devices keep their order; the rest go newest first, with
    /// devices that have no date last by name.
    static func ordered(_ devices: [BluetoothPanelDevice]) -> [BluetoothPanelDevice] {
        let connected = devices.filter(\.connected)
        let others = devices.enumerated().filter { !$0.element.connected }.sorted { lhs, rhs in
            switch (lhs.element.lastUsed, rhs.element.lastUsed) {
            case let (left?, right?) where left != right: return left > right
            case (.some, nil): return true
            case (nil, .some): return false
            default: return lhs.offset < rhs.offset
            }
        }.map(\.element)
        return connected + others
    }

    /// The rows to draw and how many stay folded. Devices in `pinned` (one
    /// being connected or edited) always show. Folding a single device saves
    /// nothing, so a list one row over the limit is shown whole.
    static func visible(_ devices: [BluetoothPanelDevice], showAll: Bool,
                        pinned: Set<String> = [], recentLimit: Int = recentLimit)
        -> (devices: [BluetoothPanelDevice], hiddenCount: Int) {
        let ordered = ordered(devices)
        guard !showAll else { return (ordered, 0) }
        var recentLeft = max(0, recentLimit)
        let shown = ordered.filter { device in
            if device.connected || pinned.contains(device.id) { return true }
            guard recentLeft > 0 else { return false }
            recentLeft -= 1
            return true
        }
        let hidden = ordered.count - shown.count
        return hidden < 2 ? (ordered, 0) : (shown, hidden)
    }
}
