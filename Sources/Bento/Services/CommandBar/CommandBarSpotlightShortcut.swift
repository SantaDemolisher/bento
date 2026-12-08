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

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var swallowedSpace = false
    var onPress: () -> Bool = { false }

    func sync(enabled: Bool) {
        guard enabled, AXIsProcessTrusted() else { stop(); return }
        guard tap == nil else { return }
        let mask = (CGEventMask(1) << CGEventType.keyDown.rawValue)
            | (CGEventMask(1) << CGEventType.keyUp.rawValue)
        guard let port = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap,
                                          options: .defaultTap, eventsOfInterest: mask,
                                          callback: { _, type, event, context in
            guard let context else { return Unmanaged.passUnretained(event) }
            let shortcut = Unmanaged<CommandBarSpotlightShortcut>.fromOpaque(context).takeUnretainedValue()
            return shortcut.handle(type, event: event)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()),
              let runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0) else { return }
        tap = port
        source = runLoopSource
        CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
    }

    func stop() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        source = nil
        tap = nil
        swallowedSpace = false
    }

    private func handle(_ type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            swallowedSpace = false
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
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
