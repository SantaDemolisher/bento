// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

enum BluetoothPanelTests {
    static func run(_ suite: TestSuite) {
        let firstSleep = BluetoothSleepSupport.sleepPlan(isPoweredOn: true, restoresOnWake: true)
        let secondSleep = BluetoothSleepSupport.sleepPlan(isPoweredOn: false, restoresOnWake: true,
                                                         owesRestore: firstSleep.owesRestore)
        suite.expect(!secondSleep.powersOff && secondSleep.owesRestore,
                     "a repeated sleep notification preserves the controller restore owed at wake")
        let fixture = Data("""
        {"SPBluetoothDataType":[{"device_connected":[{"AirPods Pro":{
            "device_address":"02-00-00-00-00-40",
            "device_batteryLevelLeft":"84%",
            "device_batteryLevelRight":"82%",
            "device_batteryLevelCase":"65%"
        }}]}]}
        """.utf8)
        let batteries = PeripheralBatterySupport.bluetoothDevices(fromSystemProfilerJSON: fixture)
        let paired = BluetoothPanelDevice(id: "02:00:00:00:00:40", name: "My AirPods",
                                         symbol: "airpodspro", connected: true)
        let reading = paired.battery(in: batteries)
        suite.expect(reading?.components == .init(left: 84, right: 82, chargingCase: 65),
                     "the connected device is matched by address and preserves each battery level")
        suite.expect(reading?.percent == 65, "other battery views retain the original minimum-level reading")
        let disconnected = BluetoothPanelDevice(id: paired.id, name: paired.name,
                                                 symbol: paired.symbol, connected: false)
        suite.expect(disconnected.battery(in: batteries) == nil,
                     "a disconnected device never shows a stale battery reading")
        let other = BluetoothPanelDevice(id: "02:00:00:00:00:41", name: "AirPods Pro",
                                         symbol: "airpodspro", connected: true)
        suite.expect(other.battery(in: batteries) == nil,
                     "a battery reading with a different Bluetooth address cannot match by name")
        let failed = BluetoothPanelError(message: "Couldn’t connect", deviceID: paired.id, wanted: true)
        suite.expect(failed.stillApplies(powered: true, devices: [disconnected, other])
                     && !failed.stillApplies(powered: true, devices: [paired, other]),
                     "a failed connection is explained until that device connects")
        let power = BluetoothPanelError(message: "No change", wanted: false)
        suite.expect(power.stillApplies(powered: true, devices: []) && !power.stillApplies(powered: false, devices: []),
                     "a power switch that didn't work is explained until it does")
        guard let reading else { return }
        let homonym = PeripheralBatteryDevice(id: "Bluetooth:" + other.id, name: reading.name,
                                               percent: 15, kind: .audio)
        let sample = PeripheralBatterySample(devices: [homonym, reading],
                                             observedAt: [homonym.id: 20, reading.id: 10])
        suite.expect(paired.battery(in: sample, observedSince: 10) == reading,
                     "the connection popup identifies a renamed device despite another device with the same profiler name")
        suite.expect(paired.battery(in: sample, observedSince: 11) == nil,
                     "the connection popup waits for a fresh reading from that address")
    }
}
