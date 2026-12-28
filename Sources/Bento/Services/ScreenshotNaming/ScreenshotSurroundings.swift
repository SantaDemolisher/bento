// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit

/// The windows on screen around a capture: whose picture it is, and whether it
/// shows something that must never end up in a name.
struct ScreenshotSurroundings: Sendable {
    struct Window: Equatable, Sendable {
        let app: String
        let bundleID: String
        let titles: [String]
        /// Global, from the top left, as the window server reports it.
        let frame: CGRect
        let layer: Int
        var isOwn = false
    }

    /// Front to back.
    var windows: [Window]
    /// The menu bar of every display, like the windows from the top left.
    var menuBars: [CGRect] = []

    static func currentMenuBars() -> [CGRect] {
        let primaryHeight = CGDisplayBounds(CGMainDisplayID()).height
        return NSScreen.screens.map { screen in
            let height = max(screen.frame.maxY - screen.visibleFrame.maxY, screen.safeAreaInsets.top, NSStatusBar.system.thickness)
            return CGRect(x: screen.frame.minX, y: primaryHeight - screen.frame.maxY, width: screen.frame.width, height: height)
        }
    }

    // MARK: - Reading

    /// Reads the window list, so it belongs off the main thread. Bento's
    /// ordinary windows are in it only when captures show them, and its
    /// capture overlay never is.
    /// Titles come with the screen recording permission a capture has anyway.
    static func read(menuBars: [CGRect] = [], showsOwnWindows: Bool = false) -> ScreenshotSurroundings {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                              kCGNullWindowID) as? [[CFString: Any]] ?? []
        let ownPID = ProcessInfo.processInfo.processIdentifier
        var bundleIDs: [pid_t: String] = [:]
        var browserTitles: [pid_t: [(frame: CGRect, title: String)]] = [:]
        return ScreenshotSurroundings(windows: list.compactMap { info in
            guard let pid = (info[kCGWindowOwnerPID] as? NSNumber)?.int32Value,
                  pid != ownPID || (showsOwnWindows && (info[kCGWindowLayer] as? NSNumber)?.intValue == 0),
                  let bounds = info[kCGWindowBounds] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds),
                  (info[kCGWindowAlpha] as? NSNumber)?.doubleValue ?? 1 > 0 else { return nil }
            if bundleIDs[pid] == nil {
                let id = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? ""
                bundleIDs[pid] = id
                if isBrowser(id) { browserTitles[pid] = accessibleTitles(of: pid) }
            }
            var titles = [info[kCGWindowName] as? String ?? ""].filter { !$0.isEmpty }
            titles += browserTitles[pid, default: []].filter {
                abs($0.frame.minX - frame.minX) < 3 && abs($0.frame.minY - frame.minY) < 3
                    && abs($0.frame.width - frame.width) < 3
            }.map(\.title)
            return Window(app: info[kCGWindowOwnerName] as? String ?? "", bundleID: bundleIDs[pid] ?? "",
                          titles: titles, frame: frame, layer: (info[kCGWindowLayer] as? NSNumber)?.intValue ?? 0, isOwn: pid == ownPID)
        }, menuBars: menuBars)
    }

    /// Some browsers say that a window is private only in the title they give
    /// to accessibility. Read when Bento already has that permission.
    private static func accessibleTitles(of pid: pid_t) -> [(frame: CGRect, title: String)] {
        guard AXIsProcessTrusted() else { return [] }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.3)
        func value(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
            var result: CFTypeRef?
            return AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success ? result : nil
        }
        guard let windows = value(app, kAXWindowsAttribute) as? [AXUIElement] else { return [] }
        return windows.prefix(30).compactMap { window in
            AXUIElementSetMessagingTimeout(window, 0.3)
            guard let title = value(window, kAXTitleAttribute) as? String,
                  let position = value(window, kAXPositionAttribute),
                  let extent = value(window, kAXSizeAttribute) else { return nil }
            var origin = CGPoint.zero, size = CGSize.zero
            guard CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(extent) == AXValueGetTypeID(),
                  AXValueGetValue(position as! AXValue, .cgPoint, &origin),
                  AXValueGetValue(extent as! AXValue, .cgSize, &size) else { return nil }
            return (CGRect(origin: origin, size: size), title)
        }
    }

    // MARK: - Deciding

    /// Password managers, and a browser that is always private.
    private static let neverNamed = [
        "com.1password.", "com.agilebits.onepassword", "com.bitwarden.", "com.apple.passwords",
        "com.apple.keychainaccess", "com.dashlane.", "com.lastpass.", "org.keepassxc.", "com.keepassium.",
        "com.callpod.keeper", "com.keepersecurity.", "com.nordpass.", "com.nordsec.nordpass", "me.proton.pass",
        "in.sinew.enpass", "com.markmcguill.strongbox", "com.strongbox", "com.siber.roboform", "com.outercorner.secrets",
        "org.torproject.torbrowser",
    ]

    private static let browsers = [
        "com.apple.safari", "com.google.chrome", "org.chromium.", "com.brave.browser", "com.microsoft.edgemac",
        "company.thebrowser.", "org.mozilla.", "com.vivaldi.", "com.operasoftware.", "com.kagi.kagimacos",
        "com.duckduckgo.macos", "app.zen-browser.", "net.waterfox.", "ai.perplexity.comet", "com.openai.atlas",
    ]

    private static let privateWords = [
        "private browsing", "private window", "incognito", "inprivate", "privates fenster", "privater modus",
        "navigation privée", "navegación privada", "incógnito", "inkognito", "navigazione privata", "anônima",
        "anónima", "privévenster", "プライベート", "シークレット", "无痕", "無痕", "隐私浏览", "私密瀏覽", "시크릿", "инкогнито",
    ]

    static func isBrowser(_ bundleID: String) -> Bool {
        browsers.contains { bundleID.lowercased().hasPrefix($0) }
    }

    /// The part of the screen a capture covers, in the window server's terms.
    static func windowServerRect(_ cocoa: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: cocoa.minX, y: primaryHeight - cocoa.maxY, width: cocoa.width, height: cocoa.height)
    }

    /// The windows that can be seen in the area: one wholly behind another
    /// single window is not. Bento's own neither count nor cover, and an icon
    /// in the menu bar shows nothing of its app.
    private func visible(in area: CGRect) -> [Window] {
        var covers: [CGRect] = []
        return windows.filter { window in
            let isIcon = window.layer >= Int(CGWindowLevelForKey(.statusWindow)) && menuBars.contains {
                $0.intersects(window.frame) && window.frame.minY <= $0.minY + 1 && window.frame.height <= $0.height + 2
            }
            guard !window.isOwn, !isIcon else { return false }
            let part = window.frame.intersection(area)
            guard part.width >= 4, part.height >= 4 else { return false }
            defer { if window.layer == 0 { covers.append(part) } }
            return !covers.contains { $0.contains(part) }
        }
    }

    /// Whether any part of the area belongs to something Bento never names.
    /// A window list that could not be read counts as one that does.
    func forbidsNaming(of area: CGRect, excluding apps: Set<String>) -> Bool {
        windows.allSatisfy(\.isOwn) || visible(in: area).contains { window in
            let id = window.bundleID.lowercased()
            if apps.contains(window.bundleID) || Self.neverNamed.contains(where: id.hasPrefix) { return true }
            return Self.isBrowser(id) && window.titles.contains { title in
                title.range(of: #"\(priv[^)]*\)\s*$"#, options: [.regularExpression, .caseInsensitive]) != nil
                    || Self.privateWords.contains { title.range(of: $0, options: .caseInsensitive) != nil }
            }
        }
    }

    /// A private window's own badge, when the picture includes the toolbar.
    func showsPrivateBadge(_ lines: [String], in area: CGRect) -> Bool {
        visible(in: area).contains { Self.isBrowser($0.bundleID) } && lines.contains {
            // With several private windows open the badge counts them.
            let line = $0.replacingOccurrences(of: #"\s*\(\d+\)\s*$"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces).lowercased()
            return line == "private" || line == "tor" || Self.privateWords.contains(line)
        }
    }

    /// The window most of the area shows, by who is in front at a grid of
    /// points. None when that is Bento itself.
    func subject(of area: CGRect) -> Window? {
        let normal = windows.filter { $0.layer == 0 }
        var points = [Int](repeating: 0, count: normal.count)
        for index in 0..<(24 * 24) {
            let point = CGPoint(x: area.minX + area.width * (CGFloat(index % 24) + 0.5) / 24,
                                y: area.minY + area.height * (CGFloat(index / 24) + 0.5) / 24)
            if let front = normal.firstIndex(where: { $0.frame.contains(point) }) { points[front] += 1 }
        }
        guard let most = points.indices.max(by: { points[$0] < points[$1] }), points[most] > 0,
              !normal[most].isOwn, !normal[most].app.isEmpty else { return nil }
        return normal[most]
    }

    /// The lines of a picture of the area that are not in a menu bar.
    func withoutMenuBar(_ blocks: [ScreenshotTitle.Block], in area: CGRect) -> [ScreenshotTitle.Block] {
        blocks.filter { block in
            let point = CGPoint(x: area.minX + block.box.midX * area.width, y: area.minY + (1 - block.box.midY) * area.height)
            return !menuBars.contains { $0.contains(point) }
        }
    }
}
