// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import ApplicationServices
import Combine
import CoreGraphics
import Foundation

/// Suppresses accidental duplicate physical key presses inside a short window.
/// Auto-repeat and release follow the press, so accepted keys repeat normally.
final class KeyboardDebounceService: ObservableObject {
    static let shared = KeyboardDebounceService()

    @Published private(set) var isRunning = false

    private let eventLock = NSLock()
    private static let thread = InputThread("Bento Keyboard Debounce")
    private var tap: EventTap?
    private var state = KeyboardDebounceState()
    private var config = KeyboardDebounceConfig(enabled: false,
                                                globalWindowMs: Defaults.defaultKeyboardDebounceWindowMs,
                                                keyWindows: [:])

    private init() {
        SessionActivity.shared.onChange { [weak self] _ in self?.syncWithPreferences() }
    }

    func syncWithPreferences() {
        let nextConfig = KeyboardDebounceConfig(
            enabled: AppFeature.keyboardDebounce.isAvailable
                && UserDefaults.standard.bool(forKey: DefaultsKey.keyboardDebounceEnabled),
            globalWindowMs: Defaults.sanitizedKeyboardDebounceWindow(
                UserDefaults.standard.integer(forKey: DefaultsKey.keyboardDebounceWindowMs)
            ),
            keyWindows: KeyboardDebounceConfig.decodeKeyWindows(
                UserDefaults.standard.string(forKey: DefaultsKey.keyboardDebounceKeyWindows) ?? ""
            )
        )
        eventLock.withLock {
            config = nextConfig
        }

        guard nextConfig.enabled, EventTap.mayRun else { return suspend() }
        // Also what a tap stopped mid-press left behind.
        forgetPresses()
        if let tap {
            tap.resume()
        } else {
            tap = EventTap([.keyDown, .keyUp], at: .cghidEventTap, on: Self.thread, resumes: { [self] in
                forgetPresses()
                return EventTap.mayRun
            }, lost: syncWithPreferences, handler: handle)
        }
        publishRunning()
    }

    func suspend() {
        tap?.stop()
        tap = nil
        publishRunning()
    }

    private func forgetPresses() {
        eventLock.withLock { state.reset() }
    }

    private func publishRunning() {
        if isRunning != (tap != nil) { isRunning = tap != nil }
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        // Keys this app posts follow a real press on purpose.
        guard type == .keyDown || type == .keyUp, !OwnKeyEvent.isPosted(event) else {
            return Unmanaged.passUnretained(event)
        }

        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
        let timestamp = EventTimestamp.nanoseconds(of: event)
        let eventKind: KeyboardDebounceState.EventKind = type == .keyDown ? .keyDown : .keyUp
        let shouldSuppress = eventLock.withLock {
            state.shouldSuppress(keyCode: keyCode,
                                 isAutoRepeat: isRepeat,
                                 event: eventKind,
                                 timestampNanoseconds: timestamp,
                                 config: config)
        }
        if shouldSuppress {
            return nil
        }
        return Unmanaged.passUnretained(event)
    }
}

