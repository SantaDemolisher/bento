// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import ApplicationServices
import CoreGraphics
import Foundation

/// Resolves an Accessibility window element to its WindowServer id and vice versa.
enum AXWindowResolver {
    static let remoteElementIDLimit: UInt64 = 3_000
    static let remoteLookupBudget: TimeInterval = 0.15

    static func windowID(for element: AXUIElement) -> CGWindowID? {
        let (error, id) = AccessibilityPort.current.windowID(element)
        return error == .success && id != 0 ? id : nil
    }

    /// Resolves the Accessibility element representing `windowID` within
    /// `axApp`. Passing `pid` also searches the app's unpublished windows.
    static func element(for windowID: CGWindowID, in axApp: AXUIElement, pid: pid_t? = nil) -> AXUIElement? {
        guard windowID != 0, let owner = axApp.axPID, isAnotherApp(owner), pid == nil || pid == owner
        else { return nil }
        // A child reports its containing window's id too, so the role decides.
        func isTarget(_ candidate: AXUIElement) -> Bool {
            candidate.axTimeout(0.35) && self.windowID(for: candidate) == windowID && candidate.axRole == kAXWindowRole
        }
        if let window = axApp.axWindows.first(where: isTarget) { return window }
        for attribute in [kAXMainWindowAttribute, kAXFocusedWindowAttribute] {
            if let window = axApp.axElement(attribute), isTarget(window) { return window }
        }
        guard let pid, let window = elementsOnHiddenSpace(windowIDs: [windowID], pid: pid)[windowID],
              window.axTimeout(0.35) else { return nil }
        return window
    }

    /// A pointer callback cannot pay an ordinary timeout for every published
    /// window.
    static func publishedElement(for windowID: CGWindowID, in axApp: AXUIElement,
                                 deadline: TimeInterval) -> AXUIElement? {
        guard windowID != 0, deadline.isFinite, let owner = axApp.axPID, isAnotherApp(owner) else { return nil }
        for attribute in [kAXWindowsAttribute, kAXMainWindowAttribute, kAXFocusedWindowAttribute] {
            guard prepareForRequest(axApp, deadline: deadline) else { return nil }
            let (error, value) = AccessibilityPort.current.read(axApp, attribute)
            if error == .cannotComplete { return nil }
            guard error == .success, let value else { continue }
            let candidates = value as? [AXUIElement]
                ?? (CFGetTypeID(value) == AXUIElementGetTypeID() ? [value as! AXUIElement] : [])
            for candidate in candidates {
                let answer = identify(candidate, among: [windowID], deadline: deadline)
                guard answer != .noAnswer, AccessibilityPort.current.uptime() < deadline else { return nil }
                if case .window = answer { return candidate }
            }
        }
        return nil
    }

    /// Finds exact AXWindow roots in one bounded scan per app.
    static func elementsOnHiddenSpace(windowIDs: Set<CGWindowID>, pid: pid_t,
                                      budget: TimeInterval = remoteLookupBudget,
                                      isCancelled: () -> Bool = { false }) -> [CGWindowID: AXUIElement] {
        var wanted = windowIDs.subtracting([0])
        guard let remoteElement = AccessibilityPort.current.remoteElement, !wanted.isEmpty,
              budget.isFinite, budget > 0, isAnotherApp(pid) else { return [:] }
        let deadline = AccessibilityPort.current.uptime() + budget
        var found: [CGWindowID: AXUIElement] = [:]
        var token = Data(count: 20)
        for elementID in 0..<remoteElementIDLimit {
            guard !isCancelled(), AccessibilityPort.current.uptime() < deadline else { break }
            token.withUnsafeMutableBytes { bytes in
                bytes.storeBytes(of: pid, toByteOffset: 0, as: pid_t.self)
                bytes.storeBytes(of: Int32(0), toByteOffset: 4, as: Int32.self)
                bytes.storeBytes(of: Int32(0x636f_636f), toByteOffset: 8, as: Int32.self)
                bytes.storeBytes(of: elementID, toByteOffset: 12, as: UInt64.self)
            }
            guard let element = remoteElement(token as CFData) else { continue }
            switch identify(element, among: wanted, deadline: deadline, isCancelled: isCancelled) {
            case .noAnswer: return [:]
            case .notWanted: continue
            case .window(let id):
                found[id] = element
                wanted.remove(id)
                if wanted.isEmpty { return found }
            }
        }
        return found
    }

    private enum Identity: Equatable {
        case window(CGWindowID)
        case notWanted
        /// The app is not responding, so every further question would wait too.
        case noAnswer
    }

    /// Asks a candidate for its window id, and for its role only when the id is wanted.
    private static func identify(_ candidate: AXUIElement, among wanted: Set<CGWindowID>, deadline: TimeInterval,
                                 isCancelled: () -> Bool = { false }) -> Identity {
        guard !isCancelled(), prepareForRequest(candidate, deadline: deadline) else { return .notWanted }
        let (idError, id) = AccessibilityPort.current.windowID(candidate)
        if idError == .cannotComplete { return .noAnswer }
        guard idError == .success, wanted.contains(id), !isCancelled(),
              prepareForRequest(candidate, deadline: deadline) else { return .notWanted }
        let (roleError, role) = AccessibilityPort.current.read(candidate, kAXRoleAttribute)
        if roleError == .cannotComplete { return .noAnswer }
        return roleError == .success && role as? String == kAXWindowRole ? .window(id) : .notWanted
    }

    /// A zero timeout restores the global default, so an exhausted budget must
    /// skip the request.
    static func prepareForRequest(_ element: AXUIElement, deadline: TimeInterval) -> Bool {
        let timeout = Float(min(0.05, deadline - AccessibilityPort.current.uptime()))
        return timeout > 0 && element.axTimeout(timeout)
    }

    private static func isAnotherApp(_ pid: pid_t) -> Bool {
        pid > 0 && pid != ProcessInfo.processInfo.processIdentifier
    }
}
