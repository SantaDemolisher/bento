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
        var awake = false, refuseReconnect = false
        func sample() -> BatteryTelemetry? { battery }
        func keepAwake(_ value: Bool) throws { awake = value }
        func read(_ setting: PowerHardwareSetting) throws -> PowerHardwareValue { values[setting] ?? .absent }
        func write(_ value: PowerHardwareValue, to setting: PowerHardwareSetting) throws {
            if refuseReconnect, setting == dischargeSetting, value == .integer(0) { throw PowerControlFailure.writeFailed }
            values[setting] = value
        }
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
    }
}
