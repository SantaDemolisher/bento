// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation
import IOKit.pwr_mgt

/// Only these fixed targets can be used by a charging lease or its journal.
enum PowerHardwareSetting: String, Codable, CaseIterable {
    case inhibitB = "CH0B", inhibitC = "CH0C"
    case adapterCut = "CH0I", alternateAdapterCut = "CHIE"
    case intelLimit = "BCLM", magSafeLED = "ACLC"
    case nativeSystem, nativeRoot
    /// Bento: macOS's own charge limit, through `MacOSChargeLimit`. The two
    /// preference targets above stay so an older journal can still restore.
    case macOSLimit = "MCL"

    var nativeUser: CFString? {
        switch self {
        case .nativeSystem: return kCFPreferencesAnyUser
        case .nativeRoot: return kCFPreferencesCurrentUser
        default: return nil
        }
    }
}

enum PowerHardwareValue: Codable, Equatable {
    case absent
    case integer(Int)
}

final class PowerHardware {
    private let smc: SMCClient?
    private let keys: [PowerHardwareSetting: SMCClient.Key]
    private var assertion: IOPMAssertionID = 0
    private static let domain = "com.apple.smartcharging" as CFString
    private static let key = "chargeLimit264" as CFString

    init() {
        let smc = SMCClient()
        self.smc = smc
        keys = Dictionary(uniqueKeysWithValues: PowerHardwareSetting.allCases.compactMap { setting in
            guard setting.nativeUser == nil, setting != .macOSLimit, let key = smc?.key(named: setting.rawValue),
                  key.dataSize == 1 else { return nil }
            return (setting, key)
        })
    }

    var capabilities: PowerControlCapabilities {
        .detect(smc: smc, hasBattery: sample() != nil)
    }

    var dischargeSetting: PowerHardwareSetting? {
        if keys[.adapterCut] != nil { return .adapterCut }
        if keys[.alternateAdapterCut] != nil { return .alternateAdapterCut }
        return nil
    }

    func sample() -> BatteryTelemetry? { BatteryTelemetry.read(smc: smc) }

    func read(_ setting: PowerHardwareSetting) throws -> PowerHardwareValue {
        if setting == .macOSLimit { return try MacOSChargeLimit.read().map { .integer($0) } ?? .absent }
        if let user = setting.nativeUser {
            guard CFPreferencesSynchronize(Self.domain, user, kCFPreferencesAnyHost) else {
                throw PowerControlFailure.writeFailed
            }
            guard let value = CFPreferencesCopyValue(Self.key, Self.domain, user, kCFPreferencesAnyHost)
                else { return .absent }
            guard let number = value as? NSNumber else { throw PowerControlFailure.unsupported }
            return .integer(number.intValue)
        }
        guard let key = keys[setting], let value = smc?.readBytes(key)?.first else {
            throw PowerControlFailure.telemetry
        }
        return .integer(Int(value))
    }

    func write(_ value: PowerHardwareValue, to setting: PowerHardwareSetting) throws {
        if setting == .macOSLimit {
            switch value {
            case .absent: try MacOSChargeLimit.write(nil)
            case let .integer(limit): try MacOSChargeLimit.write(limit)
            }
            return
        }
        if let user = setting.nativeUser {
            let number: NSNumber?
            switch value {
            case .absent: number = nil
            case let .integer(value): number = NSNumber(value: value)
            }
            CFPreferencesSetValue(Self.key, number, Self.domain, user, kCFPreferencesAnyHost)
            let synced = CFPreferencesSynchronize(Self.domain, user, kCFPreferencesAnyHost)
            CFNotificationCenterPostNotification(
                CFNotificationCenterGetDarwinNotifyCenter(),
                CFNotificationName("com.apple.smartcharging.defaultschanged" as CFString), nil, nil, true)
            guard synced else { throw PowerControlFailure.writeFailed }
            return
        }
        guard let key = keys[setting], let smc, case let .integer(integer) = value,
              let byte = UInt8(exactly: integer) else { throw PowerControlFailure.invalidRequest }
        try smc.writeBytes([byte], to: key)
    }

    func values(for request: PowerControlRequest, backend: ChargeBackend) -> [(PowerHardwareSetting, PowerHardwareValue)] {
        var settings: [(PowerHardwareSetting, PowerHardwareValue)] = []
        switch backend {
        case .smc:
            for key in [PowerHardwareSetting.inhibitB, .inhibitC] where keys[key] != nil {
                settings.append((key, .integer(request.inhibitCharging ? 2 : 0)))
            }
        case .native:
            settings.append((.macOSLimit, Self.macOSLimit(for: request)))
        case .intel:
            settings.append((.intelLimit, .integer(request.ceiling)))
        }
        if request.discharge, let cut = dischargeSetting {
            settings.append((cut, .integer(cut == .adapterCut ? 1 : 8)))
        }
        if let led = request.led, led != .system, keys[.magSafeLED] != nil {
            settings.append((.magSafeLED, .integer(Int(led.rawValue))))
        }
        return settings
    }

    /// Off during a discharge: a limit that is on when the cut-off ends can
    /// keep the adapter disconnected for minutes.
    static func macOSLimit(for request: PowerControlRequest) -> PowerHardwareValue {
        request.discharge ? .absent : macOSLimit(for: request.ceiling)
    }

    /// macOS holds 80–99% and turns its limit off at 100%. Asking for 100
    /// never reads back, so the write fails and Bento keeps retrying it. A
    /// lower ceiling holds at the floor.
    static func macOSLimit(for ceiling: Int) -> PowerHardwareValue {
        ceiling >= MacOSChargeLimit.range.upperBound
            ? .absent : .integer(max(MacOSChargeLimit.range.lowerBound, ceiling))
    }

    /// Bento: macOS's own view. `adapterPresent` stays true during a cut-off.
    var macOSSeesAdapter: Bool {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return false }
        defer { IOObjectRelease(service) }
        return IORegistryEntryCreateCFProperty(service, "ExternalConnected" as CFString,
                                               kCFAllocatorDefault, 0)?.takeRetainedValue() as? Bool == true
    }

    /// Waits up to 1.5 s, well under the app's 4-second reply timeout.
    func waitForAdapter() {
        for _ in 0..<15 where !macOSSeesAdapter { usleep(100_000) }
    }

    func keepAwake(_ enabled: Bool) throws {
        if !enabled, assertion != 0 {
            IOPMAssertionRelease(assertion)
            assertion = 0
        } else if enabled, assertion == 0 {
            let result = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
                                                   IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                   "Bento battery maintenance" as CFString, &assertion)
            guard result == kIOReturnSuccess else {
                assertion = 0
                throw PowerControlFailure.writeFailed
            }
        }
    }

    static func setLowPowerMode(_ enabled: Bool, scope: PowerModeScope) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = [scope.pmsetFlag, "lowpowermode", enabled ? "1" : "0"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        do {
            try process.run()
            guard finished.wait(timeout: .now() + 3) == .success else {
                if process.isRunning { process.terminate() }
                return false
            }
            return process.terminationStatus == 0
        } catch {
            return false
        }
    }
}
