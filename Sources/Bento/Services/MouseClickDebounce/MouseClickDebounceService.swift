// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

/// Filters a complete accidental click right after a healthy one; nothing is
/// ever delayed.
final class MouseClickDebounceService {
    static let shared = MouseClickDebounceService()

    private static let ownProcessID = Int64(getpid())

    private static let events: [CGEventType] = [
        .leftMouseDown, .leftMouseDragged, .leftMouseUp, .rightMouseDown, .rightMouseDragged, .rightMouseUp,
        .otherMouseDown, .otherMouseDragged, .otherMouseUp,
    ]

    private let eventLock = NSLock()
    private static let thread = InputThread("Bento Mouse Click Debounce")
    private var tap: EventTap?
    private var sleepObservers: [NSObjectProtocol] = []
    private var state = MouseClickDebounceState()
    private var config = MouseClickDebounceConfig(
        enabled: false,
        windowMilliseconds: Defaults.defaultMouseClickDebounceWindowMs
    )

    private init() {
        SessionActivity.shared.onChange { [weak self] _ in
            self?.syncWithPreferences()
        }
    }

    func syncWithPreferences() {
        let wanted = AppFeature.mouseClickDebounce.isAvailable
            && UserDefaults.standard.bool(forKey: DefaultsKey.mouseClickDebounceEnabled)
        let shouldRun = wanted && EventTap.mayRun
        let nextConfig = MouseClickDebounceConfig(
            enabled: shouldRun,
            windowMilliseconds: Defaults.sanitizedMouseClickDebounceWindow(
                UserDefaults.standard.integer(forKey: DefaultsKey.mouseClickDebounceWindowMs)
            )
        )
        eventLock.withLock {
            config = nextConfig
        }

        guard shouldRun else { return suspend() }
        installSleepObservers()
        if let tap { return tap.resume() }
        // The last tap can still have been handling a press while it was stopped.
        eventLock.withLock { state.reset() }
        tap = EventTap(Self.events, at: .cghidEventTap, on: Self.thread, resumes: { [self] in
            eventLock.withLock { state.reset() }
            return EventTap.mayRun
        }, lost: syncWithPreferences, handler: handle)
    }

    func suspend() {
        removeSleepObservers()
        tap?.stop()
        tap = nil
    }

    private func installSleepObservers() {
        guard sleepObservers.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter
        sleepObservers = [
            center.addObserver(forName: NSWorkspace.willSleepNotification,
                               object: nil, queue: .main) { [weak self] _ in
                guard let self else { return }
                self.eventLock.withLock {
                    self.state.reset()
                }
            },
            center.addObserver(forName: NSWorkspace.didWakeNotification,
                               object: nil, queue: .main) { [weak self] _ in
                guard let self else { return }
                self.suspend()
                self.syncWithPreferences()
            },
        ]
    }

    private func removeSleepObservers() {
        let center = NSWorkspace.shared.notificationCenter
        for observer in sleepObservers {
            center.removeObserver(observer)
        }
        sleepObservers.removeAll()
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        guard event.getIntegerValueField(.eventSourceUnixProcessID) != Self.ownProcessID,
              let input = MouseClickDebounceInput.resolve(
                type: type,
                buttonNumber: event.getIntegerValueField(.mouseEventButtonNumber)
              ) else {
            return Unmanaged.passUnretained(event)
        }

        let shouldSuppress = eventLock.withLock {
            state.shouldSuppress(
                button: input.button,
                event: input.event,
                timestampNanoseconds: EventTimestamp.nanoseconds(of: event),
                config: config
            )
        }
        return shouldSuppress ? nil : Unmanaged.passUnretained(event)
    }
}
