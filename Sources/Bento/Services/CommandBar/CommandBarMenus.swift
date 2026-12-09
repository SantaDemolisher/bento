// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import ApplicationServices

/// One menu command of the app in front, as the bar offers it.
struct CommandBarMenuItem {
    /// Menu titles from the bar down to the parent, for example ["Format", "Font"].
    let path: [String]
    let title: String
    /// The item's own keyboard shortcut, shown so the person learns it.
    let shortcut: String?
    let element: AXUIElement
}

/// Reads the front app's menu bar through Accessibility, off the main
/// thread, so the bar can run any of its commands.
enum CommandBarMenus {
    private static let maximumDepth = 4
    private static let maximumItems = 400
    private static let skippedTopLevelTitles: Set<String> = ["Apple", "Window", "Help"]

    /// The menu commands of `pid`. Blocking: call it off the main thread.
    static func items(for pid: pid_t) -> [CommandBarMenuItem] {
        guard AXIsProcessTrusted() else { return [] }
        let app = AXUIElementCreateApplication(pid)
        // A hung app must not hold the walk.
        AXUIElementSetMessagingTimeout(app, 0.35)
        guard let menuBar = copyElement(app, kAXMenuBarAttribute) else { return [] }

        var collected: [CommandBarMenuItem] = []
        for menu in children(of: menuBar) {
            guard let title = copyString(menu, kAXTitleAttribute), !title.isEmpty,
                  !skippedTopLevelTitles.contains(title) else { continue }
            for child in children(of: menu) {
                collect(child, path: [title], into: &collected, depth: 1)
                if collected.count >= maximumItems { return collected }
            }
        }
        return collected
    }

    private static func collect(_ element: AXUIElement,
                                path: [String],
                                into collected: inout [CommandBarMenuItem],
                                depth: Int) {
        guard depth <= maximumDepth, collected.count < maximumItems else { return }
        let role = copyString(element, kAXRoleAttribute)
        if role == kAXMenuRole as String {
            for child in children(of: element) {
                collect(child, path: path, into: &collected, depth: depth + 1)
            }
            return
        }
        guard role == kAXMenuItemRole as String,
              let title = copyString(element, kAXTitleAttribute),
              !title.isEmpty else { return }

        let submenus = children(of: element)
        if !submenus.isEmpty {
            // A title that only opens another menu is not a command.
            for child in submenus {
                collect(child, path: path + [title], into: &collected, depth: depth + 1)
            }
            return
        }
        guard isEnabled(element) else { return }
        collected.append(CommandBarMenuItem(path: path,
                                            title: title,
                                            shortcut: shortcut(of: element),
                                            element: element))
    }

    /// Presses a menu command; the bar never activates, so the app stays in front.
    @discardableResult
    static func press(_ item: CommandBarMenuItem) -> Bool {
        AXUIElementPerformAction(item.element, kAXPressAction as CFString) == .success
    }

    // MARK: - Accessibility reading

    private static func children(of element: AXUIElement) -> [AXUIElement] {
        guard let raw = copyValue(element, kAXChildrenAttribute) else { return [] }
        // Check the type first: a wrong cast on an AX value crashes.
        guard CFGetTypeID(raw) == CFArrayGetTypeID() else { return [] }
        return (raw as? [AXUIElement]) ?? []
    }

    private static func copyElement(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        guard let raw = copyValue(element, attribute),
              CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        return (raw as! AXUIElement)
    }

    private static func copyString(_ element: AXUIElement, _ attribute: String) -> String? {
        guard let raw = copyValue(element, attribute),
              CFGetTypeID(raw) == CFStringGetTypeID() else { return nil }
        return (raw as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func copyValue(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success
        else { return nil }
        return value
    }

    private static func isEnabled(_ element: AXUIElement) -> Bool {
        guard let raw = copyValue(element, kAXEnabledAttribute),
              CFGetTypeID(raw) == CFBooleanGetTypeID() else { return true }
        return (raw as? Bool) ?? true
    }

    private static func shortcut(of element: AXUIElement) -> String? {
        guard let character = copyString(element, "AXMenuItemCmdChar"), !character.isEmpty
        else { return nil }
        var modifiers = 0
        if let raw = copyValue(element, "AXMenuItemCmdModifiers"),
           CFGetTypeID(raw) == CFNumberGetTypeID() {
            modifiers = (raw as? Int) ?? 0
        }
        // Carbon mask: shift 1, option 2, control 4; bit 8 drops Command.
        var glyphs = ""
        if modifiers & 0x04 != 0 { glyphs += "⌃" }
        if modifiers & 0x02 != 0 { glyphs += "⌥" }
        if modifiers & 0x01 != 0 { glyphs += "⇧" }
        if modifiers & 0x08 == 0 { glyphs += "⌘" }
        return glyphs + character.uppercased()
    }
}
