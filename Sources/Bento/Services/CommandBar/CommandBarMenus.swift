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
        guard AccessibilityPort.current.isTrusted() else { return [] }
        // A hung app must not hold the walk.
        guard let menuBar = AXUIElement.app(pid).axElement(kAXMenuBarAttribute) else { return [] }

        var collected: [CommandBarMenuItem] = []
        for menu in menuBar.axChildren {
            guard let title = title(of: menu), !title.isEmpty,
                  !skippedTopLevelTitles.contains(title) else { continue }
            for child in menu.axChildren {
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
        let role = element.axRole
        if role == kAXMenuRole as String {
            for child in element.axChildren {
                collect(child, path: path, into: &collected, depth: depth + 1)
            }
            return
        }
        guard role == kAXMenuItemRole as String,
              let title = title(of: element),
              !title.isEmpty else { return }

        let submenus = element.axChildren
        if !submenus.isEmpty {
            // A title that only opens another menu is not a command.
            for child in submenus {
                collect(child, path: path + [title], into: &collected, depth: depth + 1)
            }
            return
        }
        guard element.axBool(kAXEnabledAttribute) != false else { return }
        collected.append(CommandBarMenuItem(path: path,
                                            title: title,
                                            shortcut: shortcut(of: element),
                                            element: element))
    }

    /// Presses a menu command; the bar never activates, so the app stays in front.
    @discardableResult
    static func press(_ item: CommandBarMenuItem) -> Bool {
        item.element.axPerform(kAXPressAction)
    }

    private static func title(of element: AXUIElement) -> String? {
        element.axString(kAXTitleAttribute)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func shortcut(of element: AXUIElement) -> String? {
        guard let character = element.axString(kAXMenuItemCmdCharAttribute)?
            .trimmingCharacters(in: .whitespacesAndNewlines), !character.isEmpty else { return nil }
        let modifiers = element.axValue(kAXMenuItemCmdModifiersAttribute) as? Int ?? 0
        // Carbon mask: shift 1, option 2, control 4; bit 8 drops Command.
        var glyphs = ""
        if modifiers & 0x04 != 0 { glyphs += "⌃" }
        if modifiers & 0x02 != 0 { glyphs += "⌥" }
        if modifiers & 0x01 != 0 { glyphs += "⇧" }
        if modifiers & 0x08 == 0 { glyphs += "⌘" }
        return glyphs + character.uppercased()
    }
}
