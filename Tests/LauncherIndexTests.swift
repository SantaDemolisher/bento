// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// The service's own index, searched without a panel: a list that changed
/// must be found at once, and closing must drop what it held.
enum LauncherIndexTests {
    final class Provider {
        let source = CommandBarSource.history
        var searchableEntries: [CommandBarEntry] = []
    }
    final class LauncherRegistry {
        static let shared = LauncherRegistry()
        var providers: [Provider] = []
    }
    class Fixture {
        var aliasCache: [String: String] = [:]
        var hiddenCache: Set<String> = []
        let habitKey = Data(repeating: 7, count: 32)
        var preparedHabitQuery = CommandBarQueryHabits.PreparationCache()
        var queryHabitStore = CommandBarQueryHabitStoreCache()
    }

    private static func row(_ id: String, _ title: String, keywords: String = "",
                            takesArgument: Bool = false) -> CommandBarEntry {
        CommandBarEntry(id: id, stableKey: "key." + id, title: title, subtitle: "", keywords: keywords,
                        icon: .symbol("app"), takesArgument: takesArgument, run: { _ in })
    }

    static func run(_ suite: TestSuite) {
        let registry = LauncherRegistry.shared
        let history = Provider(), tabs = Provider()
        registry.providers = [history, tabs]
        defer { registry.providers = [] }
        history.searchableEntries = [row("history.1", "Swift Forums"), row("history.2", "Weather Today")]
        tabs.searchableEntries = [row("tab.1", "Release Notes")]

        let index = Index()
        func titles(_ section: Index.PoolSection, _ query: String) -> [String] {
            index.rankedRows(in: index.searchBlock(section), matching: query).map(\.title)
        }
        func historyTitles(_ query: String) -> [String] {
            index.rankedRows(in: index.searchBlock(.provider(ObjectIdentifier(history)),
                                                   history.searchableEntries), matching: query).map(\.title)
        }
        func reindex() {
            index.providerEntries = registry.providers.flatMap(\.searchableEntries)
            index.indexEntries()
        }
        index.catalog = [row("action.a", "Keep Awake"), row("link.gh", "gh", takesArgument: true)]
        index.appEntries = [row("app.safari", "Safari"), row("app.mail", "Mail")]
        index.windowEntries = [row("window.1", "Budget Draft")]
        index.selectionEntries = [row("selection.1", "Secret Passage")]
        reindex()

        suite.expect(index.searchBlocks[.provider(ObjectIdentifier(tabs))]?.entries.map(\.id) == ["tab.1"],
                     "indexing lays out every provider's rows before a key is pressed")
        suite.expect(titles(.apps, "saf") == ["Safari"] && historyTitles("swift") == ["Swift Forums"],
                     "indexed rows are found by their text")
        suite.expect(index.entriesByID["app.mail"]?.title == "Mail"
                        && index.entriesByStableKey["key.history.2"]?.id == "history.2"
                        && index.entriesByID["app.gone"] == nil,
                     "a row is found by its id and by its stable key")

        // No re-index: each change has to show on the very next key press.
        index.appEntries[0] = row("app.zen", "Zen")
        suite.expect(titles(.apps, "zen") == ["Zen"] && titles(.apps, "saf").isEmpty,
                     "a row replaced in place answers at once and the old one stops")
        index.windowEntries = []
        suite.expect(titles(.windows, "budget").isEmpty, "an emptied list stops answering at once")
        history.searchableEntries[1] = row("history.9", "Train Times")
        suite.expect(historyTitles("train") == ["Train Times"] && historyTitles("weather").isEmpty,
                     "a provider's new rows answer before they are indexed")
        history.searchableEntries[0] = row("history.1", "Kotlin Forums")
        index.appEntries[1] = row("app.mail", "Inbox")
        suite.expect(historyTitles("kotlin") == ["Kotlin Forums"] && historyTitles("swift").isEmpty
                        && titles(.apps, "inbox") == ["Inbox"] && titles(.apps, "mail").isEmpty,
                     "a row renamed under the same id answers to its new name before it is indexed")
        history.searchableEntries[0] = row("history.1", "Swift Forums")
        index.appEntries[1] = row("app.mail", "Mail")
        index.hiddenCache = ["key.history.9"]
        suite.expect(historyTitles("train").isEmpty, "hiding a row applies without indexing again")
        index.hiddenCache = []
        index.queryHabitStore.record(preparedQuery: CommandBarQueryHabits.prepare("m", key: index.habitKey),
                                     resultID: "app.mail", now: Date().timeIntervalSince1970)
        index.appEntries = [row("app.m", "M"), row("app.mail", "Mail")]
        suite.expect(titles(.apps, "m") == ["Mail", "M"], "a learned choice leads at once")
        suite.expect(titles(.catalog, "gh swift forums") == ["gh"] && titles(.catalog, "ghx").isEmpty,
                     "a row that reads an argument answers to everything typed after its name")

        index.aliasCache = ["key.app.mail": "Post Office"]
        index.foldedSections = [:]
        reindex()
        suite.expect(titles(.apps, "office") == ["Mail"] && historyTitles("train") == ["Train Times"],
                     "a name given to a row finds it after the next index")
        index.aliasCache = [:]
        index.foldedSections = [:]
        reindex()
        suite.expect(titles(.apps, "office").isEmpty, "a name that was taken away stops finding the row")
        // Indexed from the snapshot the bar holds, while the provider has moved on.
        history.searchableEntries[0] = row("history.1", "Kotlin Forums")
        index.indexEntries()
        suite.expect(historyTitles("kotlin") == ["Kotlin Forums"] && historyTitles("swift").isEmpty,
                     "an index made from an older snapshot doesn't lend a renamed row its old name")
        history.searchableEntries[0] = row("history.1", "Swift Forums")
        reindex()

        // Rows that share an id all answer to the last one's text, in their own place.
        tabs.searchableEntries = [row("app.mail", "Letterbox", keywords: "envelope")]
        reindex()
        suite.expect(titles(.apps, "envelope") == ["Mail"] && titles(.apps, "mail").isEmpty
                        && index.entriesByID["app.mail"]?.title == "Letterbox",
                     "rows that share an id answer to the last one's text")
        tabs.searchableEntries = []
        reindex()
        suite.expect(titles(.apps, "mail") == ["Mail"], "a row answers to its own text again once it is alone")

        // A provider can be ahead of the list that was indexed.
        history.searchableEntries.insert(row("history.0", "Morning Paper"), at: 0)
        index.indexEntries()
        suite.expect(historyTitles("paper") == ["Morning Paper"] && historyTitles("swift") == ["Swift Forums"],
                     "a provider that changed while indexing still finds every row by its own text")

        index.clearIndex()
        suite.expect(index.entriesByID.isEmpty && index.entriesByStableKey.isEmpty && index.entriesByID.lists.isEmpty
                        && index.indexedTexts.isEmpty && index.searchBlocks.isEmpty && index.numericRows == nil
                        && index.foldedSections.isEmpty && Set(index.rowFolds.keys) == [.providers],
                     "closing keeps no windows, menus, selected text or other rows, only what providers keep")
    }
}
