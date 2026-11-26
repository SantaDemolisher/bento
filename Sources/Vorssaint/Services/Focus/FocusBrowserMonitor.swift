// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import ApplicationServices
import Carbon

enum FocusBrowser: String, CaseIterable {
    case safari = "com.apple.Safari"
    case chrome = "com.google.Chrome"
    case arc = "company.thebrowser.Browser"
    case zen = "app.zen-browser.zen"
    case edge = "com.microsoft.edgemac"
    case vivaldi = "com.vivaldi.Vivaldi"

    var name: String {
        switch self {
        case .safari: return "Safari"
        case .chrome: return "Chrome"
        case .arc: return "Arc"
        case .zen: return "Zen"
        case .edge: return "Edge"
        case .vivaldi: return "Vivaldi"
        }
    }

    var canRedirect: Bool { self != .zen }

    private var frontTab: String {
        self == .safari ? "current tab of front window" : "active tab of front window"
    }

    func checkAutomation(prompt: Bool) -> Bool {
        guard canRedirect else { return false }
        // Probe only a browser the user explicitly opened. Apple Events may
        // otherwise launch the browser just to determine its permission.
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: rawValue).isEmpty else { return false }
        let descriptor = NSAppleEventDescriptor(bundleIdentifier: rawValue)
        guard var address = descriptor.aeDesc?.pointee else { return false }
        defer { withExtendedLifetime(descriptor) {} }
        return AEDeterminePermissionToAutomateTarget(
            &address, AEEventClass(typeWildCard), AEEventID(typeWildCard), prompt
        ) == noErr
    }

    func redirect(from url: URL) -> Bool {
        guard checkAutomation(prompt: false) else { return false }
        let escaped = url.absoluteString.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        // The active tab may have changed since AX reported the URL. Recheck
        // inside the same browser command before changing anything.
        let source = """
            with timeout of 1 second
                tell application id "\(rawValue)"
                    if (count of windows) is 0 then return false
                    set candidate to \(frontTab)
                    if (URL of candidate as text) is not "\(escaped)" then return false
                    set URL of candidate to "about:blank"
                    return true
                end tell
            end timeout
            """
        return NSAppleScript(source: source)?.executeAndReturnError(nil).booleanValue == true
    }
}

/// One AX subscription for the front browser. User input is a fallback for
/// browsers that omit AX value-change events for some tabs or navigations.
final class FocusBrowserMonitor {
    private var observer: AXObserver?
    private var root: AXUIElement?
    private var address: AXUIElement?
    private var window: AXUIElement?
    private var pending: DispatchWorkItem?
    private var followUp: DispatchWorkItem?
    private var input: Any?
    private var pid: pid_t?
    private let onURL: (pid_t, URL?) -> Void

    init(onURL: @escaping (pid_t, URL?) -> Void) {
        self.onURL = onURL
    }

    deinit { stop() }

    func watch(_ app: NSRunningApplication?) {
        let target = app.flatMap { FocusBrowser(rawValue: $0.bundleIdentifier ?? "") == nil ? nil : $0 }
        guard pid != target?.processIdentifier else { return }
        stop()
        guard let target, AXIsProcessTrusted() else { return }
        let pid = target.processIdentifier
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 0.10)
        var observer: AXObserver?
        let status = AXObserverCreate(pid, { _, _, notification, context in
            guard let context else { return }
            let watch = Unmanaged<FocusBrowserMonitor>.fromOpaque(context).takeUnretainedValue()
            let name = notification as String
            watch.schedule(after: name == kAXValueChangedNotification ? 0.12 : 0.04)
        }, &observer)
        if status == .success, let observer {
            self.observer = observer
            let context = Unmanaged.passUnretained(self).toOpaque()
            for event in [kAXFocusedWindowChangedNotification, kAXFocusedUIElementChangedNotification,
                          kAXSelectedChildrenChangedNotification, kAXTitleChangedNotification] {
                AXObserverAddNotification(observer, root, event as CFString, context)
            }
            CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        self.root = root
        self.pid = pid
        input = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseUp, .keyUp]) { [weak self] _ in
            self?.schedule(after: 0.12, alsoAfterNavigation: true)
        }
        read()
    }

    func stop() {
        pending?.cancel(); pending = nil
        followUp?.cancel(); followUp = nil
        if let observer { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes) }
        if let input { NSEvent.removeMonitor(input) }
        observer = nil
        root = nil
        pid = nil
        window = nil
        address = nil
        input = nil
    }

    func confirmedURL(for pid: pid_t) -> URL? {
        guard pid == self.pid else { return nil }
        return currentURL()
    }

    private func schedule(after seconds: TimeInterval, alsoAfterNavigation: Bool = false) {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.read() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
        guard alsoAfterNavigation else { return }
        followUp?.cancel()
        let followUp = DispatchWorkItem { [weak self] in self?.read() }
        self.followUp = followUp
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.65, execute: followUp)
    }

    private func read() {
        guard let pid, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return }
        onURL(pid, currentURL())
    }

    private func currentURL() -> URL? {
        guard let root, let current: AXUIElement = Self.attribute(root, kAXFocusedWindowAttribute) else { return nil }
        if window.map({ !CFEqual($0, current) }) ?? true {
            removeElementObservers()
            window = current
            address = nil
            observe(current)
        }
        if let address, let value: String = Self.attribute(address, kAXValueAttribute) {
            // Typing a new URL is not a navigation. Wait for the address
            // field to lose focus before attributing or blocking it.
            guard Self.attribute(address, kAXFocusedAttribute) != true else { return nil }
            return Self.webURL(value)
        }
        // Some browsers regenerate the toolbar on a tab or mode switch.
        let candidate = Self.addressAndPage(in: current)
        if let field = candidate.address, address.map({ !CFEqual($0, field) }) ?? true {
            if let address { unobserve(address) }
            address = field
            observe(field)
        }
        if let field = candidate.address, let value: String = Self.attribute(field, kAXValueAttribute) {
            guard Self.attribute(field, kAXFocusedAttribute) != true else { return nil }
            return Self.webURL(value)
        }
        return candidate.page
    }

    private func observe(_ element: AXUIElement) {
        guard let observer else { return }
        let context = Unmanaged.passUnretained(self).toOpaque()
        for event in [kAXValueChangedNotification, kAXTitleChangedNotification, kAXSelectedChildrenChangedNotification,
                      "AXLoadComplete", "AXLayoutChanged"] {
            AXObserverAddNotification(observer, element, event as CFString, context)
        }
    }

    private func unobserve(_ element: AXUIElement) {
        guard let observer else { return }
        for event in [kAXValueChangedNotification, kAXTitleChangedNotification, kAXSelectedChildrenChangedNotification,
                      "AXLoadComplete", "AXLayoutChanged"] {
            AXObserverRemoveNotification(observer, element, event as CFString)
        }
    }

    private func removeElementObservers() {
        if let address { unobserve(address) }
        if let window { unobserve(window) }
    }

    private static func addressAndPage(in window: AXUIElement) -> (address: AXUIElement?, page: URL?) {
        var queue = [(window, false)]
        var index = 0
        var page: URL?
        while index < queue.count && index < 115 {
            let (node, insideToolbar) = queue[index]
            index += 1
            let role: String = attribute(node, kAXRoleAttribute) ?? ""
            if role == "AXWebArea" {
                if page == nil, let url: URL = attribute(node, kAXURLAttribute) { page = webURL(url.absoluteString) }
                continue
            }
            let toolbar = insideToolbar || role == kAXToolbarRole
            if role == kAXTextFieldRole || role == kAXComboBoxRole {
                let identifier: String = attribute(node, kAXIdentifierAttribute) ?? ""
                let description: String = attribute(node, kAXDescriptionAttribute) ?? ""
                let tag = "\(identifier) \(description)".trimmingCharacters(in: .whitespaces).lowercased()
                let knownAddress = ["address", "omnibox", "urlbar", "location bar", "smart search"].contains {
                    tag.contains($0)
                }
                if knownAddress || (toolbar && tag.isEmpty
                    && (attribute(node, kAXValueAttribute) as String?).flatMap(webURL) != nil) {
                    return (node, page)
                }
            }
            let children: [AXUIElement] = attribute(node, kAXChildrenAttribute) ?? []
            queue.append(contentsOf: children.prefix(30).map { ($0, toolbar) })
        }
        return (nil, page)
    }

    private static func attribute<T>(_ element: AXUIElement, _ name: String) -> T? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value as? T
    }

    private static func webURL(_ raw: String) -> URL? {
        guard FocusDomain.normalize(raw) != nil else { return nil }
        return URL(string: raw.contains("://") ? raw : "https://" + raw)
    }
}
