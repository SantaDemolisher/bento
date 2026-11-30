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

    mutating func release(_ setting: PowerHardwareSetting,
                          read: (PowerHardwareSetting) throws -> PowerHardwareValue,
                          write: (PowerHardwareValue, PowerHardwareSetting) throws -> Void,
                          persist: (Self) throws -> Void) throws {
        guard entries.contains(where: { $0.setting == setting }) else { return }
        guard restore(only: setting, read: read, write: write) else { throw PowerControlFailure.restoreFailed }
        try persist(self)
    }

    mutating func restore(only setting: PowerHardwareSetting? = nil,
                          read: (PowerHardwareSetting) throws -> PowerHardwareValue,
                          write: (PowerHardwareValue, PowerHardwareSetting) throws -> Void,
                          beforeLimit: () -> Void = {}) -> Bool {
        // Reconnect adapter input before re-enabling charging. Other targets
        // can recover in any order and are attempted even if one read fails,
        // except macOS's limit, which stays off until the cut-off ends.
        let selected = entries.filter { setting == nil || $0.setting == setting }
        let adapterEntries = selected.filter { [.adapterCut, .alternateAdapterCut].contains($0.setting) }
        let otherEntries = selected.filter { ![.adapterCut, .alternateAdapterCut].contains($0.setting) }
        var pending: [Entry] = []
        for entry in adapterEntries + otherEntries {
            do {
                let current = try read(entry.setting)
                if entry.setting == .macOSLimit, current == .absent, entry.original != .absent {
                    guard !pending.contains(where: { [.adapterCut, .alternateAdapterCut].contains($0.setting) }) else {
                        throw PowerControlFailure.restoreFailed
                    }
                    beforeLimit()
                }
                // Bento: turning macOS's limit on from off briefly sets 80.
                let turningOn = entry.setting == .macOSLimit && current == .integer(80)
                    && entry.expected.contains(.absent)
                if current != entry.original, entry.expected.contains(current) || turningOn {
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

/// Bento: whether stopped heartbeats mean Bento is gone or only asleep.
/// Set when the system or Bento announces sleep and kept through dark wakes
/// (Bento only speaks again after a full wake, and a Bento that quits or
/// crashes releases the lease through its closed connection). Bento's next
/// awake request clears it; a hung Bento lets go after half a day.
struct PowerSleepHold: Equatable {
    static let cap: TimeInterval = 12 * 3600
    private(set) var since: Date?
    /// Between the system's will-sleep and has-powered-on messages. A request
    /// that arrives then was sent before the lid closed and must not end the
    /// hold or restart a discharge.
    private(set) var systemAsleep = false

    var holding: Bool { since != nil }

    mutating func willSleep(at now: Date) {
        systemAsleep = true
        if since == nil { since = now }
    }

    mutating func released() {
        since = nil
    }

    mutating func didPowerOn() {
        systemAsleep = false
    }

    /// The request as the helper should apply it right now.
    func adjusted(_ request: PowerControlRequest) -> PowerControlRequest {
        guard systemAsleep || request.holdThroughSleep == true else { return request }
        var request = request
        request.discharge = false
        request.keepAwake = false
        request.holdThroughSleep = true
        return request
    }

    mutating func applied(_ request: PowerControlRequest, at now: Date) {
        if request.holdThroughSleep == true {
            if since == nil { since = now }
        } else {
            since = nil
        }
    }

    func keeps(now: Date) -> Bool {
        guard let since else { return false }
        return now.timeIntervalSince(since) < Self.cap
    }
}
