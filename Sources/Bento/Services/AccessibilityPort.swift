// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import ApplicationServices
import Foundation

@_silgen_name("_AXUIElementGetWindow")
private func _AXUIElementGetWindow(_ element: AXUIElement,
                                   _ windowID: UnsafeMutablePointer<CGWindowID>) -> AXError

/// The Accessibility requests Bento sends to other apps. Tests swap in a
/// simulated desktop that answers them.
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
    var readParameterized: (AXUIElement, String, CFTypeRef) -> (error: AXError, value: CFTypeRef?) = {
        var value: CFTypeRef?
        return (AXUIElementCopyParameterizedAttributeValue($0, $1 as CFString, $2, &value), value)
    }
    var canWrite: (AXUIElement, String) -> Bool = { element, attribute in
        var settable = DarwinBoolean(false)
        let answer = AXUIElementIsAttributeSettable(element, attribute as CFString, &settable)
        return answer == .success && settable.boolValue
    }
    var elementAt: (AXUIElement, CGPoint) -> AXUIElement? = { root, point in
        var element: AXUIElement?
        let error = AXUIElementCopyElementAtPosition(root, Float(point.x), Float(point.y), &element)
        return error == .success ? element : nil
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
    /// An app's own element. A hung app holds each request only for `timeout`.
    static func app(_ pid: pid_t, timeout: Float = 0.35) -> AXUIElement {
        let app = AXUIElementCreateApplication(pid)
        app.axTimeout(timeout)
        return app
    }

    /// What is under a point on any app's screen, in top-left coordinates. It
    /// sets no timeout on the system-wide element: there one is the default
    /// for every question this process asks, whoever asks it (#938).
    static func under(_ point: CGPoint) -> AXUIElement? { AXUIElementCreateSystemWide().axElement(at: point) }

    var axPID: pid_t? { AccessibilityPort.current.pid(self) }
    var axRole: String? { axString(kAXRoleAttribute) }
    var axWindows: [AXUIElement] { axElements(kAXWindowsAttribute) ?? [] }
    var axChildren: [AXUIElement] { axElements(kAXChildrenAttribute) ?? [] }
    /// Where the element is, in top-left coordinates; nil when it has no area.
    var axFrame: CGRect? {
        guard let origin = axPoint(kAXPositionAttribute), let size = axSize(kAXSizeAttribute),
              size.width > 0, size.height > 0 else { return nil }
        return CGRect(origin: origin, size: size)
    }
    /// Asking an application element for its role switches a Chromium app's
    /// renderers into full accessibility mode for the rest of the process's
    /// life (issue #953), so code that walks up to unknown elements compares
    /// them with the element built from their own pid instead.
    var axIsApplication: Bool {
        guard let pid = axPID, pid != 0 else { return false }
        return CFEqual(self, AXUIElementCreateApplication(pid))
    }
    /// The window this element belongs to, or itself when it is one.
    var axEnclosingWindow: AXUIElement? {
        guard !axIsApplication else { return nil }
        if axRole == kAXWindowRole { return self }
        for attribute in [kAXWindowAttribute, kAXTopLevelUIElementAttribute] {
            if let window = axElement(attribute), window.axRole == kAXWindowRole { return window }
        }
        // The chain above a window is the application element itself, so an
        // element that never yields a window (a menu bar item, a detached
        // palette) walks onto it.
        var current = self
        for _ in 0..<8 {
            guard let parent = current.axElement(kAXParentAttribute), !parent.axIsApplication else { return nil }
            if parent.axRole == kAXWindowRole { return parent }
            current = parent
        }
        return nil
    }

    /// The attribute's value, or nil when the app has none or does not answer.
    func axValue(_ attribute: String) -> CFTypeRef? {
        let (error, value) = AccessibilityPort.current.read(self, attribute)
        return error == .success ? value : nil
    }

    func axValue(_ attribute: String, for parameter: CFTypeRef) -> CFTypeRef? {
        let (error, value) = AccessibilityPort.current.readParameterized(self, attribute, parameter)
        return error == .success ? value : nil
    }

    func axBool(_ attribute: String) -> Bool? { axValue(attribute) as? Bool }
    func axString(_ attribute: String) -> String? { axValue(attribute) as? String }
    func axURL(_ attribute: String) -> URL? { axValue(attribute) as? URL }
    func axElements(_ attribute: String) -> [AXUIElement]? { axValue(attribute) as? [AXUIElement] }

    func axElement(_ attribute: String) -> AXUIElement? {
        guard let value = axValue(attribute), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    func axPoint(_ attribute: String) -> CGPoint? { Self.unwrap(axValue(attribute), .cgPoint, CGPoint.zero) }
    func axSize(_ attribute: String) -> CGSize? { Self.unwrap(axValue(attribute), .cgSize, CGSize.zero) }
    func axRange(_ attribute: String) -> CFRange? { Self.unwrap(axValue(attribute), .cfRange, CFRange()) }

    /// A rectangle, point, size or range travels inside an AXValue.
    static func unwrap<Value: BitwiseCopyable>(_ value: CFTypeRef?, _ type: AXValueType, _ start: Value) -> Value? {
        guard let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var result = start
        return AXValueGetValue(value as! AXValue, type, &result) ? result : nil
    }

    func axElement(at point: CGPoint) -> AXUIElement? { AccessibilityPort.current.elementAt(self, point) }

    func axCanSet(_ attribute: String) -> Bool { AccessibilityPort.current.canWrite(self, attribute) }

    @discardableResult
    func axSet(_ attribute: String, _ value: CFTypeRef) -> Bool {
        AccessibilityPort.current.write(self, attribute, value) == .success
    }

    @discardableResult
    func axMove(to origin: CGPoint) -> Bool {
        var origin = origin
        return AXValueCreate(.cgPoint, &origin).map { axSet(kAXPositionAttribute, $0) } ?? false
    }

    @discardableResult
    func axResize(to size: CGSize) -> Bool {
        var size = size
        return AXValueCreate(.cgSize, &size).map { axSet(kAXSizeAttribute, $0) } ?? false
    }

    @discardableResult
    func axPerform(_ action: String) -> Bool { AccessibilityPort.current.perform(self, action) == .success }

    /// Caps how long the next requests wait for an app that is not servicing
    /// its run loop. The timeout belongs to this exact element.
    @discardableResult
    func axTimeout(_ seconds: Float) -> Bool { AccessibilityPort.current.setTimeout(self, seconds) == .success }
}
