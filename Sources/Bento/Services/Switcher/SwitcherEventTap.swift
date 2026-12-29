// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit

/// The event tap as the switcher uses it, so that a test can stand in for it.
protocol SwitcherTap: AnyObject {
    var isLive: Bool { get }
    var isInstalled: Bool { get }
    func enable() -> Bool
    @discardableResult func perform(_ work: @escaping () -> Void) -> Bool
    func stop()
}

/// What a running switcher changes for the whole Mac.
struct SwitcherSystem {
    typealias Route = (CGEventType, CGEvent) -> Unmanaged<CGEvent>?
    var makeTap: (_ route: @escaping Route, _ onStart: @escaping (Bool) -> Void) -> SwitcherTap = {
        SwitcherEventTap(route: $0, onStart: $1)
    }
    var nativeShortcuts: () -> [LiveSystemShortcut] = {
        SymbolicHotKeys.entries(for: SwitcherNativeSymbolicHotKey.ids) ?? []
    }
    var takeOverNativeKeys: (Set<Int32>) -> Void = {
        SystemShortcutTakeover.setWanted($0, for: SystemShortcutTakeover.switcherSource)
    }
}

/// One keyboard and pointer tap on a thread of its own. An active keyDown tap
/// makes the window server hold every keystroke in the login session until
/// this process answers, so the callback must never queue behind main-thread
/// work. An instance runs once; starting again takes a new one.
final class SwitcherEventTap: SwitcherTap {
    typealias Create = (CGEventMask, CGEventTapCallBack, UnsafeMutableRawPointer) -> CFMachPort?
    private let route: (CGEventType, CGEvent) -> Unmanaged<CGEvent>?
    private let create: Create
    private let lock = NSLock()
    private var port: CFMachPort?
    private var runLoop: CFRunLoop?
    private var isStopped = false

    /// `onStart` runs on main, with false when the system refused the tap.
    init(route: @escaping (CGEventType, CGEvent) -> Unmanaged<CGEvent>?, create: @escaping Create = {
        CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                          eventsOfInterest: $0, callback: $1, userInfo: $2)
    }, onStart: @escaping (Bool) -> Void) {
        self.route = route
        self.create = create
        let thread = Thread { [self] in autoreleasepool { run(onStart: onStart) } }
        thread.name = "Bento Switcher"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    /// Whether events still arrive.
    var isLive: Bool {
        lock.withLock { port.map { !isStopped && CFMachPortIsValid($0) && CGEvent.tapIsEnabled(tap: $0) } ?? false }
    }

    var isInstalled: Bool { lock.withLock { port != nil && !isStopped } }

    /// Quartz turns a slow tap off; false when it can no longer be revived.
    func enable() -> Bool {
        guard let port = lock.withLock({ isStopped ? nil : port }), CFMachPortIsValid(port) else { return false }
        CGEvent.tapEnable(tap: port, enable: true)
        return isLive
    }

    /// Runs work on the tap's thread, in order with its events. False once stopped.
    @discardableResult
    func perform(_ work: @escaping () -> Void) -> Bool {
        guard let runLoop = lock.withLock({ isStopped ? nil : runLoop }) else { return false }
        CFRunLoopPerformBlock(runLoop, CFRunLoopMode.commonModes.rawValue, work)
        CFRunLoopWakeUp(runLoop)
        return true
    }

    /// Stops filtering at once and leaves the thread to finish by itself.
    func stop() {
        // One look at both: a thread that starts between two would never be told to end.
        let (port, runLoop) = lock.withLock {
            isStopped = true
            return (self.port, self.runLoop)
        }
        if let runLoop {
            CFRunLoopPerformBlock(runLoop, CFRunLoopMode.commonModes.rawValue) { CFRunLoopStop(CFRunLoopGetCurrent()) }
            CFRunLoopWakeUp(runLoop)
        }
        if let port { CGEvent.tapEnable(tap: port, enable: false) }
    }

    /// Turning a tap off sends it a "disabled" event of its own, which must not
    /// reach the switcher: it would take the replacement for the one that died.
    private func receive(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        if [.tapDisabledByTimeout, .tapDisabledByUserInput].contains(type), lock.withLock({ isStopped }) {
            return Unmanaged.passUnretained(event)
        }
        return route(type, event)
    }

    private func run(onStart: @escaping (Bool) -> Void) {
        let types: [CGEventType] = [.keyDown, .flagsChanged, .leftMouseDown, .rightMouseDown, .otherMouseDown,
                                    .otherMouseUp, .scrollWheel]
        guard !lock.withLock({ isStopped }) else { return }
        guard let port = create(types.reduce(0) { $0 | 1 << CGEventMask($1.rawValue) }, { _, type, event, userInfo in
            guard let userInfo else { return Unmanaged.passUnretained(event) }
            return Unmanaged<SwitcherEventTap>.fromOpaque(userInfo).takeUnretainedValue().receive(type, event)
        }, Unmanaged.passUnretained(self).toOpaque()) else { return DispatchQueue.main.async { onStart(false) } }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
        let mayRun = lock.withLock {
            guard !isStopped else { return false }
            self.port = port
            runLoop = CFRunLoopGetCurrent()
            return true
        }
        if mayRun {
            CGEvent.tapEnable(tap: port, enable: true)
            DispatchQueue.main.async { onStart(true) }
            CFRunLoopRun()
        }
        CGEvent.tapEnable(tap: port, enable: false)
        CFRunLoopRemoveSource(CFRunLoopGetCurrent(), source, .commonModes)
        CFMachPortInvalidate(port)
    }
}
