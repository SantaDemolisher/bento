// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Write-ahead recovery record for a group of charging controls. Snapshot the
/// previous value before writing and leave settings a different writer changed
/// alone during recovery.
struct PowerControlTransaction: Codable {
    struct Entry: Codable {
        let setting: PowerHardwareSetting
        let original: PowerHardwareValue
        var expected: [PowerHardwareValue]
    }

    private(set) var entries: [Entry] = []

    mutating func apply(_ desired: [(PowerHardwareSetting, PowerHardwareValue)],
                        read: (PowerHardwareSetting) throws -> PowerHardwareValue,
                        write: (PowerHardwareValue, PowerHardwareSetting) throws -> Void,
                        persist: (Self) throws -> Void,
                        willOverwrite: (Bool) throws -> Void) throws {
        var changes: [(PowerHardwareSetting, PowerHardwareValue)] = []
        for (setting, value) in desired {
            let current = try read(setting)
            guard current != value else { continue }
            if let index = entries.firstIndex(where: { $0.setting == setting }) {
                try willOverwrite(!entries[index].expected.contains(current))
                // Retain the last known values until the write is verified.
                if !entries[index].expected.contains(value) { entries[index].expected.append(value) }
            } else {
                entries.append(Entry(setting: setting, original: current, expected: [value]))
            }
            changes.append((setting, value))
        }
        guard !changes.isEmpty else { return }
        try persist(self)
        for (setting, value) in changes {
            try write(value, setting)
            guard try read(setting) == value else { throw PowerControlFailure.writeFailed }
            if let index = entries.firstIndex(where: { $0.setting == setting }) {
                entries[index].expected = [value]
            }
        }
        try persist(self)
    }

    mutating func restore(only setting: PowerHardwareSetting? = nil,
                          read: (PowerHardwareSetting) throws -> PowerHardwareValue,
                          write: (PowerHardwareValue, PowerHardwareSetting) throws -> Void) -> Bool {
        // Reconnect adapter input before re-enabling charging. Other targets
        // can recover in any order and are attempted even if one read fails.
        let selected = entries.filter { setting == nil || $0.setting == setting }
        let adapterEntries = selected.filter { [.adapterCut, .alternateAdapterCut].contains($0.setting) }
        let otherEntries = selected.filter { ![.adapterCut, .alternateAdapterCut].contains($0.setting) }
        var pending: [Entry] = []
        for entry in adapterEntries + otherEntries {
            do {
                let current = try read(entry.setting)
                if current != entry.original, entry.expected.contains(current) {
                    try write(entry.original, entry.setting)
                    guard try read(entry.setting) == entry.original else {
                        throw PowerControlFailure.restoreFailed
                    }
                }
            } catch {
                pending.append(entry)
            }
        }
        entries = entries.filter { setting != nil && $0.setting != setting } + pending
        return pending.isEmpty
    }
}
