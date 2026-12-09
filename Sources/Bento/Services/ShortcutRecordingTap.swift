// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import ApplicationServices
import CoreGraphics
import Foundation

/// While a shortcut field records, this tap swallows key presses ahead of the
/// system and other apps and hands them to the field, so recording Command-Q
/// does not quit anything. It lingers only to swallow the releases of keys
/// still held when recording ends. One field records at a time; main thread
/// only. Without Accessibility the field falls back to view events.
enum ShortcutRecordingTap {
    private static var tap: CFMachPort?
    private static var runLoopSource: CFRunLoopSource?
    private static var handler: ((Int64, GlobalShortcutModifiers, CGEventFlags) -> Void)?
    /// Keys whose original Down was swallowed and whose Up is still owed.
    private static var heldKeyCodes: Set<Int64> = []
    private static var drainWatchdog: DispatchWorkItem?
    /// This tap runs ahead of the super key's, so F18 arrives bare; reading it
    /// the same way records the combination as it will be pressed later.
    private static var superState = SuperKeySupport.State()
    private static var superKeyTap: CFMachPort?
    private static var observingSession = false

    /// False without Accessibility; the caller keeps its ordinary event path.
    @discardableResult
    static func begin(_ newHandler: @escaping (Int64, GlobalShortcutModifiers, CGEventFlags) -> Void) -> Bool {
        drainWatchdog?.cancel()
        drainWatchdog = nil
        resetSuperKey()
        // Before the Accessibility check: a resign must still end the capture.
        if !observingSession {
            observingSession = true
            SessionActivity.shared.onChange { if !$0 { tearDown(); ShortcutCapture.end() } }
        }
        // A tap the system disabled behind our back reads as dead; rebuild.
        if let tap, !CGEvent.tapIsEnabled(tap: tap) {
            tearDown()
        }
        if tap == nil {
            guard AXIsProcessTrusted() else { return false }
            let mask = (CGEventMask(1) << CGEventType.keyDown.rawValue)
                | (CGEventMask(1) << CGEventType.keyUp.rawValue)
            guard let created = CGEvent.tapCreate(
                tap: .cghidEventTap,
                place: .headInsertEventTap,
                options: .defaultTap,
                eventsOfInterest: mask,
                callback: { _, type, event, _ in
                    ShortcutRecordingTap.handle(type: type, event: event)
                },
                userInfo: nil
            ) else { return false }
            tap = created
            let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, created, 0)
            runLoopSource = source
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            CGEvent.tapEnable(tap: created, enable: true)
        }
        handler = newHandler
        return true
    }

    /// Safe to call twice and when begin failed. If keys are still down, the
    /// tap lingers to swallow their releases.
    static func end() {
        handler = nil
        guard tap != nil else { return }
        if !heldKeyCodes.isEmpty {
            armDrainWatchdog()
        } else {
            tearDown()
        }
    }

    /// Each swallowed autorepeat re-arms it, so the tap dies after a second
    /// of silence, never mid-hold.
    private static func armDrainWatchdog() {
        drainWatchdog?.cancel()
        let watchdog = DispatchWorkItem { tearDown() }
        drainWatchdog = watchdog
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: watchdog)
    }

    private static func tearDown() {
        drainWatchdog?.cancel()
        drainWatchdog = nil
        heldKeyCodes.removeAll()
        handler = nil
        resetSuperKey()
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        }
        tap = nil
        runLoopSource = nil
    }

    /// A keyboard can disappear on wake and return under the same event tap.
    static func resetSuperKey() {
        superKeyTap = nil
        superState.reset()
    }

    private static func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if SessionActivity.shared.isActive, AXIsProcessTrusted(), let tap {
                CGEvent.tapEnable(tap: tap, enable: true)
            } else {
                DispatchQueue.main.async { tearDown(); ShortcutCapture.end() }
            }
            return Unmanaged.passUnretained(event)
        }
        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
        if let handler {
            if type == .keyDown {
                if !isRepeat { heldKeyCodes.insert(keyCode) }
            } else if heldKeyCodes.remove(keyCode) == nil {
                // A key held before recording began still needs its Up.
                return Unmanaged.passUnretained(event)
            }
            // A held super key records as the modifiers it stands for.
            var heldModifiers: GlobalShortcutModifiers = []
            let keyboard = SuperKeyService.shared.keyboardTapForRecording
            if keyboard !== superKeyTap {
                superState.reset()
                superKeyTap = keyboard
            }
            let superEvent: SuperKeySupport.Event
            if keyCode == SuperKeySupport.triggerKeyCode {
                let timestamp = EventTimestamp.nanoseconds(of: event)
                superEvent = type == .keyDown
                    ? .triggerDown(
                        isRepeat: isRepeat,
                        hasPrimaryModifiers: !GlobalShortcutModifiers(cgFlags: event.flags).isEmpty,
                        timestamp: timestamp
                    )
                    : .triggerUp(timestamp: timestamp)
            } else {
                superEvent = .otherKey
            }
            if superState.shouldCapture(superEvent, enabled: keyboard != nil) {
                switch superState.decide(superEvent) {
                case .swallow, .soloTap(repeated: _), .soloHold(repeated: _): return nil
                case .addModifiers: heldModifiers = SuperKeyService.shared.modifiers
                case .pass, .interceptAndRemap: break
                }
            }
            if type == .keyDown, !isRepeat {
                handler(keyCode, GlobalShortcutModifiers(cgFlags: event.flags).union(heldModifiers),
                        event.flags)
            }
            return nil
        }
        if heldKeyCodes.contains(keyCode) {
            if type == .keyUp {
                heldKeyCodes.remove(keyCode)
                if heldKeyCodes.isEmpty { tearDown() }
            } else if isRepeat {
                armDrainWatchdog()
            } else {
                // A fresh Down is a new press if the prior Up was missed.
                heldKeyCodes.remove(keyCode)
                if heldKeyCodes.isEmpty { tearDown() }
                return Unmanaged.passUnretained(event)
            }
            return nil
        }
        return Unmanaged.passUnretained(event)
    }
}
