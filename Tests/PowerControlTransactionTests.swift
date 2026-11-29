// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

enum PowerControlTransactionTests {
    static func run(_ suite: TestSuite) {
        var transaction = PowerControlTransaction()
        var hardware: [PowerHardwareSetting: PowerHardwareValue] = [
            .adapterCut: .integer(0), .inhibitB: .integer(0), .nativeSystem: .absent
        ]
        var journal: Data?
        var failedTarget: PowerHardwareSetting?
        var attempts: [PowerHardwareSetting] = []
        var mismatches = 0

        func read(_ setting: PowerHardwareSetting) throws -> PowerHardwareValue {
            guard let value = hardware[setting] else { throw PowerControlFailure.telemetry }
            return value
        }
        func write(_ value: PowerHardwareValue, _ setting: PowerHardwareSetting) throws {
            attempts.append(setting)
            if setting == failedTarget { throw PowerControlFailure.writeFailed }
            hardware[setting] = value
        }
        func persist(_ record: PowerControlTransaction) throws {
            journal = try JSONEncoder().encode(record)
        }
        func apply(_ values: [(PowerHardwareSetting, PowerHardwareValue)]) -> Bool {
            do {
                try transaction.apply(values, read: read, write: write, persist: persist) { mismatch in
                    if mismatch { mismatches += 1 }
                }
                return true
            } catch { return false }
        }

        suite.expect(apply([(.inhibitB, .integer(2)), (.adapterCut, .integer(1))]),
                     "a charging transaction applies both writes after recording their prior values")
        suite.expect(hardware[.inhibitB] == .integer(2) && hardware[.adapterCut] == .integer(1),
                     "charge inhibition and adapter cut both verify")
        let recorded = journal.flatMap { try? JSONDecoder().decode(PowerControlTransaction.self, from: $0) }
        suite.expect(recorded?.entries.count == 2, "the recovery record survives a helper restart")
        attempts.removeAll()
        suite.expect(transaction.restore(read: read, write: write), "the helper releases its charging lease")
        suite.expect(attempts == [.adapterCut, .inhibitB], "adapter input is restored before charging")

        suite.expect(apply([(.adapterCut, .integer(1))]), "start another discharge")
        failedTarget = .adapterCut
        let failedRelease: Void? = try? transaction.release(.adapterCut, read: read, write: write, persist: persist)
        suite.expect(failedRelease == nil && transaction.entries.count == 1, "a failed sleep reconnect stays recoverable")
        failedTarget = nil
        try? transaction.release(.adapterCut, read: read, write: write, persist: persist)
        hardware[.adapterCut] = .integer(1)
        try? transaction.release(.adapterCut, read: read, write: write, persist: persist)
        suite.expect(transaction.entries.isEmpty && hardware[.adapterCut] == .integer(1),
                     "ending discharge releases ownership so later holds leave a new external cut alone")
        hardware[.adapterCut] = .integer(0)

        failedTarget = .adapterCut
        suite.expect(!apply([(.inhibitB, .integer(2)), (.adapterCut, .integer(1))]), "partial writes fail closed")
        let recovered = journal.flatMap { try? JSONDecoder().decode(PowerControlTransaction.self, from: $0) }
        var onRestart = recovered ?? PowerControlTransaction()
        suite.expect(onRestart.restore(read: read, write: write) && hardware[.inhibitB] == .integer(0),
                     "the journal restores a successful first write when a later write failed")
        suite.expect(transaction.restore(read: read, write: write), "rollback is safe to retry")

        failedTarget = nil
        suite.expect(apply([(.nativeSystem, .integer(80))]), "the native limit can override an unset preference")
        hardware[.nativeSystem] = .integer(90)
        suite.expect(apply([(.nativeSystem, .integer(80))]) && mismatches == 1,
                     "a changed native preference counts toward the reconcile limit")
        hardware[.nativeSystem] = .integer(85)
        suite.expect(transaction.restore(read: read, write: write) && hardware[.nativeSystem] == .integer(85),
                     "a value written by another controller is preserved at handoff")

        hardware[.nativeSystem] = .absent
        suite.expect(apply([(.nativeSystem, .integer(80))]), "the lease can be acquired again after handoff")
        failedTarget = .nativeSystem
        suite.expect(!transaction.restore(read: read, write: write) && transaction.entries.count == 1,
                     "failed recovery retains its entry for the next watchdog tick")
        failedTarget = nil
        suite.expect(transaction.restore(read: read, write: write) && hardware[.nativeSystem] == .absent,
                     "recovery removes a preference that was absent before Bento")

        hardware[.magSafeLED] = .integer(4)
        suite.expect(apply([(.inhibitB, .integer(2)), (.magSafeLED, .integer(1))])
            && transaction.restore(only: .magSafeLED, read: read, write: write)
            && transaction.entries.map(\.setting) == [.inhibitB]
            && hardware[.magSafeLED] == .integer(4) && hardware[.inhibitB] == .integer(2),
            "switching to the system LED restores its prior setting without releasing the charge limit")

        suite.expect(ExternalSMCController.identify(
            executable: "/Library/PrivilegedHelperTools/com.apphousekitchen.aldente-pro.helper") == .alDente,
            "the running AlDente Pro daemon is recognized")
        suite.expect(ExternalSMCController.identify(
            executable: "/Applications/Macs Fan Control 2.app/Contents/MacOS/Macs Fan Control") == .macsFanControl,
            "the running Macs Fan Control app is recognized even in a renamed bundle")
        suite.expect(ExternalSMCController.identify(
            executable: "/Library/PrivilegedHelperTools/com.crystalidea.macsfancontrol.smcwrite") == .macsFanControl,
            "the running Macs Fan Control helper is recognized without its app")
        suite.expect(ExternalSMCController.identify(
            executable: "/Library/LaunchDaemons/com.apphousekitchen.aldente-pro.helper.plist") == nil,
            "an installed plist does not establish live control")
        suite.expect(!PowerControlRequest(ceiling: 19, inhibitCharging: false, discharge: false,
                                         keepAwake: false, led: nil).isValid,
                     "the daemon rejects an out-of-range control request before writing")

        let telemetry = BatteryTelemetry(properties: [
            "CurrentCapacity": 90, "MaxCapacity": 100, "AppleRawCurrentCapacity": 4000, "AppleRawMaxCapacity": 5000,
            "AppleRawExternalConnected": true, "ExternalConnected": false, "VirtualTemperature": 3_382,
            "BatteryData": ["DesignCapacity": 6000, "ManufactureDate": (2023 - 1980) * 512 + 3 * 32 + 17],
            "AvgTimeToFull": 0xffff
        ], smc: nil)
        suite.expect(telemetry.charge == 90 && telemetry.rawCharge == 80 && telemetry.adapterPresent,
                     "hardware charge and physical adapter state survive forced-discharge telemetry")
        suite.expect(telemetry.fullCapacity == 5000 && telemetry.designCapacity == 6000
            && telemetry.manufactureDate != nil && telemetry.timeToFullMinutes == nil,
                     "battery specs decode mAh and packed dates but reject time sentinels")
        suite.expect(BatteryTelemetry.decodeManufactureDate((2023 - 1980) * 512 + 2 * 32 + 29) == nil,
                     "impossible packed dates are rejected")
    }
}
