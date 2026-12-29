// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import Quartz

/// Small things launcher rows and pages do with text, links and files.
enum LauncherActions {
    static func copyText(_ text: String) {
        GeneralPasteboardAccess.shared.async({
            NSPasteboard.general.clearContents()
            NSPasteboard.general.declareBentoSource()
            return NSPasteboard.general.setString(text, forType: .string)
        }, then: { copied in
            QuickToolHUD.show(icon: copied ? "doc.on.doc" : "exclamationmark.circle",
                              message: copied ? CommandBarText.preview(text, limit: 60)
                                  : FeatureStrings.commandBar(L10n.shared.language).copyFailed)
        })
        CommandBarService.shared.hide()
    }

    /// Puts the text where the caret was when the bar opened, through the
    /// same typing path snippets and emoji use.
    static func pasteText(_ text: String) {
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let app = front == ProcessInfo.processInfo.processIdentifier ? nil : front
        CommandBarService.shared.hide()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            CommandBarCatalog.typeAtCursor(text, into: app)
        }
    }

    static func open(_ url: URL, withBundleID bundleID: String? = nil) {
        guard let bundleID,
              let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            NSWorkspace.shared.open(url)
            return
        }
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }

    static func quickLook(_ path: String) {
        LauncherQuickLook.shared.show(URL(fileURLWithPath: path))
    }
}

/// The system Quick Look panel for one file, the ⌘Y of every launcher.
final class LauncherQuickLook: NSObject, QLPreviewPanelDataSource {
    static let shared = LauncherQuickLook()
    private var url: URL?

    func show(_ url: URL) {
        self.url = url
        guard let panel = QLPreviewPanel.shared() else { return }
        panel.dataSource = self
        panel.reloadData()
        panel.makeKeyAndOrderFront(nil)
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { url == nil ? 0 : 1 }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        url as NSURL?
    }
}

/// Extra lines in the ⌘K list for launcher rows: copy a link, open it in
/// another browser, Quick Look a document.
enum LauncherRowActions {
    static func actions(for entry: CommandBarEntry) -> [CommandBarService.RowAction] {
        guard let detail = entry.launcher else { return [] }
        // Bento: ready-to-check
        if entry.id.hasPrefix(reviewRowPrefix) { return ReviewQueueCommands.actions(for: entry.id) }
        if entry.id.hasPrefix(ReminderCommands.rowPrefix) { return ReminderCommands.actions(for: entry.id) } // Bento: reminders
        let text = FeatureStrings.launcher(L10n.shared.language)
        var actions: [CommandBarService.RowAction] = []
        if let url = detail.url {
            actions.append(.init(id: "copyURL", title: text.actionCopyURL, symbolName: "link") {
                LauncherActions.copyText(url.absoluteString)
            })
            if detail.browserBundleID != nil {
                actions.append(.init(id: "openNew", title: text.actionOpen, symbolName: "safari") {
                    CommandBarService.shared.hide()
                    LauncherActions.open(url)
                })
            }
        }
        if let path = detail.filePath {
            actions.append(.init(id: "quickLook", title: text.actionQuickLook, symbolName: "eye") {
                LauncherActions.quickLook(path)
            })
        }
        if let copy = detail.copyText, detail.url == nil {
            actions.append(.init(id: "copy", title: text.actionCopy, symbolName: "doc.on.doc") {
                LauncherActions.copyText(copy)
            })
        }
        return actions
    }
}

/// What the launcher offers to do with the typed words themselves: ask AI,
/// search the web, search screen history. Shown under the ranked rows.
enum LauncherFallbacks {
    static func entries(for query: String,
                        isEnabled: (CommandBarSource) -> Bool) -> [CommandBarEntry] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        // A single letter is the start of a name, not a question.
        guard trimmed.count >= 2, CommandBarSearch.emojiQuery(from: trimmed) == nil else { return [] }
        let text = FeatureStrings.launcher(L10n.shared.language)
        let shown = CommandBarText.preview(trimmed, limit: 40)
        var rows: [CommandBarEntry] = []
        if isEnabled(.ai) {
            var ask = CommandBarEntry(
                id: "ai.fallback.ask",
                title: String(format: text.askAIFormat, shown),
                subtitle: LauncherAIProvider.current == .ollama ? "Ollama" : "Anthropic",
                icon: .symbol("sparkles"),
                countsUsage: false,
                keepsBarOpen: true,
                run: { _ in LauncherAICommands.openChat(prompt: trimmed) })
            ask.launcher = LauncherRowDetail(primaryActionTitle: text.askAITitle)
            rows.append(ask)
        }
        let engine = LauncherSearchEngine.from(
            UserDefaults.standard.string(forKey: DefaultsKey.launcherSearchEngine))
        if let url = engine.url(for: trimmed) {
            var web = CommandBarEntry(
                id: "fallback.web",
                title: String(format: text.searchWebFormat, engine.title, shown),
                subtitle: url.host ?? "",
                icon: .symbol("magnifyingglass"),
                countsUsage: false,
                run: { _ in NSWorkspace.shared.open(url) })
            web.launcher = LauncherRowDetail(url: url, primaryActionTitle: text.primaryOpen)
            rows.append(web)
        }
        if isEnabled(.screenHistory), LauncherRecall.isLikelyAvailable {
            var recall = CommandBarEntry(
                id: "recall.fallback",
                title: String(format: text.searchScreenHistoryFormat, shown),
                subtitle: "screenpipe",
                icon: .symbol("rectangle.dashed.and.paperclip"),
                countsUsage: false,
                keepsBarOpen: true,
                run: { _ in LauncherRecall.openSearch(trimmed) })
            recall.launcher = LauncherRowDetail(primaryActionTitle: text.primaryOpen)
            rows.append(recall)
        }
        return rows
    }
}

extension LauncherFallbacks {
    /// "yt lofi girl": a row that searches the named site for the rest, in
    /// the default browser. It leads the list so Return runs it at once.
    static func siteSearchEntry(for query: String, sites: [LauncherSiteSearch],
                                savedNames: [String]) -> CommandBarEntry? {
        guard let match = LauncherSiteSearches.match(query, in: sites, savedNames: savedNames) else { return nil }
        return siteScopeEntry(match.site, term: match.term)
    }

    /// The row under a site's chip: search it for what was typed, or open the
    /// site itself while nothing has been typed yet.
    static func siteScopeEntry(_ site: LauncherSiteSearch, term: String) -> CommandBarEntry? {
        let strings = SiteSearchStrings.current
        let text = FeatureStrings.launcher(L10n.shared.language)
        let url = term.isEmpty ? site.homeURL : site.url(for: term)
        guard let url else { return nil }
        var row = CommandBarEntry(
            id: "fallback.site.\(site.id)",
            title: term.isEmpty
                ? String(format: strings.openFormat, site.name)
                : String(format: text.searchWebFormat, site.name, CommandBarText.preview(term, limit: 40)),
            subtitle: url.host ?? "",
            icon: .symbol(site.symbolName),
            countsUsage: false,
            run: { _ in NSWorkspace.shared.open(url) })
        row.launcher = LauncherRowDetail(url: url, primaryActionTitle: text.primaryOpen)
        row.tint = site.color
        return row
    }

    /// "yt" on its own: the row that turns the field into the site's search.
    static func siteKeywordEntry(_ site: LauncherSiteSearch, keyword: String? = nil) -> CommandBarEntry {
        let strings = SiteSearchStrings.current
        var row = CommandBarEntry(
            id: "fallback.sitekey.\(site.id)",
            title: String(format: strings.searchFormat, site.name),
            subtitle: site.shortKeyword.isEmpty
                ? site.host
                : String(format: strings.keywordHintFormat, site.shortKeyword, site.host),
            icon: .symbol(site.symbolName),
            countsUsage: false,
            keepsBarOpen: true,
            run: { _ in CommandBarService.shared.enterSiteScope(site, keyword: keyword) })
        row.launcher = LauncherRowDetail(primaryActionTitle: strings.searchAction)
        row.tint = site.color
        return row
    }
}

/// The verb the footer shows next to Return for the selected row.
enum LauncherPrimaryAction {
    static func title(for entry: CommandBarEntry) -> String {
        if let title = entry.launcher?.primaryActionTitle { return title }
        if entry.isAnswer { return "Copy Answer" }
        if case .needsSetup = entry.trouble { return "Set Up" }
        if entry.uninstallAppURL != nil { return "Review" }
        switch CommandBarPreferences.source(ofRowID: entry.id) {
        case .apps: return entry.isActive ? "Switch to App" : "Open Application"
        case .windows: return "Switch to Window"
        case .menus: return "Run Menu Command"
        case .quitApps: return "Quit"
        case .clipboard: return "Paste"
        case .emoji: return "Insert Emoji"
        case .snippets: return "Insert Snippet"
        case .links, .folders, .bookmarks, .history: return "Open"
        case .files, .recentDocuments: return "Open File"
        case .settingsPages, .macSettings: return "Open Settings"
        case .killProcess: return "Quit Process"
        case .selection: return "Run"
        case .browserTabs: return "Switch to Tab"
        case .recentSearches: return "Search Again"
        case .answers: return "Copy"
        default:
            if entry.confirmationPrompt != nil { return "Run…" }
            if entry.numericRange != nil { return "Set" }
            return "Run Command"
        }
    }
}
