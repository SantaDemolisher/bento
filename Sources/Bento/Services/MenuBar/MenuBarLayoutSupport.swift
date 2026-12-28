// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// How macOS remembers where each menu bar item sits, and what Bento derives
/// from it. Pure: no AppKit, no live defaults, so the rules are testable.
///
/// Where the order lives, by macOS version:
/// - macOS 27: `MenuBarAgent` hosts every status item as a scene and keeps one
///   dictionary, `TrailingItemPreferredPositions` in the `com.apple.MenuBarAgent`
///   domain, keyed `status:<bundle id or process>::<autosave name>` for app
///   items and `module:<name>` for Control Center modules (Wi-Fi, Sound…). The
///   value is the item's distance in points from the right end of the bar.
/// - macOS 26 and earlier: each app's own domain holds
///   `NSStatusItem Preferred Position <autosave name>` (same meaning) and
///   `NSStatusItem Visible <autosave name>`.
/// - macOS 26+: System Settings › Menu Bar › "Allow in the Menu Bar" is the
///   per-app on/off switch, stored by Control Center in its (TCC-protected)
///   group container; see `MenuBarAllowanceSupport`.
enum MenuBarLayoutSupport {
    struct AccessibilityItem: Equatable {
        let identifier: String
        let title: String

        func hasIdentifier(_ other: String) -> Bool { identifier.caseInsensitiveCompare(other) == .orderedSame }
        func hasTitle(_ other: String) -> Bool { title.caseInsensitiveCompare(other) == .orderedSame }
    }

    /// An icon as it was measured among its app's icons. What wasn't unique
    /// then can't identify it later, even if only one match is left.
    struct MeasuredAccessibilityItem: Equatable {
        let item: AccessibilityItem
        let identifierIsUnique: Bool
        let titleIsUnique: Bool

        init(index: Int, among items: [AccessibilityItem]) {
            let item = items[index]
            let sameIdentifier = items.filter { $0.hasIdentifier(item.identifier) }
            self.item = item
            identifierIsUnique = sameIdentifier.count == 1
            titleIsUnique = sameIdentifier.filter { $0.hasTitle(item.title) }.count == 1
        }
    }

    /// Which of the app's icons this is, or nil unless one clearly matches.
    static func accessibilityIndex(itemName: String, owner: String, name: String, isSystemModule: Bool,
                                   measured: MeasuredAccessibilityItem?, sameElement: Int?,
                                   children: [AccessibilityItem]) -> Int? {
        func isDistinctive(_ text: String) -> Bool {
            !text.isEmpty && [owner, name].allSatisfy { $0.caseInsensitiveCompare(text) != .orderedSame }
        }
        func only(_ matches: (AccessibilityItem) -> Bool) -> Int? {
            let found = children.indices.filter { matches(children[$0]) }
            return found.count == 1 ? found.first : nil
        }

        if let measured {
            let item = measured.item
            // An element reused for another icon could have a new identifier.
            if let sameElement, children[sameElement].hasIdentifier(item.identifier) { return sameElement }
            // The app may have replaced the icon.
            if measured.identifierIsUnique, isDistinctive(item.identifier) {
                return only { $0.hasIdentifier(item.identifier) }
            }
            if measured.titleIsUnique, isDistinctive(item.title) {
                return only { $0.hasIdentifier(item.identifier) && $0.hasTitle(item.title) }
            }
            return nil
        }

        guard isSystemModule ? !itemName.isEmpty : isDistinctive(itemName) else { return nil }
        func hasName(_ child: AccessibilityItem) -> Bool {
            child.hasIdentifier(itemName) || (isSystemModule && child.hasIdentifier("com.apple.menuextra." + itemName))
        }
        if children.contains(where: hasName) { return only(hasName) }
        return only { $0.hasTitle(itemName) || (isSystemModule && $0.hasTitle(name)) }
    }

    static func bentoBarFrame(size: CGSize, visibleFrame: CGRect, anchor: CGRect?,
                              screen: CGRect, pointer: CGPoint) -> CGRect {
        let width = min(size.width, max(1, visibleFrame.width - 16))
        let right: CGFloat
        if let anchor, screen.contains(CGPoint(x: anchor.midX, y: anchor.midY)) {
            right = anchor.maxX
        } else if pointer.y >= visibleFrame.maxY && screen.contains(pointer) {
            right = pointer.x
        } else {
            right = visibleFrame.maxX - 12
        }
        let x = min(max(right - width, visibleFrame.minX + 8), visibleFrame.maxX - width - 8)
        return CGRect(x: x, y: visibleFrame.maxY - size.height - 6, width: width, height: size.height)
    }

    static let agentDomain = "com.apple.MenuBarAgent"
    static let agentPositionsKey = "TrailingItemPreferredPositions"
    static let legacyPositionPrefix = "NSStatusItem Preferred Position "

    /// One remembered item.
    struct Entry: Equatable, Hashable {
        /// The raw key, e.g. `status:com.foo.app::Item-0` or `module:WiFi`.
        let key: String
        /// Bundle id or process name for app items, the module name for
        /// Control Center modules.
        let owner: String
        /// The status item's autosave name (`Item-0` when the app set none).
        let itemName: String
        let isSystemModule: Bool
        /// Points from the right end of the bar.
        let position: Double
    }

    /// Splits a `TrailingItemPreferredPositions` key. Returns nil for keys of a
    /// shape this build does not know.
    static func parseKey(_ key: String) -> (owner: String, itemName: String, isModule: Bool)? {
        if key.hasPrefix("module:") {
            let name = String(key.dropFirst("module:".count))
            return name.isEmpty ? nil : (name, name, true)
        }
        guard key.hasPrefix("status:") else { return nil }
        let body = key.dropFirst("status:".count)
        guard let range = body.range(of: "::") else { return nil }
        let owner = String(body[..<range.lowerBound])
        let item = String(body[range.upperBound...])
        guard !owner.isEmpty, !item.isEmpty else { return nil }
        return (owner, item, false)
    }

    static func makeKey(owner: String, itemName: String) -> String {
        "status:\(owner)::\(itemName)"
    }

    /// Entries from the agent's dictionary, rightmost first. Values may be
    /// numbers or numeric strings (`defaults` prints both).
    static func entries(fromAgentPositions raw: [String: Any]) -> [Entry] {
        raw.compactMap { key, value -> Entry? in
            guard let parts = parseKey(key), let position = number(value) else { return nil }
            return Entry(key: key, owner: parts.owner, itemName: parts.itemName,
                         isSystemModule: parts.isModule, position: position)
        }
        .sorted { $0.position == $1.position ? $0.key < $1.key : $0.position < $1.position }
    }

    /// Positions an app stored in its own domain (macOS 26 and earlier).
    static func legacyEntries(owner: String, domain: [String: Any]) -> [Entry] {
        domain.compactMap { key, value -> Entry? in
            guard key.hasPrefix(legacyPositionPrefix), let position = number(value) else { return nil }
            let name = String(key.dropFirst(legacyPositionPrefix.count))
            return Entry(key: makeKey(owner: owner, itemName: name), owner: owner, itemName: name,
                         isSystemModule: false, position: position)
        }
        .sorted { $0.position < $1.position }
    }

    static func number(_ value: Any) -> Double? {
        if let double = value as? Double { return double.isFinite ? double : nil }
        if let int = value as? Int { return Double(int) }
        if let number = value as? NSNumber { return number.doubleValue }
        if let string = value as? String { return Double(string.trimmingCharacters(in: .whitespaces)) }
        return nil
    }

    /// Keeps entries whose owner is running (the agent also remembers items of apps that quit long
    /// ago).
    static func live(_ entries: [Entry], runningOwners: Set<String>) -> [Entry] {
        entries.filter { $0.isSystemModule || runningOwners.contains($0.owner) }
    }

    // MARK: Sections

    enum Section: String, CaseIterable, Equatable {
        case visible, hidden, alwaysHidden
    }

    /// Which section an item belongs to, given where Bento's two dividers sit.
    static func section(of position: Double, hiddenDivider: Double?, alwaysHiddenDivider: Double?) -> Section {
        if let alwaysHiddenDivider, position > alwaysHiddenDivider { return .alwaysHidden }
        if let hiddenDivider, position > hiddenDivider { return .hidden }
        return .visible
    }

    // MARK: Notch

    /// Rough width of a status item when nothing better is known.
    static let typicalItemWidth: Double = 30

    /// Each entry's estimated width: the gap to the next item on its left,
    /// clamped to a believable range. Entries must be rightmost first.
    static func estimatedWidths(_ entries: [Entry]) -> [Double] {
        entries.indices.map { index in
            guard index + 1 < entries.count else { return typicalItemWidth }
            let gap = entries[index + 1].position - entries[index].position
            return gap >= 14 && gap <= 160 ? gap : typicalItemWidth
        }
    }

    /// The entries that would not fit in `availableWidth` points to the right of the notch: macOS
    /// draws them under the camera housing or drops them.
    static func overflowing(_ entries: [Entry], availableWidth: Double) -> [Entry] {
        guard availableWidth > 0 else { return [] }
        let widths = estimatedWidths(entries)
        return zip(entries, widths).filter { entry, width in
            entry.position + width > availableWidth
        }.map(\.0)
    }

    // MARK: Planning a new order (non-Accessibility path)

    /// Positions for `orderedKeys` (rightmost first) packed `spacing` points apart, keeping each
    /// item's estimated width.
    static func plannedPositions(orderedKeys: [String], widths: [String: Double],
                                 start: Double = 0, gap: Double = 0) -> [String: Double] {
        var result: [String: Double] = [:]
        var cursor = start
        for key in orderedKeys where result[key] == nil {
            result[key] = cursor
            cursor += (widths[key] ?? typicalItemWidth) + gap
        }
        return result
    }

    /// Moves `key` so it sits just left (`after == true`: farther from the right end) or just right
    /// of `anchor`, returning new positions for every entry.
    static func moving(_ key: String, nextTo anchor: String, leftOfAnchor: Bool,
                       in entries: [Entry]) -> [String: Double] {
        var order = entries.map(\.key)
        guard let from = order.firstIndex(of: key), order.contains(anchor), key != anchor else {
            return Dictionary(uniqueKeysWithValues: entries.map { ($0.key, $0.position) })
        }
        order.remove(at: from)
        let anchorIndex = order.firstIndex(of: anchor)!
        order.insert(key, at: leftOfAnchor ? anchorIndex + 1 : anchorIndex)
        let widths = Dictionary(uniqueKeysWithValues: zip(entries.map(\.key), estimatedWidths(entries)))
        let start = entries.first?.position ?? 0
        return plannedPositions(orderedKeys: order, widths: widths, start: start)
    }

    // MARK: Names

    /// Who shows Apple's own icons: MenuBarAgent since macOS 27, Control Center before that.
    static let agentHost = "com.apple.MenuBarAgent"
    static let systemHosts: Set<String> = [agentHost, "com.apple.controlcenter"]

    /// The icons inside one child of a system host, which macOS 27 wraps in unnamed groups.
    static func menuBarItems<Node>(in node: Node, depth: Int = 0, role: (Node) -> String?,
                                   children: (Node) -> [Node]) -> [Node] {
        let own = role(node)
        if own == "AXMenuBarItem" { return [node] }
        guard own != "AXImage", depth < 3 else { return [] }
        return children(node).flatMap { menuBarItems(in: $0, depth: depth + 1, role: role, children: children) }
    }

    /// Which of a system host's icons to list: each once, though every display has its own copy, and
    /// none without a name. Other apps' icons are listed under their own app.
    static func hostedIndices(_ items: [AccessibilityItem], host: String) -> [Int] {
        var seen = Set<String>()
        return items.indices.filter { index in
            let id = items[index].identifier.lowercased()
            if id.isEmpty { return host != agentHost && !items[index].title.isEmpty }
            return (host != agentHost || id.hasPrefix("com.apple.")) && seen.insert(id).inserted
        }
    }

    /// The Control Center module an icon's identifier stands for. macOS 27 writes them in lowercase.
    static func module(forIdentifier identifier: String) -> String? {
        let prefix = "com.apple.menuextra."
        guard identifier.lowercased().hasPrefix(prefix) else { return nil }
        let name = identifier.dropFirst(prefix.count).lowercased().filter { $0.isLetter }
        switch name {
        case "controlcenter": return "BentoBox"
        case "focusmode", "focus": return "FocusModes"
        default:
            return ["WiFi", "Battery", "Sound", "Bluetooth", "NowPlaying", "ScreenMirroring", "Display", "Clock",
                    "AudioVideoModule", "FaceTime", "Shortcuts", "KeyboardBrightness", "AccessibilityShortcuts",
                    "UserSwitcher", "Weather", "TimeMachine"].first { $0.lowercased() == name }
        }
    }

    /// What to call a system host's icon. The clock's own title is the time.
    static func hostedName(_ item: AccessibilityItem) -> String {
        if let module = module(forIdentifier: item.identifier) { return displayName(forModule: module) }
        if !item.title.isEmpty { return item.title }
        return splitCamelCase(item.identifier.components(separatedBy: ".").last ?? item.identifier)
    }

    /// Friendly names for Control Center modules and Apple's own extras.
    static func displayName(forModule module: String) -> String {
        switch module {
        case "WiFi": return "Wi-Fi"
        case "Battery": return "Battery"
        case "Sound": return "Sound"
        case "Bluetooth": return "Bluetooth"
        case "FocusModes": return "Focus"
        case "NowPlaying": return "Now Playing"
        case "ScreenMirroring": return "Screen Mirroring"
        case "Display": return "Display"
        case "Clock": return "Clock"
        case "AudioVideoModule": return "Microphone & Camera"
        case "FaceTime": return "FaceTime"
        case "Shortcuts": return "Shortcuts"
        case "KeyboardBrightness": return "Keyboard Brightness"
        case "AccessibilityShortcuts": return "Accessibility Shortcuts"
        case "UserSwitcher": return "Fast User Switching"
        case "Weather": return "Weather"
        default:
            if module.hasPrefix("BentoBox") { return "Control Center" }
            return splitCamelCase(module)
        }
    }

    /// The item names Apple's `menuextra` ids carry, e.g.
    /// `com.apple.menuextra.TimeMachine` → "Time Machine".
    static func displayName(forItemName itemName: String) -> String? {
        guard itemName.hasPrefix("com.apple.menuextra.") else { return nil }
        return splitCamelCase(String(itemName.dropFirst("com.apple.menuextra.".count)))
    }

    static func splitCamelCase(_ text: String) -> String {
        var out = ""
        var previous: Character?
        for character in text {
            if let previous, character.isUppercase, previous.isLowercase { out.append(" ") }
            out.append(character)
            previous = character
        }
        return out
    }

    // MARK: Search

    /// Case- and diacritic-insensitive match on any of the item's names, with
    /// word starts ranked first.
    static func matches(_ query: String, names: [String]) -> Int? {
        let needle = query.trimmingCharacters(in: .whitespaces)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        guard !needle.isEmpty else { return 0 }
        var best: Int?
        for name in names {
            let hay = name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            guard let range = hay.range(of: needle) else { continue }
            let atStart = range.lowerBound == hay.startIndex
            let atWord = atStart || hay[hay.index(before: range.lowerBound)] == " "
                || hay[hay.index(before: range.lowerBound)] == "."
            let score = atStart ? 3 : (atWord ? 2 : 1)
            best = max(best ?? 0, score)
        }
        return best
    }
}

/// Space between every app's menu bar items: the global, per-host `NSStatusItemSpacing` and
/// `NSStatusItemSelectionPadding` preferences that AppKit reads when an app starts.
enum MenuBarItemSpacing: String, CaseIterable, Equatable {
    case system, comfortable, compact, tight

    static let spacingKey = "NSStatusItemSpacing"
    static let paddingKey = "NSStatusItemSelectionPadding"

    var title: String {
        switch self {
        case .system: return "macOS default"
        case .comfortable: return "Comfortable"
        case .compact: return "Compact"
        case .tight: return "Tight"
        }
    }

    /// (spacing, selection padding) in points; nil removes both keys.
    var values: (spacing: Int, padding: Int)? {
        switch self {
        case .system: return nil
        case .comfortable: return (12, 10)
        case .compact: return (8, 6)
        case .tight: return (4, 4)
        }
    }

    /// Recognises a stored pair, or nil for values set by something else.
    static func matching(spacing: Int?, padding: Int?) -> MenuBarItemSpacing? {
        if spacing == nil && padding == nil { return .system }
        return allCases.first { $0.values.map { $0.spacing == spacing && $0.padding == padding } ?? false }
    }

    /// How many more items fit in `width` points next to the notch compared
    /// with the default spacing (16 pt between items of ~22 pt glyphs).
    func extraItems(in width: Double, glyph: Double = 22) -> Int {
        guard let values, width > 0 else { return 0 }
        let defaultSlots = Int(width / (glyph + 16))
        let slots = Int(width / (glyph + Double(values.spacing)))
        return max(0, slots - defaultSlots)
    }
}
