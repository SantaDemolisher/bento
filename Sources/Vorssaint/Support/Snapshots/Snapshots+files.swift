// SPDX-License-Identifier: GPL-3.0-or-later

// Copyright (C) 2026 Bento contributors

#if VORSSAINT_DEVELOPMENT
import SwiftUI

extension SnapshotCatalog {
    @MainActor static var files: [Entry] {
        [
            Entry("files-converter", width: 730, height: 530) {
                let model = FileToolsWindow()
                let formats = [
                    BentoFileConverter.Format(id: "office_pdf", label: "PDF Document", note: "Preserves page layout."),
                    BentoFileConverter.Format(id: "office_odt", label: "OpenDocument Text", note: ""),
                ]
                model.prepareSnapshot(rows: [
                    .init(input: URL(fileURLWithPath: "/sample/Launch Brief.docx"),
                          inspection: .init(category: "Document", formats: formats, message: ""), format: "office_pdf"),
                    .init(input: URL(fileURLWithPath: "/sample/Hand-off Notes.docx"),
                          inspection: .init(category: "Document", formats: formats, message: ""), format: "office_odt",
                          output: URL(fileURLWithPath: "/sample/Hand-off Notes (converted).odt")),
                ])
                return AnyView(FileToolsView(model: model))
            },
            Entry("files-archives", width: 730, height: 530) {
                let model = FileToolsWindow()
                model.prepareSnapshot(archive: URL(fileURLWithPath: "/sample/Launch Files.zip"), entries: [
                    .init(path: "Documents", isDirectory: true, size: 0),
                    .init(path: "Documents/Launch Brief.pdf", isDirectory: false, size: 552_610),
                    .init(path: "Documents/Release Checklist.txt", isDirectory: false, size: 4_096),
                    .init(path: "Assets", isDirectory: true, size: 0),
                    .init(path: "Assets/Release Header.png", isDirectory: false, size: 1_236_250),
                ])
                return AnyView(FileToolsView(model: model))
            },
            Entry("files-shelf-convert", width: 160, height: 64) {
                AnyView(ShelfFileConversionButton(onOpen: {}, onDropFiles: { _ in }))
            },
            Entry("files-file-settings", width: 680, height: 520) {
                AnyView(FileToolsSettings())
            },
            Entry("files-browser-picker", width: 468, height: 410) {
                let browsers = BrowserRoutingService.installedBrowsers()
                let url = URL(string: "https://example.com/projects/release")!
                let request = BrowserRoutingService.Request(urls: [url], browsers: browsers,
                                                            preferred: browsers.first?.id)
                return AnyView(BrowserPickerView(request: request, onChoose: { _, _ in }, onCancel: {}))
            },
            Entry("files-browser-settings", width: 680, height: 620) {
                let browser = BrowserRoutingService.installedBrowsers().first?.id ?? ""
                return AnyView(BrowserRoutingSettings(previewRules: [
                    BrowserRule(domain: "example.com", source: "com.apple.mail", browser: browser)
                ]))
            },
            Entry("files-selection-toolbar", width: 300, height: 84) {
                let actions = SelectionToolbar.availableActions(for: "https://example.com")
                return AnyView(SelectionToolbar(actions: actions) { _ in })
            },
            Entry("files-selection-settings", width: 680, height: 555) {
                AnyView(SelectionActionsSettings())
            },
            Entry("files-selection-count", width: 575, height: 400) {
                AnyView(SelectionResultView(action: .count, text: "The release checklist is ready for review."))
            },
            Entry("files-selection-dictionary", width: 575, height: 400) {
                AnyView(SelectionResultView(action: .define, text: "checklist"))
            },
            Entry("files-selection-translation", width: 575, height: 400) {
                AnyView(SelectionResultView(action: .translate, text: "La liste de contrôle est prête.", snapshot: true))
            },
            Entry("files-selection-rewrite", width: 575, height: 400) {
                AnyView(SelectionResultView(action: .rewrite, text: "There is a checklist that now can be reviewed.",
                                            snapshot: true))
            },
            Entry("files-screen-ocr-settings", width: 680, height: 390) {
                AnyView(Form { ScreenTextCaptureSettings() }.formStyle(.grouped))
            },
            Entry("files-recall-search", width: 920, height: 620) {
                let model = RecallWindow()
                model.prepareSnapshot(.search, moments: recallMoments())
                return AnyView(RecallView(model: model, loadFrames: false))
            },
            Entry("files-recall-timeline", width: 920, height: 620) {
                let model = RecallWindow()
                model.prepareSnapshot(.timeline, moments: recallMoments())
                return AnyView(RecallView(model: model, loadFrames: false))
            },
            Entry("files-recall-settings", width: 680, height: 330) {
                AnyView(RecallSettings())
            },
            Entry("files-ai-usage", width: 790, height: 654) {
                let now = Date()
                var snapshot = AgentUsageSnapshot()
                snapshot.loaded = true
                let windows = [
                    AgentLimitWindow(id: "session", kind: .session, minutes: 300, scope: nil,
                                     usedPercent: 22, resetsAt: now.addingTimeInterval(9_000)),
                    AgentLimitWindow(id: "week", kind: .weekly, minutes: 10_080, scope: nil,
                                     usedPercent: 83, resetsAt: now.addingTimeInterval(243_000)),
                ]
                let limits = AgentLimits(provider: .codex, windows: windows, observedAt: now, source: .account)
                snapshot.limits[.codex] = limits
                let activity = [1_900_000, 2_800_000, 1_510_000, 3_800_000, 2_310_000, 1_710_000, 2_334_000]
                snapshot.days = activity.enumerated().map { index, tokens in
                    AgentBucket(start: Calendar.current.date(byAdding: .day, value: index - 6, to: now) ?? now,
                                byProvider: [.codex: AgentTotals(tokens: AgentTokens(input: tokens), cost: 3.72, requests: 45)])
                }
                let today = Calendar.current.startOfDay(for: now)
                snapshot.hours = activity.enumerated().map { index, tokens in
                    AgentBucket(start: today.addingTimeInterval(Double(index) * 3_600),
                                byProvider: [.codex: AgentTotals(tokens: AgentTokens(input: tokens / 4))])
                }
                snapshot.periods[.today] = AgentPeriodUsage(
                    byProvider: snapshot.days.last?.byProvider ?? [:],
                    models: [AgentShare(id: "codex.gpt", name: "GPT-5", provider: .codex,
                                        totals: AgentTotals(tokens: AgentTokens(input: 1_750_000)))]
                )
                let resets = AgentCodexResetSummary(available: 1, resets: [], limits: limits, checkedAt: now)
                let account = AgentCodexAccountOverview(limits: limits, plan: "Pro",
                                                        credits: .init(balance: "250", unlimited: false, hasCredits: true),
                                                        resets: resets, checkedAt: now)
                let status = AgentProviderStatus(summary: "All Systems Operational", severity: .none, checkedAt: now)
                return AnyView(AgentUsageDashboardView(snapshot: snapshot, providers: [.codex, .claude],
                                                       status: [.codex: status], account: account, profiles: [],
                                                       provider: .constant(.codex), profileID: .constant(""),
                                                       display: .remaining, updating: false, failure: nil,
                                                       refresh: {}, requestReset: {}))
            },
            Entry("files-ai-settings", width: 680, height: 620) {
                AnyView(AgentUsageDashboardSettings())
            },
        ]
    }

    private static func recallMoments() -> [RecallMoment] {
        [
            RecallMoment(frameID: 310, date: Date().addingTimeInterval(-180), app: "Safari", window: "Release Checklist",
                         link: "https://example.com/checklist", text: "Confirm the build, check the screenshots, and review the release checklist."),
            RecallMoment(frameID: 278, date: Date().addingTimeInterval(-840), app: "Notes", window: "Planning Notes",
                         text: "Bring the approved checklist into the release folder."),
            RecallMoment(frameID: 221, date: Date().addingTimeInterval(-1_670), app: "Finder", window: "Release Files",
                         text: "Release Checklist.pdf"),
        ]
    }
}
#endif
