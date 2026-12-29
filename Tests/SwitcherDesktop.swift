// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
@testable import Bento

/// Preferences held in memory, on top of the registered defaults.
final class MemoryDefaults: UserDefaults {
    private var values: [String: Any]

    init(_ values: [String: Any] = [:]) {
        self.values = values
        super.init(suiteName: nil)!
    }

    override func object(forKey key: String) -> Any? { values[key] ?? Defaults.registeredDefaults[key] }
    override func set(_ value: Any?, forKey key: String) { values[key] = value }
    override func set(_ value: Bool, forKey key: String) { values[key] = value }
    override func set(_ value: Int, forKey key: String) { values[key] = value }
    override func removeObject(forKey key: String) { values[key] = nil }
    override func bool(forKey key: String) -> Bool { object(forKey: key) as? Bool ?? false }
    override func integer(forKey key: String) -> Int { object(forKey: key) as? Int ?? 0 }
    override func string(forKey key: String) -> String? { object(forKey: key) as? String }
    override func dictionary(forKey key: String) -> [String: Any]? { object(forKey: key) as? [String: Any] }
}

/// The desktop the switcher sees in tests: windows front to back, the apps
/// behind them, their Spaces, a clock and one queue of pending work. It stands
/// in for Accessibility and the window server, so no test touches a real app.
final class SwitcherDesktop {
    struct App {
        var name: String
        var bundleID: String?
        var isRegular = true
        var isHidden = false
        var bundlePath: String?
        var executablePath: String?
        /// What the app answers when asked for its windows.
        var error = AXError.success
        var focused: CGWindowID?
        var main: CGWindowID?
    }

    struct Window {
        let id: CGWindowID
        var owner: pid_t
        var title = ""
        var frame = CGRect(x: 20, y: 20, width: 900, height: 600)

        // The window server's side.
        var isInServer = true
        var layer = 0
        var alpha = 1.0
        var isOnScreen = true
        var isOrderedIn: Bool? = true
        var spaces: [UInt64]? = [1]
        /// Every window read on macOS 27.2 carried some tag.
        var tags: UInt64 = 1
        var parent: CGWindowID = 0

        // Accessibility's side.
        /// Whether the app's own window list names it.
        var isPublished = true
        var role: String? = kAXWindowRole
        var subrole: String? = kAXStandardWindowSubrole
        var isMinimized = false
        var isFullscreen = false
        var axTitle: String?
        var axFrame: CGRect?
        /// Whether its minimize button is enabled; nil without a button.
        var minimizeButton: Bool? = true
        var idError = AXError.success
        /// Attributes, or "" for the whole batched read, that answer with an error.
        var errors: [String: AXError] = [:]
    }

    var apps: [pid_t: App] = [:]
    /// Front to back.
    var windows: [Window] = []
    /// Per display: its Spaces from left to right and the one showing.
    var displays: [(spaces: [UInt64], current: UInt64)] = [([1, 2, 3], 1)]
    var fullscreenSpaces: Set<UInt64> = []
    var frontmost: pid_t?
    var isTrusted = true
    var pointer = CGPoint(x: 50, y: 50)
    var held: CGEventFlags = []
    var spaceShortcutsAreOn = true
    var isSecureInput = false
    /// Requests and Accessibility writes the desktop turns down, by log line.
    var refuses: (String) -> Bool = { _ in false }
    /// Whether an app says when a window it was asked to restore has left the Dock.
    var announcesRestores = true
    /// Runs after each change, with its log line.
    var onChange: (String) -> Void = { _ in }
    /// Runs with each Accessibility read, for an app that is slow or changes meanwhile.
    var onRead: (String) -> Void = { _ in }

    let defaults = MemoryDefaults()
    var clock: TimeInterval = 1_000
    /// Everything the switcher changed or asked an app to do, in order.
    private(set) var log: [String] = []
    /// Accessibility reads, as "attribute of element".
    private(set) var reads: [String] = []
    private(set) var timeouts: [(element: String, seconds: Float)] = []
    private(set) var tokens: [Data] = []
    private let lock = NSRecursiveLock()

    // MARK: - Installing

    /// Runs `body` with every port of the switcher answered by a new desktop.
    static func use<Result>(_ body: (SwitcherDesktop) -> Result) -> Result {
        let desktop = SwitcherDesktop()
        let saved = (AccessibilityPort.current, DesktopPort.current, SwitcherPreferences.current,
                     WindowUseTracker.shared,
                     SwitcherActivationWriteGuard.monitorInput)
        AccessibilityPort.current = desktop.accessibility
        DesktopPort.current = desktop.port
        SwitcherPreferences.current = SwitcherPreferences(defaults: desktop.defaults)
        WindowUseTracker.shared = WindowUseTracker()
        SwitcherActivationWriteGuard.monitorInput = { [unowned desktop] in desktop.monitor($0) }
        defer {
            // Ending a trip still reads the pointer.
            withExtendedLifetime(desktop) { _ = WindowActivator.supersedePendingActivations(for: 0) }
            (AccessibilityPort.current, DesktopPort.current, SwitcherPreferences.current, WindowUseTracker.shared,
             SwitcherActivationWriteGuard.monitorInput) = saved
        }
        return body(desktop)
    }

    func addApp(_ pid: pid_t, _ name: String, windows ids: [CGWindowID] = []) {
        apps[pid] = App(name: name, bundleID: "com.example.\(name.lowercased())")
        for id in ids { windows.append(Window(id: id, owner: pid, title: "\(name) \(id)")) }
    }

    subscript(_ id: CGWindowID) -> Window {
        get { windows.first { $0.id == id }! }
        set { windows[windows.firstIndex { $0.id == id }!] = newValue }
    }

    // MARK: - Time and work

    private var pending: [(due: TimeInterval, lane: DesktopPort.Lane, work: () -> Void)] = []
    /// Lanes whose work waits, as if an app held up a request.
    var heldLanes: Set<DesktopPort.Lane> = []

    /// Runs everything that is due now.
    func settle() {
        while let index = pending.firstIndex(where: { $0.due <= clock && !heldLanes.contains($0.lane) }) {
            pending.remove(at: index).work()
        }
    }

    func advance(by seconds: TimeInterval) {
        let end = clock + seconds
        settle()
        while let next = pending.filter({ !heldLanes.contains($0.lane) }).map(\.due).min(), next <= end {
            clock = max(clock, next)
            settle()
        }
        clock = end
    }

    var hasPendingWork: Bool { !pending.isEmpty }

    private func enqueue(_ due: TimeInterval, _ lane: DesktopPort.Lane, _ work: @escaping () -> Void) {
        pending.insert((due, lane, work), at: pending.firstIndex { $0.due > due } ?? pending.count)
    }

    // MARK: - Input, activations and notifications

    private var inputHandlers: [Int: (NSEvent) -> Void] = [:]
    private var activationHandlers: [Int: (pid_t) -> Void] = [:]
    private var exitHandlers: [Int: (pid_t) -> Void] = [:]
    private var nextHandler = 0
    var isMonitoringInput: Bool { !inputHandlers.isEmpty }
    var isObservingActivations: Bool { !activationHandlers.isEmpty }

    private func monitor(_ handler: @escaping (NSEvent) -> Void) -> () -> Void {
        nextHandler += 1
        inputHandlers[nextHandler] = handler
        return { [weak self, nextHandler] in self?.inputHandlers[nextHandler] = nil }
    }

    func send(_ event: NSEvent) { inputHandlers.values.forEach { $0(event) } }

    /// The user, or the system, brings an app forward.
    func activate(_ pid: pid_t) {
        frontmost = pid
        activationHandlers.values.forEach { $0(pid) }
    }

    func exit(_ pid: pid_t) {
        apps[pid] = nil
        exitHandlers.values.forEach { $0(pid) }
    }

    private var observers: [(observer: AXObserver, element: AXUIElement, name: String, callback: AXObserverCallback,
                             context: UnsafeMutableRawPointer?)] = []
    private var callbacks: [ObjectIdentifier: AXObserverCallback] = [:]
    var observed: [String] { observers.map { "\($0.name) of \(describe($0.element))" } }

    func notify(_ name: String, from element: AXUIElement) {
        for entry in observers where entry.name == name && entry.element == element {
            entry.callback(entry.observer, element, name as CFString, entry.context)
        }
    }

    // MARK: - Elements

    private static let windowBase: pid_t = 1_000_000
    private static let buttonBase: pid_t = 2_000_000

    func element(_ id: CGWindowID) -> AXUIElement { AXUIElementCreateApplication(Self.windowBase + pid_t(id)) }
    func button(_ id: CGWindowID) -> AXUIElement { AXUIElementCreateApplication(Self.buttonBase + pid_t(id)) }

    private enum Element { case app(pid_t), window(Int), button(Int), gone }
    private func resolve(_ element: AXUIElement) -> Element {
        var number: pid_t = 0
        AXUIElementGetPid(element, &number)
        guard number >= Self.windowBase else { return apps[number] == nil ? .gone : .app(number) }
        let isButton = number >= Self.buttonBase
        let id = CGWindowID(number - (isButton ? Self.buttonBase : Self.windowBase))
        guard let index = windows.firstIndex(where: { $0.id == id }) else { return .gone }
        return isButton ? .button(index) : .window(index)
    }

    private func describe(_ element: AXUIElement) -> String {
        switch resolve(element) {
        case .app(let pid): return "app \(pid)"
        case .window(let index): return "\(windows[index].id)"
        case .button(let index): return "button \(windows[index].id)"
        case .gone: return "gone"
        }
    }

    func clearLog() {
        log = []
        reads = []
        timeouts = []
        tokens = []
    }

    private func record(read line: String) {
        lock.withLock { reads.append(line) }
        onRead(line)
    }

    /// Records a change and says whether it goes through.
    private func accepts(_ line: String) -> Bool {
        log.append(line)
        return !refuses(line)
    }

    // MARK: - Accessibility

    private static func value(_ error: AXError) -> AXValue {
        var error = error
        return AXValueCreate(.axError, &error)!
    }

    private func attribute(_ name: String, of window: Window) -> (error: AXError, value: CFTypeRef?) {
        if let error = window.errors[name] { return (error, nil) }
        let frame = window.axFrame ?? window.frame
        var origin = frame.origin, size = frame.size
        let value: CFTypeRef?
        switch name {
        case kAXRoleAttribute: value = window.role as CFString?
        case kAXSubroleAttribute: value = window.subrole as CFString?
        case kAXTitleAttribute: value = (window.axTitle ?? window.title) as CFString
        case kAXMinimizedAttribute: value = window.isMinimized as CFBoolean
        case "AXFullScreen": value = window.isFullscreen as CFBoolean
        case kAXPositionAttribute: value = AXValueCreate(.cgPoint, &origin)
        case kAXSizeAttribute: value = AXValueCreate(.cgSize, &size)
        case kAXMinimizeButtonAttribute: value = window.minimizeButton.map { _ in button(window.id) }
        case kAXCloseButtonAttribute, "AXFullScreenButton": value = button(window.id)
        default: value = nil
        }
        return (value == nil ? .attributeUnsupported : .success, value)
    }

    private func read(_ element: AXUIElement, _ name: String) -> (error: AXError, value: CFTypeRef?) {
        record(read: "\(name) of \(describe(element))")
        switch resolve(element) {
        case .window(let index): return attribute(name, of: windows[index])
        case .button(let index):
            return name == kAXEnabledAttribute
                ? (.success, (windows[index].minimizeButton ?? true) as CFBoolean) : (.noValue, nil)
        case .app(let pid):
            guard let app = apps[pid] else { return (.invalidUIElement, nil) }
            guard app.error == .success else { return (app.error, nil) }
            switch name {
            case kAXWindowsAttribute:
                let published = windows.filter { $0.owner == pid && $0.isPublished }
                return (.success, published.map { self.element($0.id) } as CFArray)
            case kAXFocusedWindowAttribute, kAXMainWindowAttribute:
                let id = name == kAXMainWindowAttribute ? app.main ?? app.focused : app.focused
                return id.map { (.success, self.element($0)) } ?? (.noValue, nil)
            default: return (.attributeUnsupported, nil)
            }
        case .gone: return (.invalidUIElement, nil)
        }
    }

    private func write(_ element: AXUIElement, _ name: String, _ value: CFTypeRef) -> AXError {
        let shown = CFGetTypeID(value) == AXUIElementGetTypeID() ? describe(value as! AXUIElement)
            : CFGetTypeID(value) == AXValueGetTypeID() ? "value" : "\(value as? Bool ?? false)"
        let line = "\(name)=\(shown) of \(describe(element))"
        guard accepts(line) else { return .cannotComplete }
        switch (resolve(element), name) {
        case (.app(let pid), kAXFocusedWindowAttribute), (.app(let pid), kAXMainWindowAttribute):
            if case .window(let index) = resolve(value as! AXUIElement) {
                if name == kAXMainWindowAttribute { apps[pid]?.main = windows[index].id }
                else { apps[pid]?.focused = windows[index].id }
            }
        case (.window(let index), kAXMinimizedAttribute): windows[index].isMinimized = value as? Bool ?? false
            if !windows[index].isMinimized, announcesRestores {
                notify(kAXWindowDeminiaturizedNotification, from: element)
            }
        case (.window(let index), "AXFullScreen"): windows[index].isFullscreen = value as? Bool ?? false
        case (.window(let index), kAXPositionAttribute):
            AXValueGetValue(value as! AXValue, .cgPoint, &windows[index].frame.origin)
        case (.window(let index), kAXSizeAttribute):
            AXValueGetValue(value as! AXValue, .cgSize, &windows[index].frame.size)
        default: break
        }
        onChange(line)
        return .success
    }

    private func perform(_ element: AXUIElement, _ action: String) -> AXError {
        let line = "\(action) \(describe(element))"
        guard accepts(line) else { return .cannotComplete }
        if case .window(let index) = resolve(element), action == kAXRaiseAction {
            let window = windows.remove(at: index)
            // Raising orders a window among its app's own unless the app is in front.
            let top = window.owner == frontmost ? 0 : windows.firstIndex { $0.owner == window.owner } ?? index
            windows.insert(window, at: min(top, index))
        }
        onChange(line)
        return .success
    }

    /// Elements of windows no list names, by the number in their private token.
    var remoteElements: [UInt64: CGWindowID]?

    private var accessibility: AccessibilityPort {
        var port = AccessibilityPort()
        port.isTrusted = { [unowned self] in isTrusted }
        port.isGranted = { [unowned self] in isTrusted }
        port.uptime = { [unowned self] in clock }
        port.pid = { [unowned self] element in
            switch resolve(element) {
            case .app(let pid): return pid
            case .window(let index), .button(let index): return windows[index].owner
            case .gone: return nil
            }
        }
        port.windowID = { [unowned self] element in
            record(read: "id of \(describe(element))")
            guard case .window(let index) = resolve(element) else { return (.invalidUIElement, 0) }
            let window = windows[index]
            return (window.idError, window.idError == .success ? window.id : 0)
        }
        port.read = { [unowned self] in read($0, $1) }
        port.readAll = { [unowned self] element, names in
            guard case .window(let index) = resolve(element) else { return (.invalidUIElement, []) }
            let window = windows[index]
            record(read: "batch of \(window.id)")
            if let error = window.errors[""] { return (error, []) }
            return (.success, names.map { name in
                let (error, value) = attribute(name, of: window)
                return value ?? Self.value(error)
            })
        }
        port.readParameterized = { _, _, _ in (.attributeUnsupported, nil) }
        port.canWrite = { _, _ in false }
        port.elementAt = { _, _ in nil }
        port.write = { [unowned self] in write($0, $1, $2) }
        port.perform = { [unowned self] in perform($0, $1) }
        port.setTimeout = { [unowned self] element, seconds in
            let name = describe(element)
            lock.withLock { timeouts.append((name, seconds)) }
            return refuses("timeout of \(name)") ? .invalidUIElement : .success
        }
        port.makeObserver = { [unowned self] pid, callback in
            let line = "observer for \(pid)"
            defer { onChange(line) }
            guard accepts(line) else { return (.cannotComplete, nil) }
            var observer: AXObserver?
            guard AXObserverCreate(getpid(), callback, &observer) == .success, let observer
            else { return (.failure, nil) }
            callbacks[ObjectIdentifier(observer)] = callback
            return (.success, observer)
        }
        port.observe = { [unowned self] observer, element, name, context in
            let line = "observe \(name) of \(describe(element))"
            defer { onChange(line) }
            guard accepts(line) else { return .cannotComplete }
            observers.append((observer, element, name, callbacks[ObjectIdentifier(observer)]!, context))
            return .success
        }
        port.stopObserving = { [unowned self] observer, element, name in
            log.append("observed \(name) of \(describe(element))")
            observers.removeAll { $0.observer == observer && $0.element == element && $0.name == name }
        }
        port.remoteElement = { [unowned self] token in
            guard let remoteElements else { return nil }
            tokens.append(token as Data)
            let number = (token as Data).withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 12, as: UInt64.self) }
            return remoteElements[number].map(element)
        }
        return port
    }

    // MARK: - The window server and the running apps

    private func row(_ window: Window) -> [String: Any] {
        [kCGWindowNumber as String: window.id, kCGWindowOwnerPID as String: window.owner,
         kCGWindowLayer as String: window.layer, kCGWindowAlpha as String: window.alpha,
         kCGWindowIsOnscreen as String: window.isOnScreen, kCGWindowName as String: window.title,
         kCGWindowBounds as String: window.frame.dictionaryRepresentation]
    }

    func snapshot(_ pid: pid_t) -> WindowEnumerator.AppSnapshot? {
        apps[pid].map {
            .init(pid: pid, bundleIdentifier: $0.bundleID, localizedName: $0.name, isRegular: $0.isRegular,
                  isHidden: $0.isHidden, bundlePath: $0.bundlePath, executablePath: $0.executablePath)
        }
    }

    /// The enumeration inputs AppKit supplies on main.
    var enumeration: WindowEnumerator.Snapshot {
        .init(accessibilityGranted: isTrusted, runningApps: apps.keys.sorted().compactMap(snapshot),
              screenFrames: [CGRect(x: 0, y: 0, width: 1920, height: 1080)])
    }

    private func bringToFront(_ pid: pid_t, _ id: CGWindowID?) {
        if let index = windows.firstIndex(where: { id == nil ? $0.owner == pid : $0.id == id }) {
            windows.insert(windows.remove(at: index), at: 0)
        }
        activate(pid)
    }

    private var port: DesktopPort {
        var port = DesktopPort()
        port.windowList = { [unowned self] options, id in
            if options.contains(.optionIncludingWindow) {
                return windows.filter { $0.id == id && $0.isInServer }.map(row)
            }
            return windows.filter { $0.isInServer && ($0.isOnScreen || !options.contains(.optionOnScreenOnly)) }
                .map(row)
        }
        port.windowIDs = { [unowned self] in
            var ids = windows.filter(\.isInServer).map { UnsafeRawPointer(bitPattern: UInt($0.id)) }
            return CFArrayCreate(nil, &ids, ids.count, nil)
        }
        port.describe = { [unowned self] list in
            (0..<CFArrayGetCount(list)).compactMap { index in
                let id = CGWindowID(UInt(bitPattern: CFArrayGetValueAtIndex(list, index)))
                return windows.first { $0.id == id }.map(row)
            }
        }
        port.isOrderedIn = { [unowned self] id in windows.first { $0.id == id }.flatMap(\.isOrderedIn) }
        port.canResolveSpaces = true
        port.spaces = { [unowned self] id in windows.first { $0.id == id }.map { $0.spaces } ?? [] }
        port.displaySpaces = { [unowned self] in
            displays.enumerated().map { index, display in
                ["Display Identifier": "display-\(index)", "Current Space": ["id64": NSNumber(value: display.current)],
                 "Spaces": display.spaces.map { ["id64": NSNumber(value: $0),
                                                 "type": NSNumber(value: fullscreenSpaces.contains($0) ? 4 : 0)] }]
            }
        }
        port.displayIDsByUUID = { [unowned self] in
            Dictionary(uniqueKeysWithValues: displays.indices.map { ("display-\($0)", CGDirectDisplayID($0 + 1)) })
        }
        port.moveToSpace = { [unowned self] id, space in
            if accepts("move \(id) to space \(space)") { self[id].spaces = [space] }
        }
        port.details = { [unowned self] ids in
            Dictionary(uniqueKeysWithValues: windows.filter { ids.contains($0.id) && $0.isInServer }.map {
                ($0.id, (tags: $0.tags | ($0.isMinimized ? 1 << 60 : 0), parent: $0.parent))
            })
        }
        port.singleWindowTags = { [unowned self] id in windows.first { $0.id == id }?.tags }
        port.app = { [unowned self] in snapshot($0) }
        port.runningApps = { [unowned self] in apps.keys.sorted().compactMap(snapshot) }
        port.frontmostPID = { [unowned self] in frontmost }
        port.process = { ProcessSerialNumber(highLongOfPSN: 0, lowLongOfPSN: UInt32($0)) }
        port.setFront = { [unowned self] psn, id, options in
            let line = options == 0x200 ? "front \(id)" : "make \(id) key"
            guard accepts(line) else { return false }
            if options == 0x200 { bringToFront(pid_t(psn.lowLongOfPSN), id) }
            onChange(line)
            return true
        }
        port.post = { [unowned self] _, record in
            let id = record.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 0x3c, as: CGWindowID.self) }
            posted.append(record)
            return accepts(record[0x08] == 0x01 ? "press \(id)" : record[0x8a] == 1 ? "focus \(id)" : "unfocus \(id)")
        }
        port.request = { [unowned self] pid, request in
            let line: String
            switch request {
            case .unhide: line = "unhide \(pid)"
            case .hide: line = "hide \(pid)"
            case .activate(let allWindows): line = "activate \(pid)" + (allWindows ? " with all windows" : "")
            case .reopen: line = "reopen \(pid)"
            }
            guard accepts(line), apps[pid] != nil else { return }
            switch request {
            case .unhide: apps[pid]?.isHidden = false
            case .hide: apps[pid]?.isHidden = true
            case .activate: bringToFront(pid, nil)
            case .reopen: break
            }
            onChange(line)
        }
        port.quit = { [unowned self] in accepts("quit \($0)") }
        port.willClose = { [unowned self] in log.append("closing \($0)") }
        port.observeExits = { [unowned self] handler in
            nextHandler += 1
            exitHandlers[nextHandler] = handler
            return { [weak self, nextHandler] in self?.exitHandlers[nextHandler] = nil }
        }
        port.observeActivations = { [unowned self] handler in
            nextHandler += 1
            activationHandlers[nextHandler] = handler
            return { [weak self, nextHandler] in self?.activationHandlers[nextHandler] = nil }
        }
        port.displays = { [unowned self] in
            displays.indices.map { index in
                let frame = CGRect(x: 1920 * index, y: 0, width: 1920, height: 1080)
                return (CGDirectDisplayID(index + 1), frame, frame)
            }
        }
        port.pointer = { [unowned self] in pointer }
        port.globalPointer = { [unowned self] in pointer }
        port.movePointer = { [unowned self] point in
            if accepts("pointer to \(Int(point.x)),\(Int(point.y))") { pointer = point }
        }
        port.shortcut = { [unowned self] action in
            spaceShortcutsAreOn ? .init(keyCode: CGKeyCode(action.rawValue), flags: .maskControl) : nil
        }
        port.press = { [unowned self] shortcut in
            let line = shortcut.keyCode == 79 ? "press left" : "press right"
            guard accepts(line) else { return }
            onChange(line)
        }
        port.isSecureInput = { [unowned self] in isSecureInput }
        port.heldModifiers = { [unowned self] in held }
        port.run = { [unowned self] lane, work in enqueue(clock, lane, work) }
        port.after = { [unowned self] delay, work in enqueue(clock + delay, .main, work) }
        return port
    }

    /// The focus records sent to apps, byte for byte.
    private(set) var posted: [[UInt8]] = []
}
