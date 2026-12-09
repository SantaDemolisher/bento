// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

enum MouseNavigationDirection: Hashable, CaseIterable {
    case back
    case forward
}

/// Why a look through the frontmost app's menus pressed nothing.
enum MouseNavigationMenuMiss: Equatable {
    /// Only disabled items carry the shortcuts, and none was pressed.
    case disabled
    /// Every question was answered and no item carries the shortcuts.
    case absent
    /// A question timed out or the search hit its cap.
    case unanswered
}

enum MouseNavigationSupport {
    /// The standard Back and Forward side buttons in CoreGraphics numbering.
    static let backButtonNumber: Int64 = 3
    static let forwardButtonNumber: Int64 = 4

    static func direction(forButtonNumber buttonNumber: Int64) -> MouseNavigationDirection? {
        switch buttonNumber {
        case backButtonNumber: return .back
        case forwardButtonNumber: return .forward
        default: return nil
        }
    }

    /// What apps declare the two commands as; `MouseNavigationKeys` reports
    /// where macOS moved them on the current keyboard.
    static func commandCharacter(for direction: MouseNavigationDirection) -> String {
        direction == .back ? "[" : "]"
    }

    /// Only a single visible character is a usable key equivalent.
    static func sanitizedCommandCharacter(_ keyEquivalent: String) -> String? {
        guard keyEquivalent.count == 1,
              let scalar = keyEquivalent.unicodeScalars.first,
              !CharacterSet.whitespacesAndNewlines.contains(scalar),
              !CharacterSet.controlCharacters.contains(scalar) else { return nil }
        return keyEquivalent
    }

    /// Menus report shortcut keys in upper case ("Ö" for ö), so compare
    /// case-insensitively.
    static func matchesCommand(menuCharacter: String?,
                               menuModifiers: UInt32?,
                               character: String,
                               modifiers: UInt32) -> Bool {
        guard let menuCharacter, let menuModifiers else { return false }
        return menuCharacter.uppercased() == character.uppercased() && menuModifiers == modifiers
    }

    /// The AX menu modifier value: 0 is Command alone, then Shift, Option,
    /// Control and "no Command" bits. An upper case letter implies Shift.
    static func menuModifiers(shift: Bool, option: Bool, control: Bool,
                              command: Bool, character: String) -> UInt32 {
        var value: UInt32 = 0
        if shift || isUpperCaseLetter(character) { value |= 1 }
        if option { value |= 2 }
        if control { value |= 4 }
        if !command { value |= 8 }
        return value
    }

    private static func isUpperCaseLetter(_ character: String) -> Bool {
        guard let first = character.first, first.isLetter else { return false }
        return first.isUppercase
    }

    /// The menu item to press, the index of its shortcut, and whether it read
    /// enabled. An enabled item wins. Otherwise a lone disabled item from a
    /// complete search is pressed anyway: menus report Back as disabled for
    /// about a second after Forward, and AppKit ignores a press on an item
    /// that really is off. With two candidates either could be the real one.
    static func itemToPress<Item>(enabled: [Item?], disabled: [[Item]], searchedInFull: Bool)
        -> (item: Item, shortcut: Int, readEnabled: Bool)? {
        if let index = enabled.firstIndex(where: { $0 != nil }), let item = enabled[index] {
            return (item, index, true)
        }
        let found = disabled.enumerated().flatMap { index, items in
            items.map { (shortcut: index, item: $0) }
        }
        guard searchedInFull, found.count == 1, let only = found.first else { return nil }
        return (only.item, only.shortcut, false)
    }

    static func miss(sawDisabledItem: Bool, answeredInFull: Bool) -> MouseNavigationMenuMiss {
        if sawDisabledItem { return .disabled }
        return answeredInFull ? .absent : .unanswered
    }

    /// Only an app that verifiably has neither command gets the raw click
    /// back (it may handle the button itself), and only while the press,
    /// the pointer and the front app still all belong to it.
    static func returnsClick(miss: MouseNavigationMenuMiss,
                             appStillInFront: Bool,
                             pressedOverApp: Bool,
                             pointerOverApp: Bool) -> Bool {
        miss == .absent && appStillInFront && pressedOverApp && pointerOverApp
    }

    /// Virtual machines and remote screens: the raw press belongs to the
    /// guest, and there is no menu command to press.
    static let passThroughBundleIDs: Set<String> = [
        "com.parallels.desktop.console",
        "com.vmware.fusion",
        "com.utmapp.UTM",
        "org.virtualbox.app.VirtualBoxVM",
        "com.apple.ScreenSharing",
        "com.microsoft.rdc.macos",
        "com.codeweavers.CrossOver",
        "com.isaacmarovitz.Whisky",
        "com.moonlight-stream.Moonlight",
    ]

    /// Navigates with the side buttons natively, with no menu items.
    static let passThroughBundleIDPrefixes = ["org.mozilla."]

    static func nativeWebHandlers(urlHandlers: Set<String>,
                                  documentHandlers: Set<String>) -> Set<String> {
        urlHandlers.intersection(documentHandlers)
    }

    static func shouldRefreshWebHandlers(isApplicationActivation: Bool,
                                         activatedPID: pid_t?,
                                         ownPID: pid_t) -> Bool {
        !isApplicationActivation || activatedPID == ownPID
    }

    static func shouldPassThrough(bundleIdentifier: String?,
                                  webURLHandlers: Set<String> = []) -> Bool {
        guard let bundleIdentifier else { return false }
        if passThroughBundleIDs.contains(bundleIdentifier) { return true }
        if passThroughBundleIDPrefixes.contains(where: { bundleIdentifier.hasPrefix($0) }) {
            return true
        }
        // Third-party browsers normally own Back and Forward themselves.
        // Apple apps stay on the menu-command path, including the system browser.
        return !bundleIdentifier.hasPrefix("com.apple.")
            && webURLHandlers.contains(bundleIdentifier)
    }
}
