// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

#if BENTO_DEVELOPMENT
import SwiftUI

/// ws/launcher views for `--render-snapshots`. Only ws/launcher edits this file.
extension SnapshotCatalog {
    @MainActor static var launcher: [Entry] {
        let width = CommandBarView.width + 40
        func bar(_ query: String, category: CommandBarSource? = nil,
                 then: @escaping @MainActor () -> Void = {}) -> () -> AnyView {
            {
                CommandBarService.shared.prepareSnapshot(query: query, category: category)
                then()
                RunLoop.main.run(until: Date().addingTimeInterval(0.2))
                return AnyView(CommandBarView(presentation: .window)
                    .padding(20)
                    .frame(maxHeight: .infinity, alignment: .top))
            }
        }
        func page(_ push: @escaping @MainActor () -> Void) -> () -> AnyView {
            bar("", then: push)
        }
        return [
            Entry("launcher-home", width: width, height: 620, bar("")),
            Entry("launcher-recent-searches", width: width, height: 420) {
                CommandBarService.shared.setRecentSearchesForSnapshot(
                    ["activity monitor", "100 usd to eur", "screen recording", "how do magnets work"])
                return bar("", category: .recentSearches)()
            },
            Entry("launcher-math", width: width, height: 420, bar("12*7+3")),
            Entry("launcher-color", width: width, height: 420, bar("#3498db")),
            Entry("launcher-search-initials", width: width, height: 560, bar("vsc")),
            Entry("launcher-search-settings", width: width, height: 560, bar("sysset")),
            Entry("launcher-search-word", width: width, height: 620, bar("screen")),
            Entry("launcher-currency", width: width, height: 420, bar("100 usd to eur")),
            Entry("launcher-time", width: width, height: 420, bar("time in tokyo")),
            Entry("launcher-define", width: width, height: 420, bar("define serendipity")),
            Entry("launcher-fallbacks", width: width, height: 460, bar("how do magnets work")),
            Entry("launcher-wording-timer", width: width, height: 300, bar("start a one hour timer")),
            Entry("launcher-wording-volume", width: width, height: 420, bar("set the volume to forty percent")),
            Entry("launcher-actions", width: width, height: 520, bar("safari", then: {
                CommandBarService.shared.openActions()
            })),
            Entry("launcher-ai-chat", width: width, height: 560, page {
                let session = LauncherChatSession(system: nil)
                session.setTranscriptForSnapshot([
                    LauncherAIMessage(role: .user, text: "Summarize on the selected text: “The launcher ranks…”"),
                    LauncherAIMessage(role: .assistant, text: """
                    - **Ranking** reads initials and word starts, so `vsc` finds Visual Studio Code.
                    - **Learning** remembers which row you chose for each prefix.
                    - **Speed**: every keystroke ranks the whole pool on the main thread in a few ms.
                    """),
                ], model: "llama3.2:latest")
                let text = FeatureStrings.launcher(.enUS)
                LauncherNavigator.shared.push(LauncherPage(title: text.aiSummarize, icon: .symbol("sparkles"),
                                                           placeholder: text.aiChatPlaceholder,
                                                           content: .chat(session)))
            }),
            Entry("launcher-list-page", width: width, height: 520, page {
                let rows = (0..<5).map { index in
                    var row = CommandBarEntry(
                        id: "event.sample\(index)", title: ["Design review", "1:1 with Maya", "Lunch",
                                                           "Ship launcher", "Gym"][index],
                        subtitle: ["Today 09:30–10:00 · Zoom", "Today 11:00–11:30", "Today 12:30–13:30",
                                   "Today 15:00–16:00", "Tomorrow 07:00–08:00"][index],
                        icon: .symbol(index == 0 ? "video" : "calendar"), run: { _ in })
                    row.launcher = LauncherRowDetail(accessory: ["in 20 min", "in 2 hr", "in 3 hr",
                                                                 "in 6 hr", "tomorrow"][index])
                    return row
                }
                let model = LauncherListModel(rows: rows, primaryActionTitle: "Join")
                LauncherNavigator.shared.push(.list("My Schedule", icon: .symbol("calendar"), model: model))
            }),
            Entry("launcher-form", width: width, height: 300, page {
                let form = LauncherFormModel(fields: [.init(placeholder: "Query"),
                                                      .init(placeholder: "Language", isOptional: true)]) { _ in }
                LauncherNavigator.shared.push(LauncherPage(title: "Search GitHub", icon: .symbol("terminal"),
                                                           placeholder: "Query", content: .form(form)))
            }),
            Entry("launcher-settings", width: 620, height: 760) {
                AnyView(Form { LauncherSettingsSections() }.formStyle(.grouped))
            },
        ]
    }
}
#endif
