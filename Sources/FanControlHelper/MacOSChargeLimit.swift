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
    /// `NSError **`: the error comes back autoreleased, so it is only read.
    private typealias ErrorOut = UnsafeMutablePointer<Unmanaged<NSError>?>
    private typealias ReadByte = @convention(c) (AnyObject, Selector, ErrorOut?) -> UInt8
    private typealias ReadWord = @convention(c) (AnyObject, Selector, ErrorOut?) -> UInt64
    private typealias WriteByte = @convention(c) (AnyObject, Selector, UInt8, ErrorOut?) -> Bool
    private typealias Toggle = @convention(c) (AnyObject, Selector, ErrorOut?) -> Bool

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
    /// Any error throws: a failed read must never pass for "off", or the
    /// journal would later switch the user's own limit off.
    static func read() throws -> Int? {
        guard let client, responds(client, "isMCLCurrentlyEnabled:"), responds(client, "getMCLLimitWithError:")
            else { throw PowerControlFailure.unsupported }
        var error: Unmanaged<NSError>?
        let enabled = call(client, "isMCLCurrentlyEnabled:", as: ReadWord.self) { $0(client, $1, &error) }
        guard error == nil else { throw PowerControlFailure.telemetry }
        guard enabled != 0 else { return nil }
        let value = Int(call(client, "getMCLLimitWithError:", as: ReadByte.self) { $0(client, $1, &error) })
        guard error == nil else { throw PowerControlFailure.telemetry }
        guard range.contains(value) else { throw PowerControlFailure.telemetry }
        return value
    }

    private static func succeeded(_ client: AnyObject, _ name: String) -> Bool {
        guard responds(client, name) else { return false }
        var error: Unmanaged<NSError>?
        let ok = call(client, name, as: Toggle.self) { $0(client, $1, &error) }
        return ok && error == nil
    }

    /// Sets the limit, switching macOS's limiter on first if needed; nil
    /// switches it off again, which is how an "off" original is restored.
    static func write(_ value: Int?) throws {
        guard let client, isAvailable else { throw PowerControlFailure.unsupported }
        guard let value else {
            guard succeeded(client, "disableMCL:") else { throw PowerControlFailure.writeFailed }
            try settle { $0 == nil }
            return
        }
        guard range.contains(value), let byte = UInt8(exactly: value) else { throw PowerControlFailure.invalidRequest }
        let enabledHere = try read() == nil
        if enabledHere, !succeeded(client, "enableMCL:") { throw PowerControlFailure.writeFailed }
        var error: Unmanaged<NSError>?
        let set = call(client, "setMCLLimit:error:", as: WriteByte.self) { $0(client, $1, byte, &error) }
        do {
            guard set, error == nil else { throw PowerControlFailure.writeFailed }
            try settle { $0 == value }
        } catch {
            // Never leave macOS's limiter on when the user had it off.
            if enabledHere { _ = succeeded(client, "disableMCL:") }
            throw error
        }
    }

    /// PowerUIAgent may apply a change a moment after accepting it; wait
    /// briefly so the caller's read-back sees the new state.
    private static func settle(_ done: (Int?) -> Bool) throws {
        for attempt in 0..<10 {
            if let current = try? Optional(read()), done(current) { return }
            if attempt < 9 { usleep(50_000) }
        }
        throw PowerControlFailure.writeFailed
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
