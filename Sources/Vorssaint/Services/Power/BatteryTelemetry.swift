// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation
import IOKit

struct BatteryTelemetry: Equatable {
    var charge: Int?
    var rawCharge: Int?
    var temperature: Double?
    var designCapacity: Int?
    var fullCapacity: Int?
    var designCycles: Int?
    var manufactureDate: Date?
    var timeToFullMinutes: Int?
    var adapterName: String?
    var adapterPresent: Bool
    var isFull: Bool

    init(properties: [String: Any], smc: SMCClient?) {
        let battery = properties["BatteryData"] as? [String: Any] ?? [:]
        func number(_ key: String) -> Int? {
            (properties[key] as? NSNumber ?? battery[key] as? NSNumber)?.intValue
        }
        func percent(_ current: Int?, _ maximum: Int?) -> Int? {
            guard let current, current >= 0, let maximum, maximum > 0 else { return nil }
            return Int((100 * Double(current) / Double(maximum)).rounded().clamped(to: 0...100))
        }
        func smcValue(_ name: String) -> Double? {
            guard let key = smc?.key(named: name) else { return nil }
            return smc?.readValue(key)
        }

        charge = percent(number("CurrentCapacity"), number("MaxCapacity"))
        rawCharge = percent(number("AppleRawCurrentCapacity"), number("AppleRawMaxCapacity"))
        if let raw = smcValue("BRSC"), (0...100).contains(raw) { rawCharge = Int(raw.rounded()) }
        let temperatures = ["TB0T", "TB1T", "TB2T"].compactMap(smcValue)
        temperature = temperatures.filter { (1...100).contains($0) }.max()
            ?? ["VirtualTemperature", "Temperature"].compactMap(number)
                .map { Double($0) / 100 }.first { (1...100).contains($0) }
        designCapacity = number("DesignCapacity").flatMap { $0 > 0 ? $0 : nil }
        fullCapacity = (number("FullChargeCapacity") ?? number("AppleRawMaxCapacity")
                        ?? number("NominalChargeCapacity")).flatMap { $0 > 0 ? $0 : nil }
        designCycles = number("DesignCycleCount9C").flatMap { $0 > 0 ? $0 : nil }
        manufactureDate = number("ManufactureDate").flatMap(Self.decodeManufactureDate)
        timeToFullMinutes = ["AvgTimeToFull", "InstantTimeToFull", "TimeRemaining"]
            .compactMap(number).first { (1..<0xffff).contains($0) }
        let adapter = properties["AdapterDetails"] as? [String: Any]
        adapterName = adapter?["Description"] as? String ?? adapter?["Name"] as? String
        adapterPresent = Self.adapterPresent(wattage: smcValue("AC-W"), properties: properties)
        isFull = properties["FullyCharged"] as? Bool == true || charge == 100
    }

    static func adapterPresent(wattage: Double?, properties: [String: Any]) -> Bool {
        if let wattage, wattage > 0 { return true }
        if wattage == -1 { return false }
        return properties["AppleRawExternalConnected"] as? Bool == true
            || properties["ExternalConnected"] as? Bool == true
    }

    static func read(smc: SMCClient?) -> Self? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var properties: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &properties, kCFAllocatorDefault, 0) == kIOReturnSuccess,
              let dictionary = properties?.takeRetainedValue() as? [String: Any],
              dictionary["BatteryInstalled"] as? Bool != false else { return nil }
        return Self(properties: dictionary, smc: smc)
    }

    // Smart Battery Data encodes year since 1980, month and day in 16 bits.
    static func decodeManufactureDate(_ packed: Int) -> Date? {
        guard (1...0xffff).contains(packed) else { return nil }
        let day = packed & 31
        let month = (packed >> 5) & 15
        let year = (packed >> 9) + 1980
        guard (1...31).contains(day), (1...12).contains(month), (2000...2100).contains(year) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let components = DateComponents(year: year, month: month, day: day)
        guard let date = calendar.date(from: components),
              calendar.component(.day, from: date) == day else { return nil }
        return date
    }
}

private extension Double {
    func clamped(to limits: ClosedRange<Double>) -> Double {
        min(limits.upperBound, max(limits.lowerBound, self))
    }
}

extension PowerControlCapabilities {
    static func detect(smc: SMCClient?, hasBattery: Bool) -> Self {
        guard hasBattery else { return Self() }
        func hasByte(_ key: String) -> Bool { smc?.key(named: key)?.dataSize == 1 }
        let backend: ChargeBackend?
        if hasByte("CH0B") || hasByte("CH0C") { backend = .smc }
        else if hasByte("BCLM") { backend = .intel }
        else if #available(macOS 26, *) { backend = .native }
        else { backend = nil }
        return Self(backend: backend,
                    canDischarge: backend != nil && backend != .intel && (hasByte("CH0I") || hasByte("CHIE")),
                    magSafeLED: hasByte("ACLC"))
    }
}
