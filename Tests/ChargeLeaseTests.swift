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
        /// Like macOS on this hardware: a limit that is on when the cut-off
        /// ends keeps the adapter disconnected. `slow` delays the reconnect.
        var macOSSeesAdapter = true, slow = false, waits = 0, usefulWaits = 0
        func sample() -> BatteryTelemetry? { battery }
        func keepAwake(_ value: Bool) throws { awake = value }
        func read(_ setting: PowerHardwareSetting) throws -> PowerHardwareValue { values[setting] ?? .absent }
        func write(_ value: PowerHardwareValue, to setting: PowerHardwareSetting) throws {
            if refuseReconnect, setting == dischargeSetting, value == .integer(0) { throw PowerControlFailure.writeFailed }
            if refuseLimit, setting == .macOSLimit, value != .absent { throw PowerControlFailure.writeFailed }
            values[setting] = value
            if values[.alternateAdapterCut] != .integer(0) { macOSSeesAdapter = false }
            else if values[.macOSLimit] == .absent, !slow { macOSSeesAdapter = true }
        }
        /// Only a wait between the cut-off ending and the limit coming back helps.
        func waitForAdapter() {
            guard !macOSSeesAdapter else { return }
            waits += 1
            if values[.alternateAdapterCut] == .integer(0), values[.macOSLimit] == .absent { usefulWaits += 1 }
        }
        func values(for request: PowerControlRequest, backend: ChargeBackend) -> [(PowerHardwareSetting, PowerHardwareValue)] {
            var result = [(PowerHardwareSetting.macOSLimit, VorssaintTests.PowerHardware.macOSLimit(for: request))]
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
        var pendingLimit: PowerHardwareValue?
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
        suite.expect(!device.awake && !lease.isIdle && lease.owner == session && !lease.record.entries.isEmpty
                        && device.values[.macOSLimit] == .absent,
                     "a failed sleep reconnect releases keep-awake and keeps its lease and recovery record")
        device.refuseReconnect = false
        lease.watchdog()
        suite.expect(device.values[.alternateAdapterCut] == .integer(0) && device.values[.macOSLimit] == .integer(80),
                     "watchdog retries the refused reconnect, then turns on the limit for sleep")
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
        func discharging(_ limit: PowerHardwareValue) -> (Lease, PowerHardware, UUID) {
            let lease = Lease(), session = UUID()
            let device = lease.hardware!
            device.values[.macOSLimit] = limit
            suite.assertNil(lease.apply(drain, session: session).failure)
            suite.expect(device.values[.macOSLimit] == .absent && !device.macOSSeesAdapter,
                         "macOS's limit is off while the adapter is cut off")
            return (lease, device, session)
        }

        for original in [PowerHardwareValue.absent, .integer(80), .integer(90)] {
            var (lease, device, session) = discharging(original)
            suite.assertNil(lease.apply(hold, session: session).failure)
            suite.expect(device.macOSSeesAdapter && device.values[.macOSLimit] == .integer(80) && device.waits == 0,
                         "ending a discharge reconnects the adapter, then turns the limit on, without waiting")
            suite.expect(lease.release(session: session) && device.values[.macOSLimit] == original,
                         "letting go restores the limit from before")

            (lease, device, session) = discharging(original)
            suite.expect(lease.release(session: session) && device.macOSSeesAdapter && device.values[.macOSLimit] == original,
                         "quitting mid-discharge reconnects the adapter and restores the limit")

            (lease, device, session) = discharging(original)
            ProcessInfo.processInfo.systemUptime += 30
            lease.watchdog()
            suite.expect(lease.isIdle && device.macOSSeesAdapter && device.values[.macOSLimit] == original,
                         "the watchdog reconnects the adapter and restores the limit")

            (lease, device, session) = discharging(original)
            device.battery?.adapterPresent = false
            lease.watchdog()
            suite.expect(lease.isIdle && device.waits == 0 && device.values[.macOSLimit] == original,
                         "a real unplug restores the limit without waiting for an adapter")

            for byApp in [false, true] {
                (lease, device, session) = discharging(original)
                device.slow = true
                device.refuseLimit = true
                if byApp {
                    var asleep = hold
                    asleep.holdThroughSleep = true
                    suite.assertNil(lease.apply(asleep, session: session).failure)
                }
                lease.systemWillSleep()
                suite.expect(device.values[.alternateAdapterCut] == .integer(0) && !lease.isIdle
                                && lease.owner == session && device.waits > 0,
                             "a limit that fails to turn on before sleep keeps its lease")
                device.refuseLimit = false
                lease.watchdog()
                suite.assertEqual(device.values[.macOSLimit], .integer(80),
                                  "the watchdog turns the limit on during sleep, even before the adapter is back")
            }
        }

        // A slow reconnect leaves the limit off, and nothing blocks.
        var (lease, device, session) = discharging(.integer(90))
        device.slow = true
        suite.assertNil(lease.apply(hold, session: session).failure)
        lease.watchdog()
        suite.expect(device.values[.macOSLimit] == .absent && device.waits == 0, "the limit waits for the adapter")
        device.macOSSeesAdapter = true
        lease.watchdog()
        suite.assertEqual(device.values[.macOSLimit], .integer(80), "the limit turns on once the adapter is back")

        // Only the final limit is written, and 100% leaves macOS's limit off.
        (lease, device, session) = discharging(.integer(90))
        let full = PowerControlRequest(ceiling: 100, inhibitCharging: false, discharge: false, keepAwake: false)
        suite.assertNil(lease.apply(full, session: session).failure)
        suite.expect(device.values[.macOSLimit] == .absent && device.macOSSeesAdapter && lease.pendingLimit == nil,
                     "a discharge that ends in a top-up leaves macOS's limit off")
        suite.expect(lease.release(session: session) && device.values[.macOSLimit] == .integer(90),
                     "letting go after a top-up restores the limit")

        // Awake, a limit that won't turn on is reported, and recovery retries.
        (lease, device, session) = discharging(.integer(90))
        device.refuseLimit = true
        suite.assertEqual(lease.apply(hold, session: session).failure, .restoreFailed)
        suite.expect(!lease.isIdle && lease.record.entries.contains { $0.original == .integer(90) },
                     "a limit that won't turn on stays in the recovery record")
        device.refuseLimit = false
        lease.watchdog()
        suite.expect(lease.isIdle && device.values[.macOSLimit] == .integer(90), "recovery turns the limit back on")

        // The app's own sleep request gets the same protection.
        (lease, device, session) = discharging(.absent)
        device.refuseReconnect = true
        var asleep = hold
        asleep.holdThroughSleep = true
        suite.assertNil(lease.apply(asleep, session: session).failure)
        suite.expect(lease.owner == session && device.values[.macOSLimit] == .absent,
                     "the limit stays off while the cut-off is stuck on")
        device.refuseReconnect = false
        lease.watchdog()
        suite.expect(device.values[.alternateAdapterCut] == .integer(0) && device.values[.macOSLimit] == .integer(80),
                     "the watchdog ends the cut-off, then turns on the limit")

        // A retry that ends the cut-off still waits before the limit comes back.
        for byApp in [false, true] {
            (lease, device, session) = discharging(.absent)
            device.slow = true
            device.refuseReconnect = true
            if byApp {
                suite.assertNil(lease.apply(asleep, session: session).failure)
            } else {
                lease.systemWillSleep()
            }
            device.refuseReconnect = false
            lease.watchdog()
            suite.expect(device.waits == 1 && device.usefulWaits == 1 && device.values[.macOSLimit] == .integer(80),
                         "each retry waits after the cut-off ends and before the limit comes back")
        }

        // Recovery after the cut-off's journal entry is gone.
        (lease, device, session) = discharging(.integer(90))
        device.slow = true
        suite.assertNil(lease.apply(hold, session: session).failure)
        suite.expect(lease.release(session: session) && device.waits == 1 && device.values[.macOSLimit] == .integer(90),
                     "recovery with only the limit left still waits for the adapter")
        (lease, device, session) = discharging(.integer(90))
        device.refuseReconnect = true
        suite.expect(!lease.release(session: session) && device.values[.macOSLimit] == .absent,
                     "recovery leaves the limit off until the cut-off ends")
        device.refuseReconnect = false
        lease.watchdog()
        suite.expect(lease.isIdle && device.values[.alternateAdapterCut] == .integer(0)
                        && device.values[.macOSLimit] == .integer(90), "recovery then restores both")

        // A limit the user picks while the adapter reconnects.
        (lease, device, session) = discharging(.integer(90))
        device.slow = true
        suite.assertNil(lease.apply(hold, session: session).failure)
        device.values[.macOSLimit] = .integer(85)
        device.macOSSeesAdapter = true
        lease.watchdog()
        suite.expect(lease.release(session: session) && device.values[.macOSLimit] == .integer(85),
                     "finishing a discharge keeps a limit the user just picked")

        // Nothing to turn on, so nothing to wait for.
        (lease, device, session) = discharging(.integer(90))
        device.slow = true
        suite.assertNil(lease.apply(full, session: session).failure)
        suite.expect(lease.pendingLimit == nil && device.waits == 0, "a top-up doesn't wait for the adapter")

        // Turning macOS's limit on sets 80 first. A crash there isn't the user's choice.
        (lease, device, session) = discharging(.integer(90))
        device.values[.macOSLimit] = .integer(80)
        suite.expect(lease.release(session: session) && device.values[.macOSLimit] == .integer(90),
                     "recovery continues from macOS's temporary 80%")
        (lease, device, session) = discharging(.integer(90))
        device.values[.macOSLimit] = .integer(85)
        suite.expect(lease.release(session: session) && device.values[.macOSLimit] == .integer(85),
                     "a limit the user picks during a discharge is kept")
    }
}
