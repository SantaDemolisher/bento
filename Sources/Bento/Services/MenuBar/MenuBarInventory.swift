// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import ApplicationServices

/// One menu bar item as Bento shows it in Settings, the search and the
/// Bento Bar.
struct MenuBarItemInfo: Identifiable, Equatable {
    let key: String
    let name: String
    let owner: String
    let itemName: String
    let isSystemModule: Bool
    let position: Double
    let section: MenuBarLayoutSupport.Section
    /// Would sit under the notch of the built-in display.
    let underNotch: Bool
    let pid: pid_t?
    let isBento: Bool
    var measuredAXItem: MenuBarLayoutSupport.MeasuredAccessibilityItem? = nil
    var measuredElement: AXUIElement? = nil

    var id: String { key }

    /// Search terms: the name, the owner (bundle id or process) and the item.
    var searchNames: [String] { [name, owner, itemName] }

    var symbolName: String? {
        guard isSystemModule else { return nil }
        switch owner {
        case "WiFi": return "wifi"
        case "Battery": return "battery.75percent"
        case "Sound": return "speaker.wave.2.fill"
        case "Bluetooth": return "dot.radiowaves.left.and.right"
        case "FocusModes": return "moon.fill"
        case "NowPlaying": return "play.circle.fill"
        case "ScreenMirroring": return "rectangle.on.rectangle"
        case "Display": return "display"
        case "Clock": return "clock.fill"
        case "AudioVideoModule": return "video.fill"
        case "FaceTime": return "video.fill"
        case "Shortcuts": return "square.2.layers.3d.fill"
        case "KeyboardBrightness": return "light.max"
        default: return owner.hasPrefix("BentoBox") ? "switch.2" : "menubar.rectangle"
        }
    }
}

/// Reads which items are in the menu bar and where, without Accessibility:
/// macOS 27 keeps every item's position in MenuBarAgent's preferences, and
/// older systems keep it in each app's own domain. Accessibility, when
/// granted, adds the ability to open (press) and move items.
enum MenuBarInventory {
    /// Autosave names of Bento's own manager items.
    static let chevronName = "BentoMenuBarChevron"
    static let hiddenDividerName = "BentoMenuBarHiddenDivider"
    static let alwaysHiddenDividerName = "BentoMenuBarAlwaysHiddenDivider"
    static let clockName = "BentoMenuBarClock"
    /// Accessibility labels of the dividers, so a measured inventory can
    /// find them among Bento's own items.
    static let hiddenDividerLabel = "Bento hidden items divider"
    static let alwaysHiddenDividerLabel = "Bento always hidden items divider"

    static var ownBundleID: String { Bundle.main.bundleIdentifier ?? "" }

    /// Every remembered item, rightmost first.
    static func rawEntries() -> [MenuBarLayoutSupport.Entry] {
        if let agent = CFPreferencesCopyAppValue(MenuBarLayoutSupport.agentPositionsKey as CFString,
                                                 MenuBarLayoutSupport.agentDomain as CFString) as? [String: Any],
           !agent.isEmpty {
            return MenuBarLayoutSupport.entries(fromAgentPositions: agent)
        }
        // Before macOS 27: each running app's own domain.
        var entries: [MenuBarLayoutSupport.Entry] = []
        for app in NSWorkspace.shared.runningApplications {
            guard let bundleID = app.bundleIdentifier,
                  let domain = UserDefaults(suiteName: bundleID)?.dictionaryRepresentation() else { continue }
            entries += MenuBarLayoutSupport.legacyEntries(owner: bundleID, domain: domain)
        }
        return entries.sorted { $0.position < $1.position }
    }

    /// Names a running app answers to in the agent's keys: its bundle id,
    /// executable name and display name.
    static func runningOwners() -> (owners: Set<String>, apps: [String: NSRunningApplication]) {
        var owners = Set<String>()
        var apps: [String: NSRunningApplication] = [:]
        for app in NSWorkspace.shared.runningApplications {
            for name in [app.bundleIdentifier, app.executableURL?.lastPathComponent, app.localizedName].compactMap({ $0 }) {
                owners.insert(name)
                apps[name] = apps[name] ?? app
            }
        }
        return (owners, apps)
    }

    /// The width free to the right of the notch on the built-in display, or 0
    /// when no attached display has one.
    static func freeWidthRightOfNotch() -> Double {
        for screen in NSScreen.screens {
            if let right = screen.auxiliaryTopRightArea, screen.safeAreaInsets.top > 0 {
                return Double(right.width)
            }
        }
        return 0
    }

    static var hasNotchedScreen: Bool { freeWidthRightOfNotch() > 0 }

    /// The live inventory, rightmost first. With Accessibility it is complete
    /// and measured; without it, it holds the items macOS has remembered a
    /// position for (every item that was ever moved).
    static func items() -> [MenuBarItemInfo] {
        if accessibilityTrusted, let measured = measuredItems(), !measured.isEmpty {
            return measured
        }
        let raw = rawEntries()
        let (owners, apps) = runningOwners()
        let live = MenuBarLayoutSupport.live(raw, runningOwners: owners)
        let own = ownBundleID
        let ownPosition: (String) -> Double? = { name in
            live.first { $0.owner == own && $0.itemName == name }?.position
        }
        let hidden = ownPosition(hiddenDividerName)
        let always = ownPosition(alwaysHiddenDividerName)
        let notchWidth = freeWidthRightOfNotch()
        let visibleEntries = live.filter {
            MenuBarLayoutSupport.section(of: $0.position, hiddenDivider: hidden, alwaysHiddenDivider: always) == .visible
        }
        let overflow = Set(MenuBarLayoutSupport.overflowing(visibleEntries, availableWidth: notchWidth).map(\.key))
        let ownNames: Set<String> = [chevronName, hiddenDividerName, alwaysHiddenDividerName]
        return live.compactMap { entry in
            let isBento = entry.owner == own
            if isBento && ownNames.contains(entry.itemName) { return nil }
            let app = apps[entry.owner]
            let name: String
            if entry.isSystemModule {
                name = MenuBarLayoutSupport.displayName(forModule: entry.owner)
            } else if let extra = MenuBarLayoutSupport.displayName(forItemName: entry.itemName) {
                name = extra
            } else {
                name = app?.localizedName ?? entry.owner
            }
            return MenuBarItemInfo(key: entry.key, name: name, owner: entry.owner, itemName: entry.itemName,
                                   isSystemModule: entry.isSystemModule, position: entry.position,
                                   section: MenuBarLayoutSupport.section(of: entry.position, hiddenDivider: hidden,
                                                                         alwaysHiddenDivider: always),
                                   underNotch: overflow.contains(entry.key),
                                   pid: entry.isSystemModule ? controlCenterPID() : app?.processIdentifier,
                                   isBento: isBento)
        }
    }

    /// Every app's extras menu bar items read through Accessibility, placed
    /// in sections by comparing their x with Bento's own dividers.
    static func measuredItems() -> [MenuBarItemInfo]? {
        guard let screen = NSScreen.screens.first else { return nil }
        let own = ProcessInfo.processInfo.processIdentifier
        struct Found {
            let app: NSRunningApplication, index: Int, element: AXUIElement, frame: CGRect
            let measured: MenuBarLayoutSupport.MeasuredAccessibilityItem
            var title: String { measured.item.title }
            var identifier: String { measured.item.identifier }
        }
        var found: [Found] = []
        var ownFrames: [String: CGRect] = [:]
        for app in NSWorkspace.shared.runningApplications where !app.isTerminated {
            let element = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(element, 0.15)
            var extras: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, "AXExtrasMenuBar" as CFString, &extras) == .success,
                  let extras, CFGetTypeID(extras) == AXUIElementGetTypeID() else { continue }
            var children: CFTypeRef?
            guard AXUIElementCopyAttributeValue(extras as! AXUIElement, kAXChildrenAttribute as CFString, &children) == .success,
                  let elements = children as? [AXUIElement] else { continue }
            let items = elements.map(accessibilityItem)
            for (index, child) in elements.enumerated() {
                guard let frame = frame(of: child) else { continue }
                let item = items[index]
                if app.processIdentifier == own {
                    ownFrames[item.identifier.isEmpty ? item.title : item.identifier] = frame
                }
                found.append(Found(app: app, index: index, element: child, frame: frame,
                                   measured: .init(index: index, among: items)))
            }
        }
        guard !found.isEmpty else { return nil }
        // Bento's dividers: the widest own items when folded, else by label.
        let ownItems = found.filter { $0.app.processIdentifier == own }.sorted { $0.frame.minX < $1.frame.minX }
        let hiddenX = ownItems.first { $0.identifier == hiddenDividerName || $0.title == hiddenDividerLabel }?.frame.maxX
        let alwaysX = ownItems.first { $0.identifier == alwaysHiddenDividerName || $0.title == alwaysHiddenDividerLabel }?.frame.maxX
        let notch: ClosedRange<CGFloat>? = NSScreen.screens.compactMap { screen -> ClosedRange<CGFloat>? in
            guard screen.safeAreaInsets.top > 0, let left = screen.auxiliaryTopLeftArea,
                  let right = screen.auxiliaryTopRightArea, left.maxX < right.minX else { return nil }
            return left.maxX...right.minX
        }.first
        let right = screen.frame.maxX
        return found.filter { $0.app.processIdentifier != own }.map { item in
            let x = item.frame.minX
            let section: MenuBarLayoutSupport.Section =
                alwaysX.map { x < $0 } == true ? .alwaysHidden : (hiddenX.map { x < $0 } == true ? .hidden : .visible)
            let underNotch = notch.map { $0.overlaps(item.frame.minX...max(item.frame.minX, item.frame.maxX)) } ?? false
            let isControlCenter = item.app.bundleIdentifier == "com.apple.controlcenter"
            let name = item.title.isEmpty ? (item.app.localizedName ?? "Item") : item.title
            let owner = isControlCenter ? item.identifier.replacingOccurrences(of: "com.apple.menuextra.", with: "")
                : (item.app.bundleIdentifier ?? item.app.localizedName ?? "")
            return MenuBarItemInfo(key: "ax:\(item.app.processIdentifier):\(item.index)",
                                   name: isControlCenter ? name : (item.app.localizedName ?? name),
                                   owner: owner, itemName: item.identifier.isEmpty ? "Item-\(item.index)" : item.identifier,
                                   isSystemModule: false,
                                   position: Double(right - item.frame.maxX),
                                   section: section,
                                   underNotch: underNotch,
                                   pid: item.app.processIdentifier, isBento: false,
                                   measuredAXItem: item.measured, measuredElement: item.element)
        }
        .sorted { $0.position < $1.position }
    }

    /// Where one of Bento's own items is, read through Accessibility.
    static func ownItemFrame(named name: String) -> CGRect? {
        guard accessibilityTrusted else { return nil }
        let app = AXUIElementCreateApplication(ProcessInfo.processInfo.processIdentifier)
        var extras: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, "AXExtrasMenuBar" as CFString, &extras) == .success,
              let extras, CFGetTypeID(extras) == AXUIElementGetTypeID() else { return nil }
        var children: CFTypeRef?
        guard AXUIElementCopyAttributeValue(extras as! AXUIElement, kAXChildrenAttribute as CFString, &children) == .success,
              let elements = children as? [AXUIElement] else { return nil }
        let label = name == hiddenDividerName ? hiddenDividerLabel
            : name == alwaysHiddenDividerName ? alwaysHiddenDividerLabel : "Show hidden menu bar items"
        for element in elements {
            let identifier = string(element, "AXIdentifier") ?? ""
            let title = string(element, kAXTitleAttribute) ?? string(element, kAXDescriptionAttribute) ?? ""
            if identifier == name || title == label, let frame = frame(of: element) { return frame }
        }
        return nil
    }

    static func icon(for item: MenuBarItemInfo) -> NSImage? {
        if let symbol = item.symbolName {
            return NSImage(systemSymbolName: symbol, accessibilityDescription: item.name)
        }
        guard let pid = item.pid, let app = NSRunningApplication(processIdentifier: pid) else {
            return NSImage(systemSymbolName: "app.dashed", accessibilityDescription: item.name)
        }
        return app.icon
    }

    static func controlCenterPID() -> pid_t? {
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.controlcenter").first?.processIdentifier
    }

    // MARK: Accessibility (optional)

    static var accessibilityTrusted: Bool { AXIsProcessTrusted() }

    /// The item's accessibility element: the app's extras menu bar children,
    /// or nil unless one clearly matches this item.
    static func element(for item: MenuBarItemInfo) -> AXUIElement? {
        guard accessibilityTrusted, let pid = item.pid else { return nil }
        let app = AXUIElementCreateApplication(pid)
        var extras: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, "AXExtrasMenuBar" as CFString, &extras) == .success,
              let extras, CFGetTypeID(extras) == AXUIElementGetTypeID() else { return nil }
        var children: CFTypeRef?
        guard AXUIElementCopyAttributeValue(extras as! AXUIElement, kAXChildrenAttribute as CFString, &children) == .success,
              let elements = children as? [AXUIElement], !elements.isEmpty else { return nil }
        return MenuBarLayoutSupport.accessibilityIndex(
            itemName: item.itemName, owner: item.owner, name: item.name, isSystemModule: item.isSystemModule,
            measured: item.measuredAXItem,
            sameElement: item.measuredElement.flatMap { elements.firstIndex(of: $0) },
            children: elements.map(accessibilityItem)
        ).map { elements[$0] }
    }

    private static func accessibilityItem(_ element: AXUIElement) -> MenuBarLayoutSupport.AccessibilityItem {
        .init(identifier: string(element, "AXIdentifier") ?? "",
              title: string(element, kAXTitleAttribute) ?? string(element, kAXDescriptionAttribute) ?? "")
    }

    private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    static func frame(of element: AXUIElement) -> CGRect? {
        var positionValue: CFTypeRef?
        var sizeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &positionValue) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeValue) == .success,
              let positionValue, let sizeValue else { return nil }
        var point = CGPoint.zero
        var size = CGSize.zero
        AXValueGetValue(positionValue as! AXValue, .cgPoint, &point)
        AXValueGetValue(sizeValue as! AXValue, .cgSize, &size)
        return CGRect(origin: point, size: size)
    }

    /// Opens the item's menu. Returns false without Accessibility.
    @discardableResult
    static func press(_ item: MenuBarItemInfo) -> Bool {
        guard let element = element(for: item) else { return false }
        return AXUIElementPerformAction(element, kAXPressAction as CFString) == .success
    }

    /// Moves an item by Command-dragging it to `targetX` (global, top-left
    /// origin coordinates), the way a person rearranges the bar. Needs
    /// Accessibility, which posting events requires.
    @discardableResult
    static func commandDrag(_ item: MenuBarItemInfo, toX targetX: CGFloat) -> Bool {
        guard let element = element(for: item), let frame = frame(of: element) else { return false }
        let start = CGPoint(x: frame.midX, y: frame.midY)
        let end = CGPoint(x: targetX, y: frame.midY)
        let source = CGEventSource(stateID: .hidSystemState)
        let original = CGEvent(source: nil)?.location
        func post(_ type: CGEventType, _ point: CGPoint) {
            guard let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point,
                                      mouseButton: .left) else { return }
            event.flags = .maskCommand
            event.post(tap: .cghidEventTap)
        }
        post(.leftMouseDown, start)
        let steps = 12
        for step in 1...steps {
            let t = CGFloat(step) / CGFloat(steps)
            post(.leftMouseDragged, CGPoint(x: start.x + (end.x - start.x) * t, y: start.y))
            usleep(8_000)
        }
        post(.leftMouseUp, end)
        if let original { CGWarpMouseCursorPosition(original) }
        return true
    }

    // MARK: Writing a layout (no Accessibility; restarts the menu bar)

    /// The defaults command that moves items by rewriting MenuBarAgent's
    /// positions, followed by a menu bar restart. Shown to the person (and
    /// copied) rather than run silently: it rearranges every app's items.
    static func layoutCommands(positions: [String: Double]) -> String {
        let pairs = positions.sorted { $0.value < $1.value }.map { key, value in
            "'\(key.replacingOccurrences(of: "'", with: "'\\''"))' -float \(value)"
        }.joined(separator: " ")
        return "defaults write \(MenuBarLayoutSupport.agentDomain) \(MenuBarLayoutSupport.agentPositionsKey) -dict-add \(pairs)\n"
            + "killall MenuBarAgent"
    }

    /// Applies new positions to MenuBarAgent and restarts it so they take.
    /// Only ever called from an explicit, confirmed action in Settings.
    static func applyLayout(positions: [String: Double]) {
        var current = (CFPreferencesCopyAppValue(MenuBarLayoutSupport.agentPositionsKey as CFString,
                                                 MenuBarLayoutSupport.agentDomain as CFString) as? [String: Any]) ?? [:]
        for (key, value) in positions { current[key] = value }
        CFPreferencesSetAppValue(MenuBarLayoutSupport.agentPositionsKey as CFString, current as CFDictionary,
                                 MenuBarLayoutSupport.agentDomain as CFString)
        CFPreferencesAppSynchronize(MenuBarLayoutSupport.agentDomain as CFString)
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        task.arguments = ["MenuBarAgent"]
        try? task.run()
    }

    // MARK: Item spacing (global; applied only on request)

    static func currentSpacing() -> MenuBarItemSpacing? {
        func read(_ key: String) -> Int? {
            CFPreferencesCopyValue(key as CFString, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser,
                                   kCFPreferencesCurrentHost) as? Int
        }
        return MenuBarItemSpacing.matching(spacing: read(MenuBarItemSpacing.spacingKey),
                                           padding: read(MenuBarItemSpacing.paddingKey))
    }

    /// Writes the spacing for every app on this Mac and restarts the menu bar
    /// host so it takes; apps pick it up as they relaunch.
    static func applySpacing(_ spacing: MenuBarItemSpacing) {
        let values = spacing.values
        for (key, value) in [(MenuBarItemSpacing.spacingKey, values?.spacing),
                             (MenuBarItemSpacing.paddingKey, values?.padding)] {
            CFPreferencesSetValue(key as CFString, value.map { $0 as CFNumber }, kCFPreferencesAnyApplication,
                                  kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
        }
        CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        task.arguments = ["MenuBarAgent", "ControlCenter", "SystemUIServer"]
        try? task.run()
    }
}
