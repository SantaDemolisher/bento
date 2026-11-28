// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Darwin
import Foundation

/// Bento: macOS's own charge limit (System Settings › Battery › Charge Limit),
/// the limiter on Apple silicon Macs without the old charge-inhibit SMC keys.
/// macOS 26+ keeps it in PowerUIAgent, reached through PowerUI's smart-charge
/// client; the `chargeLimit264` preference earlier builds wrote is no longer
/// read, so those writes held nothing. Only 80–100% are accepted.
enum MacOSChargeLimit {
    static let range = 80...100

    private typealias Alloc = @convention(c) (AnyClass, Selector) -> Unmanaged<AnyObject>?
    private typealias Initialize = @convention(c) (AnyObject, Selector, NSString) -> Unmanaged<AnyObject>?
    private typealias ReadByte = @convention(c) (AnyObject, Selector, OpaquePointer?) -> UInt8
    private typealias ReadWord = @convention(c) (AnyObject, Selector, OpaquePointer?) -> UInt64
    private typealias WriteByte = @convention(c) (AnyObject, Selector, UInt8, OpaquePointer?) -> Bool
    private typealias Toggle = @convention(c) (AnyObject, Selector, OpaquePointer?) -> Bool

    /// One client for the helper's life. Its references are deliberately
    /// never released: it is process-wide and a leak cannot over-release.
    private static let client: AnyObject? = {
        guard dlopen("/System/Library/PrivateFrameworks/PowerUI.framework/PowerUI", RTLD_NOW) != nil,
              let type = NSClassFromString("PowerUISmartChargeClient"),
              let allocMethod = class_getClassMethod(type, NSSelectorFromString("alloc")) else { return nil }
        let initSelector = NSSelectorFromString("initWithClientName:")
        guard class_getInstanceMethod(type, initSelector) != nil,
              let allocated = unsafeBitCast(method_getImplementation(allocMethod), to: Alloc.self)(
                type, NSSelectorFromString("alloc"))?.takeUnretainedValue(),
              let implementation = class_getMethodImplementation(type, initSelector) else { return nil }
        return unsafeBitCast(implementation, to: Initialize.self)(allocated, initSelector, "Bento" as NSString)?
            .takeUnretainedValue()
    }()

    static var isAvailable: Bool { client.map { responds($0, "setMCLLimit:error:") } ?? false }

    /// The limit in force, or nil when macOS has none (Charge Limit off).
    static func read() throws -> Int? {
        guard let client, responds(client, "isMCLCurrentlyEnabled:"), responds(client, "getMCLLimitWithError:")
            else { throw PowerControlFailure.unsupported }
        let enabled = call(client, "isMCLCurrentlyEnabled:", as: ReadWord.self) { $0(client, $1, nil) }
        guard enabled != 0 else { return nil }
        let value = Int(call(client, "getMCLLimitWithError:", as: ReadByte.self) { $0(client, $1, nil) })
        guard range.contains(value) else { throw PowerControlFailure.telemetry }
        return value
    }

    /// Sets the limit, switching macOS's limiter on first if needed; nil
    /// switches it off again, which is how an "off" original is restored.
    static func write(_ value: Int?) throws {
        guard let client, isAvailable else { throw PowerControlFailure.unsupported }
        guard let value else {
            guard call(client, "disableMCL:", as: Toggle.self, { $0(client, $1, nil) }) else {
                throw PowerControlFailure.writeFailed
            }
            return
        }
        guard range.contains(value), let byte = UInt8(exactly: value) else { throw PowerControlFailure.invalidRequest }
        if try read() == nil, !call(client, "enableMCL:", as: Toggle.self, { $0(client, $1, nil) }) {
            throw PowerControlFailure.writeFailed
        }
        guard call(client, "setMCLLimit:error:", as: WriteByte.self, { $0(client, $1, byte, nil) }) else {
            throw PowerControlFailure.writeFailed
        }
    }

    private static func responds(_ client: AnyObject, _ name: String) -> Bool {
        class_getInstanceMethod(object_getClass(client), NSSelectorFromString(name)) != nil
    }

    private static func call<F, R>(_ client: AnyObject, _ name: String, as type: F.Type,
                                   _ body: (F, Selector) -> R) -> R {
        let selector = NSSelectorFromString(name)
        let implementation = class_getMethodImplementation(object_getClass(client), selector)
        return body(unsafeBitCast(implementation, to: type), selector)
    }
}
