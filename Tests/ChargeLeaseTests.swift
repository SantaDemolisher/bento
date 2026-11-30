// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation
import os

/// Exercises the daemon's lease and watchdog against a memory-backed adapter,
/// journal and monotonic clock. All samples and write failures come from the test.
enum ChargeLeaseTests {
    enum ProcessInfo {
        static let processInfo = Clock()
        final class Clock { var systemUptime = 0.0 }
    }

    final class PowerHardware {
        let capabilities = PowerControlCapabilities(backend: .native, canDischarge: true)
        let dischargeSetting: PowerHardwareSetting? = .alternateAdapterCut
        var battery: BatteryTelemetry? = .init(properties: ["CurrentCapacity": 90, "MaxCapacity": 100,
                                                             "ExternalConnected": true], smc: nil)
        var values: [PowerHardwareSetting: PowerHardwareValue] = [.macOSLimit: .absent, .alternateAdapterCut: .integer(0)]
        var awake = false, refuseReconnect = false, refuseLimit = false
        /// Like macOS on this hardware: ending the cut-off reconnects the
        /// adapter only once macOS's own limit is off.
        var connected = true, waits = 0
        func sample() -> BatteryTelemetry? { battery }
        func keepAwake(_ value: Bool) throws { awake = value }
        func read(_ setting: PowerHardwareSetting) throws -> PowerHardwareValue { values[setting] ?? .absent }
        func write(_ value: PowerHardwareValue, to setting: PowerHardwareSetting) throws {
            if refuseReconnect, setting == dischargeSetting, value == .integer(0) { throw PowerControlFailure.writeFailed }
            if refuseLimit, setting == .macOSLimit, value != .absent { throw PowerControlFailure.writeFailed }
            values[setting] = value
            if values[.alternateAdapterCut] != .integer(0) { connected = false }
            else if values[.macOSLimit] == .absent { connected = true }
        }
        func waitForAdapter() { waits += 1 }
        func values(for request: PowerControlRequest, backend: ChargeBackend) -> [(PowerHardwareSetting, PowerHardwareValue)] {
            var result: [(PowerHardwareSetting, PowerHardwareValue)] = [(.macOSLimit, .integer(request.ceiling))]
            if request.discharge { result.append((.alternateAdapterCut, .integer(8))) }
            return result
        }
    }

    class Fixture {
        let log = Logger(subsystem: "com.sachinmitra.bento.tests", category: "ChargeLease")
        var hardware: PowerHardware? = PowerHardware()
        var conflict: ExternalSMCController?, lastFailure: PowerControlFailure?
        var owner: UUID?, unpluggedOwner: UUID?
        var sleepHold = PowerSleepHold()
        var transaction = PowerControlTransaction(), record = PowerControlTransaction()
        var heartbeat = 0.0, mismatches: [TimeInterval] = []
        var isIdle = true
        func acquire() -> Bool { isIdle = false; transaction = record; return true }
        func unlock() { isIdle = true }
        func persist(_ next: PowerControlTransaction) throws { record = next }
    }

    static func run(_ suite: TestSuite) {
        let lease = Lease()
        let device = lease.hardware!
        let session = UUID()
        let drain = PowerControlRequest(ceiling: 80, inhibitCharging: true, discharge: true, keepAwake: true)
        let hold = PowerControlRequest(ceiling: 80, inhibitCharging: true, discharge: false, keepAwake: false)
        suite.assertNil(lease.apply(drain, session: session).failure)
        device.battery?.adapterPresent = false
        lease.watchdog()
        suite.expect(lease.isIdle && device.values[.alternateAdapterCut] == .integer(0), "physical unplug restores adapter input")
        device.battery?.adapterPresent = true
        let stale = lease.apply(drain, session: session)
        suite.expect(stale.adapterDisconnected == true && lease.isIdle, "a replug between app ticks cannot revive the old drain")
        suite.assertNil(lease.apply(drain, session: session).failure)

        device.refuseReconnect = true
        lease.systemWillSleep()
        suite.expect(!device.awake && !lease.isIdle && lease.owner == nil && !lease.record.entries.isEmpty,
                     "a failed sleep reconnect releases keep-awake and preserves the pending recovery record")
        device.refuseReconnect = false
        lease.watchdog()
        suite.expect(lease.isIdle && device.values[.alternateAdapterCut] == .integer(0), "watchdog retries the refused reconnect")
        suite.assertNil(lease.apply(drain, session: session).failure)
        suite.expect(!device.awake && device.values[.alternateAdapterCut] == .integer(0),
                     "a queued discharge after recovery remains a sleep hold")
        let sample = device.battery
        device.battery = nil
        ProcessInfo.processInfo.systemUptime += 30
        lease.watchdog()
        suite.assertFalse(lease.isIdle, "transient missing dark-wake telemetry preserves the held limit")
        device.battery = sample
        lease.systemDidPowerOn()
        suite.assertNil(lease.apply(hold, session: session).failure)
        ProcessInfo.processInfo.systemUptime += 30
        lease.watchdog()
        suite.expect(lease.isIdle && device.values[.macOSLimit] == .absent, "an awake heartbeat timeout restores the original limit")
        reconnects(suite, drain: drain, hold: hold)
    }

    /// Every way a discharge ends must bring the adapter back with the limit on.
    private static func reconnects(_ suite: TestSuite, drain: PowerControlRequest, hold: PowerControlRequest) {
        func discharging(limit: Int) -> (Lease, PowerHardware, UUID) {
            let lease = Lease(), session = UUID()
            let device = lease.hardware!
            device.values[.macOSLimit] = .integer(limit)
            suite.assertNil(lease.apply(drain, session: session).failure)
            suite.assertFalse(device.connected, "a discharge disconnects the adapter")
            return (lease, device, session)
        }

        for limit in [80, 90] {
            let (lease, device, session) = discharging(limit: limit)
            suite.assertNil(lease.apply(hold, session: session).failure)
            suite.expect(device.connected && device.waits == 1 && device.values[.macOSLimit] == .integer(80),
                         "ending a discharge reconnects the adapter and keeps the limit")
            suite.assertEqual(lease.record.entries.contains { $0.setting == .macOSLimit }, limit != 80,
                              "reconnecting doesn't claim a limit Bento never changed")
            suite.assertNil(lease.apply(hold, session: session).failure)
            suite.assertEqual(device.waits, 1, "only the end of a discharge turns the limit off")
            suite.expect(lease.release(session: session) && device.values[.macOSLimit] == .integer(limit),
                         "letting go restores the limit from before")
        }

        var (lease, device, session) = discharging(limit: 90)
        lease.systemWillSleep()
        suite.expect(device.connected && device.values[.macOSLimit] == .integer(80),
                     "sleep reconnects the adapter with the limit on")

        (lease, device, session) = discharging(limit: 90)
        suite.expect(lease.release(session: session) && device.connected && device.values[.macOSLimit] == .integer(90),
                     "quitting mid-discharge reconnects the adapter and restores the limit")

        (lease, device, session) = discharging(limit: 90)
        ProcessInfo.processInfo.systemUptime += 30
        lease.watchdog()
        suite.expect(lease.isIdle && device.connected && device.values[.macOSLimit] == .integer(90),
                     "the watchdog reconnects the adapter and restores the limit")

        (lease, device, session) = discharging(limit: 90)
        device.refuseLimit = true
        suite.assertEqual(lease.apply(hold, session: session).failure, .restoreFailed)
        suite.expect(!lease.isIdle && lease.record.entries.contains { $0.original == .integer(90) },
                     "a limit that won't turn back on stays in the recovery record")
        device.refuseLimit = false
        lease.watchdog()
        suite.expect(lease.isIdle && device.values[.macOSLimit] == .integer(90), "the watchdog turns the limit back on")

        (lease, device, session) = discharging(limit: 90)
        device.battery?.adapterPresent = false
        lease.watchdog()
        suite.expect(lease.isIdle && device.waits == 0 && device.values[.macOSLimit] == .integer(90),
                     "a real unplug restores the limit without waiting for an adapter")
    }
}
