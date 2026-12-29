// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import ApplicationServices
import Carbon.HIToolbox

/// Takes the opted-in ⌘Space press before macOS's symbolic hotkey sees it.
/// macOS can re-enable Spotlight while Bento still owns the Carbon hotkey.
/// Carbon and the symbolic hotkey claim remain the fallback for Secure Input
/// and for Macs that haven't granted Bento Accessibility.
final class CommandBarSpotlightShortcut {
    static let combination = GlobalShortcut(keyCode: Int64(kVK_Space), modifiers: [.command])
    static let symbolicHotKeyID: Int32 = 64

    static var isConfigured: Bool {
        GlobalShortcut.saved(for: DefaultsKey.commandBarShortcut, fallback: .commandBarDefault) == combination
            && SystemShortcutTakeover.isTakenOver(DefaultsKey.commandBarShortcut)
    }

    private var tap: EventTap?
    private var swallowedSpace = false
    var onPress: () -> Bool = { false }

    func sync(enabled: Bool) {
        guard enabled, AXIsProcessTrusted() else { return stop() }
        if let tap { return tap.resume() }
        tap = EventTap([.keyDown, .keyUp], at: .cghidEventTap, resumes: { [self] in
            swallowedSpace = false
            return true
        }, handler: handle)
    }

    func stop() {
        tap?.stop()
        tap = nil
        swallowedSpace = false
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        guard event.getIntegerValueField(.keyboardEventKeycode) == Self.combination.keyCode else {
            return Unmanaged.passUnretained(event)
        }
        if type == .keyUp, swallowedSpace {
            swallowedSpace = false
            return nil
        }
        if type == .keyDown, event.getIntegerValueField(.keyboardEventAutorepeat) != 0 {
            return swallowedSpace ? nil : Unmanaged.passUnretained(event)
        }
        if type == .keyDown, !event.flags.contains(.maskSecondaryFn),
           GlobalShortcutModifiers(cgFlags: event.flags) == Self.combination.modifiers, onPress() {
            swallowedSpace = true
            return nil
        }
        return Unmanaged.passUnretained(event)
    }
}
