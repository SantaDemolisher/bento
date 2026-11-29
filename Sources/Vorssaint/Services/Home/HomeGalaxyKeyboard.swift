// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import IOKit.hid

/// EPOMAKER Galaxy70 (QMK/VIA firmware), reached through the raw-HID interface
/// (usage page 0xFF60, usage 0x61, 32-byte reports) that its 2.4 GHz dongle exposes.
///
/// VIA: custom_set_value 0x07 / custom_get_value 0x08, channel 3 = RGB Matrix, value 1 = brightness.
/// These are the same commands Epomaker's own web driver uses to turn the LEDs on and off.
/// Nothing is saved to EEPROM, so a keyboard power cycle also restores the old brightness.
/// When the keyboard is asleep the dongle can't relay, so commands go unanswered (returns nil/false).
enum HomeGalaxyKeyboard {
    static func brightness() -> UInt8? {
        guard let r = transact([0x08, 0x03, 0x01]), r.count > 3 else { return nil }
        return r[3]
    }

    @discardableResult static func setBrightness(_ value: UInt8) -> Bool {
        transact([0x07, 0x03, 0x01, value]) != nil
    }

    static func restoreBrightness(_ value: UInt8, read: () -> UInt8? = brightness,
                                  write: (UInt8) -> Bool = setBrightness) -> Bool {
        guard let current = read() else { return false }
        return current != 0 || write(value)
    }

    private final class Reply {
        let command: UInt8
        var bytes: [UInt8]?
        init(_ command: UInt8) { self.command = command }
    }

    /// Bento: automation — whether the keyboard's raw-HID interface is
    /// attached, by the same match the commands use. Opens nothing.
    static func isConnected() -> Bool { matchingDevice() != nil }

    private static func matchingDevice() -> IOHIDDevice? {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(manager, [kIOHIDPrimaryUsagePageKey: 0xFF60, kIOHIDPrimaryUsageKey: 0x61] as CFDictionary)
        let devices = (IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>) ?? []
        return devices.first(where: { d in
            let product = IOHIDDeviceGetProperty(d, kIOHIDProductKey as CFString) as? String ?? ""
            let inSize = IOHIDDeviceGetProperty(d, kIOHIDMaxInputReportSizeKey as CFString) as? Int ?? 0
            return inSize == 32 && product.localizedCaseInsensitiveContains("galaxy")
        })
    }

    private static func transact(_ command: [UInt8], timeout: TimeInterval = 0.3, attempts: Int = 3) -> [UInt8]? {
        guard let device = matchingDevice() else { return nil }
        guard IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess else {
            return nil
        }
        defer { IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone)) }

        let reply = Reply(command[0])
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 64)
        defer { buffer.deallocate() }
        let context = Unmanaged.passUnretained(reply).toOpaque()
        IOHIDDeviceRegisterInputReportCallback(device, buffer, 64, { ctx, _, _, _, _, report, length in
            guard let ctx else { return }
            let reply = Unmanaged<Reply>.fromOpaque(ctx).takeUnretainedValue()
            let bytes = Array(UnsafeBufferPointer(start: report, count: length))
            if bytes.first == reply.command || bytes.first == 0xFF { reply.bytes = bytes }
        }, context)
        let runLoop: CFRunLoop = CFRunLoopGetCurrent()
        IOHIDDeviceScheduleWithRunLoop(device, runLoop, CFRunLoopMode.defaultMode.rawValue)
        defer { IOHIDDeviceUnscheduleFromRunLoop(device, runLoop, CFRunLoopMode.defaultMode.rawValue) }

        let packet = command + [UInt8](repeating: 0, count: 32 - command.count)
        for _ in 0..<attempts {
            guard IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, 0, packet, packet.count) == kIOReturnSuccess else { continue }
            let deadline = Date().addingTimeInterval(timeout)
            while reply.bytes == nil && Date() < deadline { CFRunLoopRunInMode(.defaultMode, 0.02, true) }
            if let bytes = reply.bytes { return bytes.first == 0xFF ? nil : bytes }  // 0xFF = id_unhandled
        }
        return nil
    }
}
