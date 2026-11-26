// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import IOKit.hid

/// HyperX Pulsefire Haste direct mode expires naturally when reports stop.
/// Keep the session alive only while a routine owns it.
final class HomeMouseLight: @unchecked Sendable {
    private static let vendor = 0x03f0
    private static let product = 0x0f8f
    private let queue = DispatchQueue(label: "bento.home.mouse-light")
    private var timer: DispatchSourceTimer?
    private var device: MouseConnection?

    func start() async -> Bool {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                if self.timer != nil {
                    continuation.resume(returning: true)
                    return
                }
                guard let connection = MouseConnection.open(), connection.darkFrame() else {
                    continuation.resume(returning: false)
                    return
                }
                self.device = connection
                let timer = DispatchSource.makeTimerSource(queue: self.queue)
                timer.schedule(deadline: .now() + .milliseconds(40), repeating: .milliseconds(40),
                               leeway: .milliseconds(5))
                timer.setEventHandler { [weak self] in
                    guard let self else { return }
                    if self.device?.darkFrame() != true { self.releaseConnection() }
                }
                self.timer = timer
                timer.resume()
                continuation.resume(returning: true)
            }
        }
    }

    func stop() {
        queue.sync { releaseConnection() }
    }

    private func releaseConnection() {
        timer?.cancel()
        timer = nil
        device = nil
    }

    static func packets() -> [[UInt8]] {
        var setup = [UInt8](repeating: 0, count: 64)
        setup[0] = 0x04
        setup[1] = 0xf2
        setup[7] = 0x02
        var color = [UInt8](repeating: 0, count: 64)
        color[0] = 0x81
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

        private static let frames = HomeMouseLight.packets()

        func darkFrame() -> Bool { Self.frames.allSatisfy(send) }

        static func open() -> MouseConnection? {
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
                if connection.darkFrame() { return connection }
            }
            return openUSB()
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
