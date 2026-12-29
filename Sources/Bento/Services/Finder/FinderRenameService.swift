// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import ApplicationServices
import Carbon.HIToolbox
import CoreGraphics
import Foundation

/// Turns one chosen key combination into Finder's native Rename command.
/// Unrelated keys stay on the tap thread's fast path, and the tap only lives
/// while the feature is on and Accessibility is available.
final class FinderRenameService {
    static let shared = FinderRenameService()

    private static let finderBundleID = "com.apple.finder"

    private let routeLock = NSLock()
    private var routeShortcut = GlobalShortcut.finderRenameDefault

    private static let thread = InputThread("Bento Finder Rename")
    private var tap: EventTap?

    private init() {
        SessionActivity.shared.onChange { [weak self] _ in self?.syncWithPreferences() }
    }

    func syncWithPreferences() {
        let shortcut = GlobalShortcut.saved(for: DefaultsKey.finderRenameShortcut,
                                            fallback: .finderRenameDefault)
        routeLock.withLock { routeShortcut = shortcut }
        guard AppFeature.finderRename.isAvailable,
              UserDefaults.standard.bool(forKey: DefaultsKey.finderRenameEnabled), EventTap.mayRun
        else { return suspend() }
        // A tail-append tap only sees a symbolic hotkey once it is claimed.
        SystemShortcutTakeover.claim(DefaultsKey.finderRenameShortcut, shortcut: shortcut)
        guard let tap else {
            // The Super Key decorates shortcuts before this tap sees them.
            tap = EventTap([.keyDown], place: .tailAppendEventTap, on: Self.thread,
                           lost: syncWithPreferences, handler: route)
            // Without a tap nobody answers a taken-over key, so give it
            // back rather than leaving the shortcut dead.
            if tap == nil { SystemShortcutTakeover.release(DefaultsKey.finderRenameShortcut) }
            return
        }
        tap.resume()
    }

    func suspend() {
        // The claim goes with the tap, so the key goes back to macOS.
        SystemShortcutTakeover.release(DefaultsKey.finderRenameShortcut)
        tap?.stop()
        tap = nil
    }

    /// Runs on the tap thread. Every unrelated key returns after an in-memory
    /// comparison; Finder and Accessibility are consulted only for the chosen
    /// combination.
    private func route(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let shortcut = routeLock.withLock { routeShortcut }
        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        let modifiers = GlobalShortcutModifiers(cgFlags: event.flags)
        guard shortcut.matches(keyCode: keyCode, modifiers: modifiers),
              AXIsProcessTrusted(),
              let front = NSWorkspace.shared.frontmostApplication,
              front.bundleIdentifier == Self.finderBundleID,
              FinderRenameSupport.acceptsFocusedRole(focusedRole(for: front.processIdentifier)),
              let replacement = event.copy()
        else { return Unmanaged.passUnretained(event) }

        replacement.setIntegerValueField(.keyboardEventKeycode, value: Int64(kVK_Return))
        replacement.flags = []
        return Unmanaged.passRetained(replacement)
    }

    private func focusedRole(for pid: pid_t) -> String? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.15)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString,
                                            &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID()
        else { return nil }
        let element = focused as! AXUIElement
        var role: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString,
                                            &role) == .success,
              let role, CFGetTypeID(role) == CFStringGetTypeID()
        else { return nil }
        return role as? String
    }
}
