// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation
import SwiftUI

/// The parts of the metric cards: what Settings says about them, which ones a card shows, and when the
/// Power card has something to say.
enum PanelBlockTests {
    static func run(_ suite: TestSuite) {
        let defaults = UserDefaults.standard
        let keys = SystemSection.Block.settingKeys + NetworkSection.Block.settingKeys + DiskSection.Block.settingKeys
            + PowerSection.Block.settingKeys + AppFeature.allCases.map(\.availabilityKey)
        let saved = keys.map { ($0, defaults.object(forKey: $0)) }
        defer { for (key, value) in saved { defaults.set(value, forKey: key) } }
        AppFeature.allCases.forEach { defaults.set(true, forKey: $0.availabilityKey) }

        card(SystemSection.Block.self, suite)
        card(NetworkSection.Block.self, suite)
        card(DiskSection.Block.self, suite)
        card(PowerSection.Block.self, suite)
        meters(suite)
        power(suite)
    }

    private static func card<Block: PanelBlock>(_ type: Block.Type, _ suite: TestSuite) {
        let all = Array(Block.allCases), config = PanelConfigItem.all(in: Block.section)
        suite.expect(all.allSatisfy { $0.config != nil && !$0.symbol.isEmpty }
                     && Set(Block.settingKeys.dropFirst())
                        == Set(config.map(\.key) + config.compactMap(\.otherOption?.key)),
                     "Settings and the \(Block.section.rawValue) card hide the same parts")
        Block.settingKeys.forEach { UserDefaults.standard.set(false, forKey: $0) }
        Block.resetPanelDefaults()
        suite.expect(Block.settingKeys.dropFirst().allSatisfy {
            UserDefaults.standard.bool(forKey: $0) == Defaults.registeredDefaults[$0] as? Bool
        }, "resetting the \(Block.section.rawValue) card brings back what it starts with")

        let usable = all.filter(\.isAvailable)
        all.forEach { $0.visibility.wrappedValue = true }
        suite.expect(Block.listed(editing: false) == usable && Block.listed(editing: true) == usable,
                     "the \(Block.section.rawValue) card shows its parts in the usual order")
        guard let last = usable.last, let first = usable.first else { return }
        PanelLayout.setItemOrder([last], key: Block.orderKey)
        last.visibility.wrappedValue = false
        suite.expect(Block.listed(editing: true).first == last && Block.listed(editing: false) == usable.dropLast(),
                     "a hidden part can be brought back only while the card is edited")
        suite.expect(!Block.listed(editing: true) { $0 != first }.contains(first)
                     && Block.listed(editing: true) { $0 != last }.contains(last),
                     "a part with nothing to say leaves, unless it is hidden")
        Block.resetPanelDefaults()
    }

    private static func meters(_ suite: TestSuite) {
        typealias Block = SystemSection.Block
        func set(cpu: Bool = true, gpu: Bool = true, shows: (cpu: Bool, gpu: Bool) = (true, true)) {
            UserDefaults.standard.set(cpu, forKey: AppFeature.monitorCPU.availabilityKey)
            UserDefaults.standard.set(gpu, forKey: AppFeature.monitorGPU.availabilityKey)
            SystemSection.Meter.cpu.visibility.wrappedValue = shows.cpu
            SystemSection.Meter.gpu.visibility.wrappedValue = shows.gpu
        }
        defer { set() }
        set(shows: (false, true))
        suite.expect(Block.listed(editing: false).contains(.usage), "hardware usage stays for the GPU alone")
        set(shows: (false, false))
        suite.expect(!Block.listed(editing: false).contains(.usage) && Block.listed(editing: true).contains(.usage)
                     && Block.usage.isShown(editing: true),
                     "it goes with the last of the two, and editing still lists both")
        set(cpu: false, shows: (true, false))
        suite.expect(!Block.listed(editing: false).contains(.usage) && SystemSection.Meter.available == [.gpu]
                     && Block.listed(editing: true).contains(.temps),
                     "a metric that is off in the hub doesn't count")
        set(cpu: false, gpu: false)
        suite.expect(!Block.listed(editing: true).contains { $0 == .usage || $0 == .temps },
                     "without both, usage and temperatures leave the card")
    }

    private static func power(_ suite: TestSuite) {
        typealias Block = PowerSection.Block
        typealias Change = (inout SystemSnapshot, inout PowerReading, inout BatteryTelemetry) -> Void
        func reported(_ change: Change) -> Set<Block> {
            var snapshot = SystemSnapshot(), power = PowerReading()
            var battery = BatteryTelemetry(properties: [:], smc: nil)
            change(&snapshot, &power, &battery)
            power.battery = power.hasBattery ? battery : nil
            snapshot.power = power
            let section = PowerSection(snapshotOverride: snapshot)
            return Set(Block.allCases.filter(section.isReported))
        }
        func adapter(_ change: (inout PowerReading) -> Void) -> Set<Block> {
            reported { _, power, _ in
                power.externalConnected = true
                change(&power)
            }
        }
        suite.expect(reported { _, _, _ in }.isEmpty, "a Mac that reports nothing gets the short note")
        suite.expect(reported { _, power, _ in power.healthPercent = 90 }.isEmpty,
                     "health alone, without a battery or a reading, is not enough")
        suite.expect(reported { _, power, _ in (power.systemWatts, power.externalConnected) = (20, true) } == [.system],
                     "a desktop shows what it draws")
        suite.expect(adapter { $0.adapterMaxWatts = 96 } == [.adapter]
                     && adapter { $0.adapterWatts = 60 } == [.adapter]
                     && reported { _, power, _ in power.adapterMaxWatts = 96 }.isEmpty,
                     "the adapter shows while it is connected, with its rating or its reading")
        suite.expect(reported { _, power, battery in
            (power.hasBattery, power.adapterWatts, power.externalConnected) = (true, 60, true)
            battery.adapterPresent = false
        } == [.health], "the battery's own word on the adapter counts most, and a charging estimate is awaited")
        suite.expect(reported { _, power, _ in
            (power.hasBattery, power.batteryWatts, power.chargePercent) = (true, -9, 70)
        } == [.charge, .battery, .remaining, .health], "on battery there is always a time to show")
        suite.expect(reported { _, power, battery in
            (power.hasBattery, power.isCharging, power.externalConnected) = (true, true, true)
            battery.timeToFullMinutes = 40
        } == [.remaining, .health], "charging shows a time once there is one")
        suite.expect(reported { snapshot, _, _ in
            snapshot.batteryTemperature = 30
            snapshot.peripheralBatteries = [.init(id: "m", name: "Mouse", percent: 40, kind: .mouse)]
        } == [.temperature, .peripherals]
                     && reported { _, power, battery in
                        (power.hasBattery, power.isCharging) = (true, true)
                        battery.temperature = 30
                     }
                        == [.temperature, .health],
                     "temperature and other devices' batteries stand on their own")
    }
}
