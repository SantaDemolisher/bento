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
    }

    /// Front to back.
    var windows: [Window]

    // MARK: - Reading

    /// Reads the window list, so it belongs off the main thread. Bento's own
    /// windows are left out, which makes the capture overlay invisible to it.
    /// Titles come with the screen recording permission a capture has anyway.
    static func read() -> ScreenshotSurroundings {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                              kCGNullWindowID) as? [[CFString: Any]] ?? []
        let ownPID = ProcessInfo.processInfo.processIdentifier
        var bundleIDs: [pid_t: String] = [:]
        var browserTitles: [pid_t: [(frame: CGRect, title: String)]] = [:]
        return ScreenshotSurroundings(windows: list.compactMap { info in
            guard let pid = (info[kCGWindowOwnerPID] as? NSNumber)?.int32Value, pid != ownPID,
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
                          titles: titles, frame: frame, layer: (info[kCGWindowLayer] as? NSNumber)?.intValue ?? 0)
        })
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
    /// single window is not.
    private func visible(in area: CGRect) -> [Window] {
        var covers: [CGRect] = []
        return windows.filter { window in
            let part = window.frame.intersection(area)
            guard part.width >= 4, part.height >= 4 else { return false }
            defer { if window.layer == 0 { covers.append(part) } }
            return !covers.contains { $0.contains(part) }
        }
    }

    /// Whether any part of the area belongs to something Bento never names.
    /// A window list that could not be read counts as one that does.
    func forbidsNaming(of area: CGRect, excluding apps: Set<String>) -> Bool {
        windows.isEmpty || visible(in: area).contains { window in
            let id = window.bundleID.lowercased()
            if apps.contains(window.bundleID) || Self.neverNamed.contains(where: id.hasPrefix) { return true }
            return Self.isBrowser(id) && window.titles.contains { title in
                Self.privateWords.contains { title.range(of: $0, options: .caseInsensitive) != nil }
            }
        }
    }

    /// A private window's own badge, when the picture includes the toolbar.
    func showsPrivateBadge(_ lines: [String], in area: CGRect) -> Bool {
        visible(in: area).contains { Self.isBrowser($0.bundleID) } && lines.contains {
            let line = $0.trimmingCharacters(in: .whitespaces).lowercased()
            return line == "private" || line == "tor" || Self.privateWords.contains(line)
        }
    }

    /// The window that fills most of the area.
    func subject(of area: CGRect) -> Window? {
        visible(in: area).filter { $0.layer == 0 && !$0.app.isEmpty }
            .map { ($0, $0.frame.intersection(area)) }
            .max { $0.1.width * $0.1.height < $1.1.width * $1.1.height }?.0
    }
}
