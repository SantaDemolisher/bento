// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI

final class BrowserRoutingService: ObservableObject {
    static let shared = BrowserRoutingService()

    struct Browser: Identifiable {
        let id: String
        let name: String
        let url: URL

        var icon: NSImage { NSWorkspace.shared.icon(forFile: url.path) }
    }

    struct Request: Identifiable {
        let id = UUID()
        let urls: [URL]
        let browsers: [Browser]
        let preferred: String?
    }

    enum Modifier: String, CaseIterable, Identifiable {
        case option, shift, control, never
        var id: Self { self }
        var title: String { self == .never ? "Never" : rawValue.capitalized }
        var flag: NSEvent.ModifierFlags {
            switch self {
            case .option: return .option
            case .shift: return .shift
            case .control: return .control
            case .never: return []
            }
        }
    }

    static let known: [(id: String, name: String)] = [
        ("company.thebrowser.Browser", "Arc"),
        ("app.zen-browser.zen", "Zen"),
        ("com.google.Chrome", "Chrome"),
        ("com.apple.Safari", "Safari"),
        ("com.microsoft.edgemac", "Edge"),
        ("com.vivaldi.Vivaldi", "Vivaldi"),
        ("org.mozilla.firefox", "Firefox"),
        ("com.brave.Browser", "Brave"),
        ("com.operasoftware.Opera", "Opera"),
        ("com.kagi.kagimacOS", "Orion"),
        ("com.duckduckgo.macos.browser", "DuckDuckGo"),
    ]

    @Published private(set) var request: Request?
    private let picker = BentoUtilityWindow()

    static func installedBrowsers() -> [Browser] {
        let workspace = NSWorkspace.shared
        var browsers = known.compactMap { item in
            workspace.urlForApplication(withBundleIdentifier: item.id).map { Browser(id: item.id, name: item.name, url: $0) }
        }
        if let example = URL(string: "https://example.com") {
            for app in workspace.urlsForApplications(toOpen: example) {
                guard let id = Bundle(url: app)?.bundleIdentifier,
                      id != Bundle.main.bundleIdentifier, id != "com.apple.finder",
                      id != "com.sachinmitra.bento", !id.hasPrefix("com.sachinmitra.bento.dev"),
                      !browsers.contains(where: { $0.id == id }) else { continue }
                let name = Bundle(url: app)?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
                    ?? app.deletingPathExtension().lastPathComponent
                browsers.append(Browser(id: id, name: name, url: app))
            }
        }
        return browsers
    }

    static var isDefault: Bool {
        ["http", "https"].allSatisfy(isDefault(for:))
    }

    private static func isDefault(for scheme: String) -> Bool {
        URL(string: "\(scheme)://example.com").map(isDefault(for:)) ?? false
    }

    static func isDefault(for url: URL) -> Bool {
        guard let app = NSWorkspace.shared.urlForApplication(toOpen: url) else { return false }
        return Bundle(url: app)?.bundleIdentifier == Bundle.main.bundleIdentifier
    }

    @MainActor static func requestDefault() async throws {
        let defaults = UserDefaults.standard
        let previous = URL(string: "https://example.com")
            .flatMap(NSWorkspace.shared.urlForApplication(toOpen:))
            .flatMap { Bundle(url: $0)?.bundleIdentifier }
        if let keep = BrowserRules.fallbackToKeep(
            existing: defaults.string(forKey: DefaultsKey.browserRoutingFallback) ?? "",
            previousDefault: previous, bento: Bundle.main.bundleIdentifier) {
            defaults.set(keep, forKey: DefaultsKey.browserRoutingFallback)
        }
        for scheme in ["https", "http"] where !isDefault(for: scheme) {
            try await NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpenURLsWithScheme: scheme)
        }
    }

    func handle(_ urls: [URL], source: String?) {
        let websites = urls.compactMap { BrowserRules.webURL($0.absoluteString) }
        guard !websites.isEmpty else { return }
        let browsers = Self.installedBrowsers()
        let enabled = AppFeature.browserRouting.isAvailable
        let defaults = UserDefaults.standard
        let modifier = Modifier(rawValue: defaults.string(forKey: DefaultsKey.browserRoutingModifier) ?? "") ?? .option
        let cleaned = enabled ? websites.map(Self.clean) : websites
        if enabled, !modifier.flag.isEmpty, NSEvent.modifierFlags.contains(modifier.flag) {
            showPicker(cleaned, browsers: browsers, source: source)
            return
        }
        for url in cleaned {
            let browser = destination(for: url, source: source, browsers: browsers, enabled: enabled)
            open([url], using: browser)
        }
    }

    /// Site rules don't apply to local files, so these use the fallback browser.
    /// Without one, the file's own default app is Bento, so look up the app for web links.
    func openDocuments(_ files: [URL]) {
        guard let link = URL(string: "https://example.com") else { return }
        open(files, using: destination(for: link, source: nil, browsers: Self.installedBrowsers(), enabled: false))
    }

    func pickClipboardLink() {
        GeneralPasteboardAccess.shared.async({
            let board = NSPasteboard.general
            return (board.string(forType: .URL) ?? board.string(forType: .string)).flatMap(BrowserRules.webURL)
        }) { [weak self] url in
            guard let self, AppFeature.browserRouting.isAvailable else { return }
            guard let url else {
                QuickToolHUD.show(icon: "safari", message: "Copy a web link to choose a browser.")
                return
            }
            self.showPicker([Self.clean(url)], browsers: Self.installedBrowsers(), source: nil)
        }
    }

    func dismissPicker() {
        request = nil
        picker.close()
    }

    func choose(_ browser: Browser, remember: Bool) {
        guard let request else { return }
        if remember, request.urls.count == 1, let domain = request.urls[0].host {
            let defaults = UserDefaults.standard
            var rules = BrowserRules.decode(defaults.string(forKey: DefaultsKey.browserRoutingRules) ?? "")
            rules.removeAll { $0.domain.caseInsensitiveCompare(domain) == .orderedSame && $0.source.isEmpty }
            rules.insert(BrowserRule(domain: domain, browser: browser.id), at: 0)
            defaults.set(BrowserRules.encode(rules), forKey: DefaultsKey.browserRoutingRules)
        }
        dismissPicker()
        open(request.urls, using: browser)
    }

    private static func clean(_ url: URL) -> URL {
        guard UserDefaults.standard.bool(forKey: DefaultsKey.browserRoutingCleanLinks),
              let result = URLCleaning.clean(url.absoluteString, rules: URLCleanerService.rules),
              !result.removed.isEmpty,
              let cleaned = BrowserRules.webURL(result.url) else { return url }
        return cleaned
    }

    private func showPicker(_ urls: [URL], browsers: [Browser], source: String?) {
        guard let url = urls.first, !browsers.isEmpty else { open(urls, using: nil); return }
        let preferred = destination(for: url, source: source, browsers: browsers, enabled: true)?.id
        // Launch Services may deliver a second selection as a separate event
        // while the picker is open. Keep both selections for the Open button.
        let pending = request
        request = Request(urls: (pending?.urls ?? []) + urls, browsers: browsers,
                          preferred: pending?.preferred ?? preferred)
        picker.show("Open in Browser", size: CGSize(width: 468, height: 410),
                    onClose: { [weak self] in self?.request = nil }) {
            ObservedBrowserPicker(service: self)
        }
    }

    private func destination(for url: URL, source: String?, browsers: [Browser], enabled: Bool) -> Browser? {
        let defaults = UserDefaults.standard
        let rules = BrowserRules.decode(defaults.string(forKey: DefaultsKey.browserRoutingRules) ?? "")
        let fallback = defaults.string(forKey: DefaultsKey.browserRoutingFallback) ?? ""
        if let id = BrowserRules.destination(for: url, source: source, rules: rules, fallback: fallback,
                                             installed: Set(browsers.map(\.id)), routingEnabled: enabled) {
            return browsers.first { $0.id == id }
        }
        if let current = NSWorkspace.shared.urlForApplication(toOpen: url),
           let browser = browsers.first(where: { $0.url == current }) {
            return browser
        }
        return browsers.first { $0.id == "com.apple.Safari" } ?? browsers.first
    }

    private func open(_ urls: [URL], using browser: Browser?) {
        guard let browser else {
            QuickToolHUD.show(icon: "safari", message: "Bento couldn’t find a browser for this link.")
            return
        }
        NSWorkspace.shared.open(urls, withApplicationAt: browser.url, configuration: .init()) { _, error in
            guard error != nil else { return }
            DispatchQueue.main.async {
                QuickToolHUD.show(icon: "safari", message: "Couldn’t open the link in \(browser.name).")
            }
        }
    }
}
