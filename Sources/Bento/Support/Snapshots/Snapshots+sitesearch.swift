// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

#if BENTO_DEVELOPMENT
import SwiftUI

/// ws/sitesearch views for `--render-snapshots`. Only ws/sitesearch edits this file.
extension SnapshotCatalog {
    @MainActor static var sitesearch: [Entry] {
        let width = CommandBarView.width + 40
        func bar(_ query: String, then: @escaping @MainActor () -> Void = {}) -> () -> AnyView {
            {
                CommandBarService.shared.prepareSnapshot(query: query)
                then()
                RunLoop.main.run(until: Date().addingTimeInterval(0.2))
                return AnyView(CommandBarView(presentation: .window)
                    .padding(20)
                    .frame(maxHeight: .infinity, alignment: .top))
            }
        }
        func site(_ id: String) -> LauncherSiteSearch {
            LauncherSiteSearches.builtIn.first { $0.id == id }!
        }
        return [
            Entry("sitesearch-keyword", width: width, height: 520, bar("yt")),
            Entry("sitesearch-chip-youtube", width: width, height: 260, bar("", then: {
                CommandBarService.shared.enterSiteScope(site("youtube"), rest: "lofi girl")
            })),
            Entry("sitesearch-chip-amazon-empty", width: width, height: 260, bar("", then: {
                CommandBarService.shared.enterSiteScope(site("amazon"))
            })),
            Entry("sitesearch-chip-github", width: width, height: 260, bar("", then: {
                CommandBarService.shared.enterSiteScope(site("github"), rest: "bento menu bar")
            })),
            Entry("sitesearch-long-form", width: width, height: 520, bar("youtube lofi girl")),
            Entry("sitesearch-settings", width: 620, height: 1100) {
                UserDefaults.standard.removeObject(forKey: DefaultsKey.launcherSiteSearches)
                return AnyView(Form { SiteSearchSettingsSections() }.formStyle(.grouped))
            },
            Entry("sitesearch-settings-custom", width: 620, height: 1300) {
                let custom = LauncherSiteSearchSettings(
                    disabled: ["netflix"], keywords: ["google": "yt"],
                    custom: [.init(name: "MDN", keyword: "mdn", template: "developer.mozilla.org/search?q={query}"),
                             .init(name: "Docs", keyword: "docs", template: "https://example.com/search")])
                UserDefaults.standard.set(custom.encoded, forKey: DefaultsKey.launcherSiteSearches)
                return AnyView(Form { SiteSearchSettingsSections() }.formStyle(.grouped))
            },
        ]
    }
}
#endif
