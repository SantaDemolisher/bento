// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import IOKit.hid

struct HomeMouseColor: Equatable, Sendable {
    var red: UInt8
    var green: UInt8
    var blue: UInt8

    static let black = Self(red: 0, green: 0, blue: 0)

    init(red: UInt8, green: UInt8, blue: UInt8) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    init?(hex: String) {
        let text = hex.hasPrefix("#") ? hex.dropFirst() : hex[...]
        guard text.utf8.count == 6, text.utf8.allSatisfy({
            (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0)
        }), let value = UInt32(text, radix: 16) else { return nil }
        self.init(red: UInt8(value >> 16), green: UInt8(truncatingIfNeeded: value >> 8),
                  blue: UInt8(truncatingIfNeeded: value))
    }

    var hex: String { String(format: "#%02X%02X%02X", red, green, blue) }
}

/// HyperX Pulsefire Haste direct mode expires naturally when reports stop.
/// Keep the session alive only while a routine owns it.
final class HomeMouseLight: @unchecked Sendable {
    private static let vendor = 0x03f0
    private static let product = 0x0f8f
    private let queue = DispatchQueue(label: "bento.home.mouse-light")
    private var timer: DispatchSourceTimer?
    private var device: MouseConnection?
    private var frames = HomeMouseLight.packets()
    private var retryAt: TimeInterval = 0

    /// Bento: automation — whether the mouse is attached, by its USB vendor
    /// and product. Reads the I/O Registry only; opens nothing.
    static func isConnected() -> Bool {
        for className in [kIOHIDDeviceKey, "IOUSBHostDevice"] {
            guard let matching = IOServiceMatching(className) as NSMutableDictionary? else { continue }
            if className == kIOHIDDeviceKey {
                matching[kIOHIDVendorIDKey] = vendor
                matching[kIOHIDProductIDKey] = product
            } else {
                matching["idVendor"] = vendor
                matching["idProduct"] = product
            }
            var iterator: io_iterator_t = 0
            guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else { continue }
            defer { IOObjectRelease(iterator) }
            let service = IOIteratorNext(iterator)
            if service != 0 {
                IOObjectRelease(service)
                return true
            }
        }
        return false
    }

    func start(color: HomeMouseColor = .black) async -> Bool {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                let frames = Self.packets(color: color)
                if let device, device.write(frames) {
                    self.frames = frames
                    continuation.resume(returning: true)
                    return
                }
                self.device = nil
                guard let connection = MouseConnection.open(frames: frames) else {
                    continuation.resume(returning: false)
                    return
                }
                device = connection
                self.frames = frames
                if timer == nil {
                    let timer = DispatchSource.makeTimerSource(queue: queue)
                    timer.schedule(deadline: .now() + .milliseconds(40), repeating: .milliseconds(40),
                                   leeway: .milliseconds(5))
                    timer.setEventHandler { [weak self] in self?.refresh() }
                    self.timer = timer
                    timer.resume()
                }
                continuation.resume(returning: true)
            }
        }
    }

    /// The existing timer will also resend this color after a disconnect.
    func restore(color: HomeMouseColor) async {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                frames = Self.packets(color: color)
                refresh()
                continuation.resume()
            }
        }
    }

    func stop() async {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                releaseConnection()
                continuation.resume()
            }
        }
    }

    private func refresh() {
        if let device, device.write(frames) { return }
        device = nil
        let now = ProcessInfo.processInfo.systemUptime
        guard now >= retryAt else { return }
        device = MouseConnection.open(frames: frames)
        retryAt = now + 1
    }

    private func releaseConnection() {
        timer?.cancel()
        timer = nil
        device = nil
        retryAt = 0
    }

    static func packets(color rgb: HomeMouseColor = .black) -> [[UInt8]] {
        var setup = [UInt8](repeating: 0, count: 64)
        setup[0] = 0x04
        setup[1] = 0xf2
        setup[7] = 0x02
        var color = [UInt8](repeating: 0, count: 64)
        color[0] = 0x81
        color[1] = rgb.red
        color[2] = rgb.green
        color[3] = rgb.blue
        color[7] = 0x02
        return [setup, color]
    }

    private final class MouseConnection {
        typealias Send = ([UInt8]) -> Bool
        let send: Send
        let close: () -> Void

        init(send: @escaping Send, close: @escaping () -> Void) {
            self.send = send
            self.close = close
        }

        deinit { close() }

        func write(_ frames: [[UInt8]]) -> Bool { frames.allSatisfy(send) }

        static func open(frames: [[UInt8]]) -> MouseConnection? {
            let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
            IOHIDManagerSetDeviceMatching(manager, [
                kIOHIDVendorIDKey: vendor, kIOHIDProductIDKey: product
            ] as CFDictionary)
            let devices = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> ?? []
            for device in devices {
                let size = IOHIDDeviceGetProperty(device, kIOHIDMaxFeatureReportSizeKey as CFString) as? Int ?? 0
                guard size == 64,
                      IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess
                else { continue }
                let connection = MouseConnection(send: { packet in
                    IOHIDDeviceSetReport(device, kIOHIDReportTypeFeature, 0, packet, packet.count) == kIOReturnSuccess
                }, close: { IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone)) })
                if connection.write(frames) { return connection }
            }
            guard let connection = openUSB(), connection.write(frames) else { return nil }
            return connection
        }

        // Karabiner can hold the HID interface exclusively. The owner's
        // Lights Out installation already uses libusb for this device.
        private static func openUSB() -> MouseConnection? {
            typealias Initialize = @convention(c) (UnsafeMutablePointer<OpaquePointer?>) -> Int32
            typealias Exit = @convention(c) (OpaquePointer?) -> Void
            typealias Open = @convention(c) (OpaquePointer?, UInt16, UInt16) -> OpaquePointer?
            typealias Close = @convention(c) (OpaquePointer) -> Void
            typealias Transfer = @convention(c) (OpaquePointer, UInt8, UInt8, UInt16, UInt16,
                                                  UnsafeMutablePointer<UInt8>, UInt16, UInt32) -> Int32
            let bundled = Bundle.main.privateFrameworksURL?.appendingPathComponent("libBentoUSB.dylib").path
            let paths = [bundled, "/opt/homebrew/opt/libusb/lib/libusb-1.0.0.dylib"].compactMap { $0 }
            guard let library = paths.lazy.compactMap({ dlopen($0, RTLD_NOW | RTLD_LOCAL) }).first else { return nil }
            func symbol<T>(_ name: String, as type: T.Type) -> T? {
                dlsym(library, name).map { unsafeBitCast($0, to: T.self) }
            }
            guard let initialize = symbol("libusb_init", as: Initialize.self),
                  let exit = symbol("libusb_exit", as: Exit.self),
                  let open = symbol("libusb_open_device_with_vid_pid", as: Open.self),
                  let close = symbol("libusb_close", as: Close.self),
                  let transfer = symbol("libusb_control_transfer", as: Transfer.self) else {
                dlclose(library)
                return nil
            }
            var context: OpaquePointer?
            guard initialize(&context) == 0 else {
                dlclose(library)
                return nil
            }
            guard let handle = open(context, UInt16(vendor), UInt16(product)) else {
                exit(context)
                dlclose(library)
                return nil
            }
            return MouseConnection(send: { packet in
                var bytes = packet
                let length = UInt16(bytes.count)
                return transfer(handle, 0x21, 0x09, 0x0300, 0, &bytes, length, 200) == Int32(length)
            }, close: {
                close(handle)
                exit(context)
                dlclose(library)
            })
        }
    }
}
