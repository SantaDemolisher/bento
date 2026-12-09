// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import Carbon.HIToolbox

/// Where Back and Forward actually sit on the current keyboard.
///
/// Where brackets need Option, macOS moves Command-[ and Command-] to another
/// key, and does the same to our own menu items. So the Settings Go menu, or a
/// hidden probe pair added for one run-loop turn, tells us the key the front
/// app's menu shows. Main thread only.
enum MouseNavigationKeys {
    /// The key a command ended up on, and the modifiers a menu reports for it.
    struct Shortcut: Equatable {
        var character: String
        var menuModifiers: UInt32
    }

    private static var resolved: [MouseNavigationDirection: Shortcut] = [:]

    /// The Go item first, then the probe's answer, then the declared bracket.
    static func shortcut(for direction: MouseNavigationDirection) -> Shortcut {
        if let item = NSApp?.mainMenu.flatMap({ SettingsWindow.navigationItem(for: direction, in: $0) }),
           let shortcut = shortcut(of: item) {
            return shortcut
        }
        return resolved[direction] ?? Shortcut(
            character: MouseNavigationSupport.commandCharacter(for: direction),
            menuModifiers: 0)
    }

    /// Asks the system where it put the two shortcuts; the answer lands on the
    /// next run-loop turn.
    static func refresh() {
        guard let mainMenu = NSApp?.mainMenu else { return }
        // Only the first item declaring a shortcut gets it, so skip the probe
        // while the Go menu exists.
        guard MouseNavigationDirection.allCases.contains(where: {
            SettingsWindow.navigationItem(for: $0, in: mainMenu) == nil
        }) else { return }
        let host = NSMenuItem()
        host.isHidden = true
        let menu = NSMenu()
        let probes = MouseNavigationDirection.allCases.map { direction -> (MouseNavigationDirection, NSMenuItem) in
            let item = NSMenuItem(title: "",
                                  action: nil,
                                  keyEquivalent: MouseNavigationSupport.commandCharacter(for: direction))
            item.keyEquivalentModifierMask = .command
            item.isHidden = true
            menu.addItem(item)
            return (direction, item)
        }
        host.submenu = menu
        mainMenu.addItem(host)

        DispatchQueue.main.async {
            for (direction, item) in probes {
                resolved[direction] = shortcut(of: item)
            }
            mainMenu.removeItem(host)
        }
    }

    /// Most likely first. The Go item can lag a keyboard switch (AppKit
    /// re-localizes an inactive app's menu late), so the bracket follows it.
    static func candidates(for direction: MouseNavigationDirection) -> [Shortcut] {
        let declared = Shortcut(character: MouseNavigationSupport.commandCharacter(for: direction), menuModifiers: 0)
        let current = shortcut(for: direction)
        return current == declared ? [current] : [current, declared]
    }

    private static func shortcut(of item: NSMenuItem) -> Shortcut? {
        guard let character = MouseNavigationSupport
            .sanitizedCommandCharacter(item.keyEquivalent) else { return nil }
        let mask = item.keyEquivalentModifierMask
        return Shortcut(
            character: character,
            menuModifiers: MouseNavigationSupport.menuModifiers(
                shift: mask.contains(.shift),
                option: mask.contains(.option),
                control: mask.contains(.control),
                command: mask.contains(.command),
                character: character))
    }

    static func reset() { resolved.removeAll() }

    /// The key that types `character` on the current layout without Option.
    static func keyStroke(for character: String, command: Bool = false) -> (keyCode: CGKeyCode, needsShift: Bool)? {
        guard Thread.isMainThread,
              let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else {
            return nil
        }
        let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        return keyStroke(for: character, layout: data, command: command)
    }

    /// Some layouts, including Dvorak–QWERTY Command, have a distinct
    /// Command map. Resolve the same modifiers the caller will actually post.
    static func keyStroke(for character: String, layout: Data,
                           command: Bool) -> (keyCode: CGKeyCode, needsShift: Bool)? {
        // Prefer a key that types the character without Shift.
        for needsShift in [false, true] {
            for keyCode in UInt16(0)...127
                where keyCode != UInt16(kVK_ANSI_KeypadPlus) && keyCode != UInt16(kVK_ANSI_KeypadMinus)
                    && producedCharacter(from: layout, keyCode: keyCode, shift: needsShift, command: command) == character {
                return (CGKeyCode(keyCode), needsShift)
            }
        }
        // The US Command map reports "=" for Shift-Command-Equal (zoom in).
        if command, character == "+", let equal = keyStroke(for: "=", layout: layout, command: true) {
            return (equal.keyCode, true)
        }
        return nil
    }

    private static func producedCharacter(from layout: Data, keyCode: UInt16, shift: Bool, command: Bool) -> String? {
        var deadKeyState: UInt32 = 0
        var length = 0
        var characters = [UniChar](repeating: 0, count: 8)
        let modifiers = UInt32(((shift ? shiftKey : 0) | (command ? cmdKey : 0)) >> 8)
        let status = layout.withUnsafeBytes { raw -> OSStatus in
            guard let base = raw.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return -1 }
            return UCKeyTranslate(base,
                                  keyCode,
                                  UInt16(kUCKeyActionDown),
                                  modifiers,
                                  UInt32(LMGetKbdType()),
                                  UInt32(kUCKeyTranslateNoDeadKeysBit),
                                  &deadKeyState,
                                  characters.count,
                                  &length,
                                  &characters)
        }
        guard status == noErr, length > 0 else { return nil }
        return String(utf16CodeUnits: characters, count: length)
    }
}
