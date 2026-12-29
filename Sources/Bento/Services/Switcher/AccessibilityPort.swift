// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import ApplicationServices
import Foundation

@_silgen_name("_AXUIElementGetWindow")
private func _AXUIElementGetWindow(_ element: AXUIElement,
                                   _ windowID: UnsafeMutablePointer<CGWindowID>) -> AXError

/// The Accessibility requests the switcher sends to other apps. Tests swap in
/// a simulated desktop that answers them.
struct AccessibilityPort {
    static var current = AccessibilityPort()

    var isTrusted: () -> Bool = { AXIsProcessTrusted() }
    /// The remembered answer, for code that runs once per key: a live round
    /// trip to the privacy service is too heavy there.
    var isGranted: () -> Bool = { Permissions.shared.accessibility }
    var uptime: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    var pid: (AXUIElement) -> pid_t? = { element in
        var pid: pid_t = 0
        return AXUIElementGetPid(element, &pid) == .success ? pid : nil
    }
    var windowID: (AXUIElement) -> (error: AXError, id: CGWindowID) = { element in
        var id: CGWindowID = 0
        return (_AXUIElementGetWindow(element, &id), id)
    }
    var read: (AXUIElement, String) -> (error: AXError, value: CFTypeRef?) = { element, attribute in
        var value: CFTypeRef?
        return (AXUIElementCopyAttributeValue(element, attribute as CFString, &value), value)
    }
    /// Supported values survive when an optional attribute (commonly
    /// AXFullScreen) is absent; stopping at the first error would discard them.
    var readAll: (AXUIElement, [String]) -> (error: AXError, values: [Any]) = { element, attributes in
        var values: CFArray?
        let error = AXUIElementCopyMultipleAttributeValues(element, attributes as CFArray, [], &values)
        return (error, values as? [Any] ?? [])
    }
    var write: (AXUIElement, String, CFTypeRef) -> AXError = { AXUIElementSetAttributeValue($0, $1 as CFString, $2) }
    var perform: (AXUIElement, String) -> AXError = { AXUIElementPerformAction($0, $1 as CFString) }
    var setTimeout: (AXUIElement, Float) -> AXError = { AXUIElementSetMessagingTimeout($0, $1) }
    var makeObserver: (pid_t, AXObserverCallback) -> (error: AXError, observer: AXObserver?) = { pid, callback in
        var observer: AXObserver?
        return (AXObserverCreate(pid, callback, &observer), observer)
    }
    var observe: (AXObserver, AXUIElement, String, UnsafeMutableRawPointer?) -> AXError = {
        AXObserverAddNotification($0, $1, $2 as CFString, $3)
    }
    var stopObserving: (AXObserver, AXUIElement, String) -> Void = {
        AXObserverRemoveNotification($0, $1, $2 as CFString)
    }
    /// Builds an element from a private token; nil when macOS lacks the symbol.
    var remoteElement: ((CFData) -> AXUIElement?)? = {
        typealias Function = @convention(c) (CFData) -> Unmanaged<AXUIElement>?
        guard let create: Function = DesktopPort.load("_AXUIElementCreateWithRemoteToken") else { return nil }
        return { create($0)?.takeRetainedValue() }
    }()
}

extension AXUIElement {
    var axPID: pid_t? { AccessibilityPort.current.pid(self) }
    var axRole: String? { axValue(kAXRoleAttribute) as? String }
    var axWindows: [AXUIElement] { axValue(kAXWindowsAttribute) as? [AXUIElement] ?? [] }

    /// The attribute's value, or nil when the app has none or does not answer.
    func axValue(_ attribute: String) -> CFTypeRef? {
        let (error, value) = AccessibilityPort.current.read(self, attribute)
        return error == .success ? value : nil
    }

    func axBool(_ attribute: String) -> Bool? { axValue(attribute) as? Bool }

    func axElement(_ attribute: String) -> AXUIElement? {
        guard let value = axValue(attribute), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    @discardableResult
    func axSet(_ attribute: String, _ value: CFTypeRef) -> Bool {
        AccessibilityPort.current.write(self, attribute, value) == .success
    }

    @discardableResult
    func axPerform(_ action: String) -> Bool { AccessibilityPort.current.perform(self, action) == .success }

    /// Caps how long the next requests wait for an app that is not servicing
    /// its run loop. The timeout belongs to this exact element.
    @discardableResult
    func axTimeout(_ seconds: Float) -> Bool { AccessibilityPort.current.setTimeout(self, seconds) == .success }
}
