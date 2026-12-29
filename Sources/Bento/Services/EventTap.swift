// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import ApplicationServices

extension CGEventType {
    /// Media, brightness and volume keys. CoreGraphics leaves this one unnamed.
    static let systemDefined = CGEventType(rawValue: UInt32(NSEvent.EventType.systemDefined.rawValue))!
}

/// A run loop that serves event taps.
///
/// An active tap holds each event it asked for until its handler returns, so a
/// tap served by the main run loop makes every click or key in every app wait
/// for whatever this app is drawing, reading or asking Accessibility at that
/// moment. When the wait crosses the system's limit, the window server drops
/// events on its way to disabling the tap. A thread of its own answers as soon
/// as the event arrives; everything its handlers touch has to be safe away
/// from the main thread.
final class InputThread {
    static let main = InputThread(CFRunLoopGetMain())
    /// Shared by the taps in the path of ordinary clicks and wheel events.
    /// No UI, no timers, no Accessibility.
    static let pointer = InputThread("Bento Pointer Input")

    fileprivate let runLoop: CFRunLoop

    private init(_ runLoop: CFRunLoop) { self.runLoop = runLoop }

    /// Starts at once and lives as long as the app, so keep it in a static:
    /// a feature that never runs then never starts it.
    convenience init(_ name: String) {
        var started: CFRunLoop?
        let ready = DispatchSemaphore(value: 0)
        let thread = Thread {
            started = CFRunLoopGetCurrent()
            // A run loop with no source of its own returns immediately; this
            // port is never signalled and exists only to keep it alive.
            RunLoop.current.add(NSMachPort(), forMode: .common)
            ready.signal()
            while true { CFRunLoopRunInMode(.defaultMode, .greatestFiniteMagnitude, false) }
        }
        thread.name = name
        thread.qualityOfService = .userInteractive
        thread.start()
        // The wait orders the write above against the read below.
        ready.wait()
        self.init(started!)
    }
}

/// One place in the system's event chain, from its creation to `stop()`.
/// Starting again takes a new one.
final class EventTap {
    /// Returns the event to pass on, or nil to swallow it.
    typealias Handler = (CGEventType, CGEvent) -> Unmanaged<CGEvent>?

    /// What the window server and the person's privacy settings have a say in.
    struct System {
        var allowsTaps = { SessionActivity.shared.isActive && AXIsProcessTrusted() }
        var create: (CGEventTapLocation, CGEventTapPlacement, CGEventTapOptions, CGEventMask,
                     CGEventTapCallBack, UnsafeMutableRawPointer?) -> CFMachPort? = CGEvent.tapCreate
        var enable: (CFMachPort, Bool) -> Void = CGEvent.tapEnable
        var isEnabled: (CFMachPort) -> Bool = CGEvent.tapIsEnabled
    }

    /// Replaced in tests.
    static var system = System()

    /// Whether a tap should be in the event chain at all.
    ///
    /// A tap keeps its place while this login session is switched away, so the
    /// window server would still route every event through a process that
    /// cannot answer and wait out the timeout on each one, and the account on
    /// screen stalls. And without Accessibility a handler that looks at other
    /// apps' windows hangs.
    static var mayRun: Bool { system.allowsTaps() }

    /// Where the event being handled came in, for a handler that posts another
    /// one there. Only for use inside the handler.
    private(set) var proxy: CGEventTapProxy?

    private let thread: InputThread
    private let resumes: () -> Bool
    private let lost: () -> Void
    private let handler: Handler
    private let lock = NSLock()
    /// Nil once stopped.
    private var port: CFMachPort?

    static func mask(_ types: [CGEventType]) -> CGEventMask {
        types.reduce(0) { $0 | 1 << CGEventMask($1.rawValue) }
    }

    /// Nil when the system refuses the tap.
    ///
    /// macOS turns a slow tap off. `resumes`, asked on the tap's own thread,
    /// says whether to turn it straight back on; if not, `lost` runs on main.
    /// Neither is asked about a tap its owner stopped, which would start a
    /// suspended feature again.
    init?(_ events: CGEventMask, at location: CGEventTapLocation = .cgSessionEventTap,
          place: CGEventTapPlacement = .headInsertEventTap, options: CGEventTapOptions = .defaultTap,
          on thread: InputThread = .main, resumes: @escaping () -> Bool = { EventTap.mayRun },
          lost: @escaping () -> Void = {}, handler: @escaping Handler) {
        self.thread = thread
        self.resumes = resumes
        self.lost = lost
        self.handler = handler
        guard let port = Self.system.create(location, place, options, events, { proxy, type, event, tap in
            guard let tap else { return Unmanaged.passUnretained(event) }
            return Unmanaged<EventTap>.fromOpaque(tap).takeUnretainedValue().receive(proxy, type, event)
        }, Unmanaged.passUnretained(self).toOpaque()) else { return nil }
        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0) else {
            CFMachPortInvalidate(port)
            return nil
        }
        self.port = port
        // The callback's reference, given back once the tap has left the chain.
        _ = Unmanaged.passRetained(self)
        CFRunLoopAddSource(thread.runLoop, source, .commonModes)
        Self.system.enable(port, true)
    }

    convenience init?(_ events: [CGEventType], at location: CGEventTapLocation = .cgSessionEventTap,
                      place: CGEventTapPlacement = .headInsertEventTap, options: CGEventTapOptions = .defaultTap,
                      on thread: InputThread = .main, resumes: @escaping () -> Bool = { EventTap.mayRun },
                      lost: @escaping () -> Void = {}, handler: @escaping Handler) {
        self.init(Self.mask(events), at: location, place: place, options: options, on: thread,
                  resumes: resumes, lost: lost, handler: handler)
    }

    /// Whether events still arrive.
    var isEnabled: Bool {
        lock.withLock { port.map { CFMachPortIsValid($0) && Self.system.isEnabled($0) } ?? false }
    }

    /// Turns the tap back on, unless it has been stopped.
    func resume() {
        // Under the lock: a stop must not lose a race to this.
        lock.withLock { if let port { Self.system.enable(port, true) } }
    }

    /// Ends the tap at once, from any thread and also from its own handler. A
    /// disabled tap would keep its place in the chain, so its thread gives it
    /// back once a handler that may be running there has returned.
    func stop() {
        guard let port = lock.withLock({ () -> CFMachPort? in
            defer { self.port = nil }
            return self.port
        }) else { return }
        Self.system.enable(port, false)
        CFRunLoopPerformBlock(thread.runLoop, CFRunLoopMode.commonModes.rawValue) { [self] in
            CFMachPortInvalidate(port) // and its source with it
            Unmanaged.passUnretained(self).release()
        }
        CFRunLoopWakeUp(thread.runLoop)
    }

    private func receive(_ proxy: CGEventTapProxy, _ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        // Stopping a tap is reported to it like any other disable.
        guard lock.withLock({ port != nil }) else { return Unmanaged.passUnretained(event) }
        guard type == .tapDisabledByTimeout || type == .tapDisabledByUserInput else {
            self.proxy = proxy
            defer { self.proxy = nil }
            return handler(type, event)
        }
        if resumes() {
            resume()
        } else {
            DispatchQueue.main.async { [self] in
                if lock.withLock({ port != nil }) { lost() }
            }
        }
        return Unmanaged.passUnretained(event)
    }
}

/// A tap that fails to start during a session handoff gets one more try once
/// the switch settles. Main thread only.
final class EventTapRetry {
    private var isUsed = false
    private var work: DispatchWorkItem?

    func schedule(_ sync: @escaping () -> Void) {
        guard !isUsed else { return }
        isUsed = true
        let work = DispatchWorkItem { [weak self] in
            self?.work = nil
            sync()
        }
        self.work = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    func reset() {
        work?.cancel()
        work = nil
        isUsed = false
    }
}
