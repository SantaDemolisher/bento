// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Darwin
import Foundation
import os

/// Serialized by the existing daemon's queue. The separate lock covers other
/// Bento variants and the journal survives daemon crashes and reboots.
final class PowerControlLease {
    private static let directory = "/private/var/db/com.sachinmitra.bento.power"
    private let journal = URL(fileURLWithPath: directory + "/charging.json")
    private let log = Logger(subsystem: FanControlIdentifiers.helperID, category: "Charging")
    private var hardware: PowerHardware?
    private var transaction = PowerControlTransaction()
    private var lockFile: Int32 = -1
    private var owner: UUID?
    private var unpluggedOwner: UUID?
    private var heartbeat = 0.0
    private var mismatches: [TimeInterval] = []
    /// Bento: the limit to turn back on after a discharge, until it is on.
    private var pendingLimit: PowerHardwareValue?
    private var lastFailure: PowerControlFailure?
    /// Bento: while the Mac sleeps Bento cannot send heartbeats. Without this
    /// the watchdog restored the original settings during dark wakes and the
    /// Mac charged past the limit overnight.
    private var sleepHold = PowerSleepHold()

    var isIdle: Bool { lockFile < 0 }

    func recoverAbandoned() {
        guard isIdle, FileManager.default.fileExists(atPath: journal.path), acquire() else { return }
        _ = restore()
    }

    func status() -> PowerControlReply {
        let device = hardware ?? PowerHardware()
        return PowerControlReply(capabilities: device.capabilities, failure: lastFailure,
                                 conflict: ExternalSMCController.active(in: .charging))
    }

    func apply(_ request: PowerControlRequest, session: UUID) -> PowerControlReply {
        if unpluggedOwner == session {
            unpluggedOwner = nil
            return PowerControlReply(failure: .telemetry, adapterDisconnected: true)
        }
        let request = sleepHold.adjusted(request)
        if let conflict = ExternalSMCController.active(in: .charging) {
            if owner == session { _ = restore() }
            return PowerControlReply(failure: .conflict, conflict: conflict)
        }
        guard request.isValid else { return PowerControlReply(failure: .invalidRequest) }
        guard owner == session || (owner == nil && isIdle) else {
            return PowerControlReply(failure: .busy)
        }

        let device = hardware ?? PowerHardware()
        let capabilities = device.capabilities
        guard let backend = capabilities.backend, !request.discharge || capabilities.canDischarge else {
            return PowerControlReply(capabilities: capabilities, failure: .unsupported)
        }
        let sample = device.sample()
        guard let battery = sample, battery.adapterPresent,
              let charge = battery.rawCharge ?? battery.charge,
              !request.discharge || charge > request.minimumCharge else {
            if owner == session { _ = restore() }
            return PowerControlReply(capabilities: capabilities, failure: .telemetry,
                                     adapterDisconnected: sample?.adapterPresent == false)
        }
        if isIdle {
            guard acquire() else { return PowerControlReply(capabilities: capabilities, failure: .busy) }
            hardware = device
            if !transaction.entries.isEmpty, !restore() {
                return PowerControlReply(capabilities: capabilities, failure: .restoreFailed)
            }
            // restore() relinquishes the global lock. Reacquire it before claiming.
            guard !isIdle || acquire(), transaction.entries.isEmpty else {
                return PowerControlReply(capabilities: capabilities, failure: .busy)
            }
            hardware = device
            owner = session
            mismatches = []
        }

        let now = ProcessInfo.processInfo.systemUptime
        // One mismatch counts per tick, even if multiple settings drifted.
        var sawMismatch = false
        func recordMismatch(_ mismatch: Bool) throws {
            guard mismatch, !sawMismatch else { return }
            sawMismatch = true
            mismatches.removeAll { now - $0 > 600 }
            mismatches.append(now)
            if mismatches.count > 40 { throw PowerControlFailure.overridden }
        }

        var next = transaction
        do {
            let cut = device.dischargeSetting
            let ownsAdapterCut = transaction.entries.contains { $0.setting == cut }
            if request.discharge, !ownsAdapterCut, let cut, try device.read(cut) != .integer(0) {
                throw PowerControlFailure.busy
            }
            if !request.discharge, let cut {
                do {
                    try next.release(cut, read: device.read, write: device.write, persist: persist)
                } catch where request.holdThroughSleep == true && pendingLimit != nil {
                    // finishDischarge and the watchdog retry.
                }
            }
            if request.led == .system || request.led == nil {
                try next.release(.magSafeLED, read: device.read, write: device.write, persist: persist)
            }
            try device.keepAwake(request.keepAwake)
            var values = device.values(for: request, backend: backend)
            var resting = request
            resting.discharge = false
            let resumed = device.values(for: resting, backend: backend).first { $0.0 == .macOSLimit }?.1
            let limit = resumed == .absent ? nil : resumed
            if !request.discharge, pendingLimit != nil {
                pendingLimit = limit
                if limit != nil { values.removeAll { $0.0 == .macOSLimit } }
            }
            try next.apply(values, read: device.read, write: device.write, persist: persist,
                           willOverwrite: recordMismatch)
            if request.discharge {
                pendingLimit = limit
            } else if request.holdThroughSleep == true {
                if pendingLimit != nil { device.waitForAdapter() }
                // If this fails, the watchdog retries: letting go here could
                // leave the Mac asleep with no limit.
                try? finishDischarge(&next, device, force: true)
            } else {
                try finishDischarge(&next, device, force: false)
            }
            transaction = next
            heartbeat = now
            sleepHold.applied(request, at: Date())
            lastFailure = nil
            return PowerControlReply(capabilities: capabilities)
        } catch {
            transaction = next
            let failure = error as? PowerControlFailure ?? .writeFailed
            lastFailure = restore() ? failure : .restoreFailed
            return PowerControlReply(capabilities: capabilities, failure: lastFailure)
        }
    }

    /// The system is about to sleep: keep the limit, but reconnect the
    /// adapter, since nobody can supervise a discharge while asleep.
    func systemWillSleep() {
        sleepHold.willSleep(at: Date())
        guard !isIdle, owner != nil else { return }
        let device = hardware ?? PowerHardware()
        try? device.keepAwake(false)
        reconnectForSleep(device)
    }

    /// Bento: turns macOS's limit back on after a discharge, once macOS sees
    /// the adapter. Until then it stays off: a limit that is on when the
    /// cut-off ends can keep the adapter disconnected for minutes, and a
    /// disconnected Mac can't charge. Sleep can't wait, so it passes `force`.
    private func finishDischarge(_ record: inout PowerControlTransaction, _ device: PowerHardware,
                                 force: Bool) throws {
        guard let limit = pendingLimit, let cut = device.dischargeSetting else { return }
        if force { try record.release(cut, read: device.read, write: device.write, persist: persist) }
        guard !record.entries.contains(where: { $0.setting == cut }), force || device.macOSSeesAdapter else { return }
        // Something else turned it on. Leave that to the next request, which
        // counts outside changes.
        guard try device.read(.macOSLimit) == .absent else {
            pendingLimit = nil
            return
        }
        try record.apply([(.macOSLimit, limit)], read: device.read, write: device.write,
                         persist: persist, willOverwrite: { _ in })
        pendingLimit = nil
    }

    private func reconnectForSleep(_ device: PowerHardware) {
        guard let cut = device.dischargeSetting else { return }
        do {
            try transaction.release(cut, read: device.read, write: device.write, persist: persist)
        } catch {
            // Relinquish the lease. Failed restoration stays locked and the watchdog retries it.
            // With a limit to turn back on, keep it: letting go could leave the Mac asleep without one.
            guard pendingLimit != nil else {
                _ = restore()
                return
            }
        }
        guard pendingLimit != nil else { return }
        device.waitForAdapter()
        try? finishDischarge(&transaction, device, force: true) // The watchdog retries.
    }

    func systemDidPowerOn() {
        sleepHold.didPowerOn()
    }

    func release(session: UUID? = nil) -> Bool {
        if session == unpluggedOwner { unpluggedOwner = nil }
        guard session == nil || owner == session else { return true }
        return restore()
    }

    func watchdog() {
        guard !isIdle else { return }
        if owner == nil {
            _ = restore()
        } else {
            let holding = sleepHold.keeps(now: Date())
            let attached = hardware?.sample()?.adapterPresent
            if (ProcessInfo.processInfo.systemUptime - heartbeat > 20 && !holding)
                || ExternalSMCController.active(in: .charging) != nil
                || attached == false || (attached == nil && !holding) {
                if attached == false { unpluggedOwner = owner }
                _ = restore()
            } else if let hardware {
                try? finishDischarge(&transaction, hardware, force: holding)
            }
        }
    }

    private func acquire() -> Bool {
        let path = Self.directory
        guard mkdir(path, mode_t(0o700)) == 0 || errno == EEXIST else { return false }
        var info = stat()
        guard lstat(path, &info) == 0, info.st_uid == 0,
              (info.st_mode & S_IFMT) == S_IFDIR, (info.st_mode & 0o077) == 0 else { return false }
        let descriptor = Darwin.open(path + "/lock", O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, mode_t(0o600))
        guard descriptor >= 0 else { return false }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            Darwin.close(descriptor)
            return false
        }
        lockFile = descriptor
        if FileManager.default.fileExists(atPath: journal.path) {
            do {
                transaction = try JSONDecoder().decode(PowerControlTransaction.self, from: Data(contentsOf: journal))
            } catch {
                log.error("Cannot read charging recovery journal")
                unlock()
                return false
            }
        }
        return true
    }

    private func persist(_ record: PowerControlTransaction) throws {
        if record.entries.isEmpty {
            if unlink(journal.path) != 0, errno != ENOENT { throw PowerControlFailure.restoreFailed }
            return
        }
        try JSONEncoder().encode(record).write(to: journal, options: .atomic)
    }

    private func restore() -> Bool {
        guard !isIdle else { return true }
        owner = nil
        pendingLimit = nil
        sleepHold.released()
        let device = hardware ?? PowerHardware()
        try? device.keepAwake(false)
        let recovered = transaction.restore(read: device.read, write: device.write) {
            // Give macOS a moment to see the adapter before its limit comes back.
            if device.sample()?.adapterPresent == true { device.waitForAdapter() }
        }
        do {
            try persist(transaction)
            guard recovered else { throw PowerControlFailure.restoreFailed }
            unlock()
            return true
        } catch {
            log.error("Charging restoration pending")
            lastFailure = .restoreFailed
            return false
        }
    }

    private func unlock() {
        _ = flock(lockFile, LOCK_UN)
        Darwin.close(lockFile)
        lockFile = -1
        hardware = nil
    }
}
