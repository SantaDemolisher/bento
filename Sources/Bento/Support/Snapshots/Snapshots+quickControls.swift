// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

#if BENTO_DEVELOPMENT
import SwiftUI

extension SnapshotCatalog {
    @MainActor static var quickControls: [Entry] {
        [
            Entry("quick-controls-timer", width: CommandBarView.width + 40, height: 280) {
                CommandBarService.shared.prepareSnapshot(query: "set a timer for 15 minutes")
                return AnyView(CommandBarView(presentation: .window).padding(20)
                    .frame(maxHeight: .infinity, alignment: .top))
            },
            Entry("quick-controls-gemini", width: 460, height: 490) {
                var snapshot = AgentUsageSnapshot(loaded: true)
                let tokens = AgentTokens(input: 13_420, cacheRead: 41_800, output: 2_904, reasoning: 1_294)
                var totals = AgentTotals()
                totals.tokens = tokens
                totals.requests = 24
                totals.unpriced = 24
                var today = AgentPeriodUsage()
                today.byProvider = [.gemini: totals]
                today.models = [AgentShare(id: "gemini:2.5-pro", name: "Gemini 2.5 Pro",
                                          provider: .gemini, totals: totals, model: "gemini-2.5-pro")]
                snapshot.periods = [.today: today, .week: today, .month: today]
                return AnyView(AgentUsageDashboardView(snapshot: snapshot, providers: AgentProvider.usageProviders,
                                                       status: [:], account: nil, profiles: [], provider: .constant(.gemini),
                                                       profileID: .constant(""), display: .remaining,
                                                       updating: false, failure: nil, refresh: {})
                    .environment(\.bentoSurface, BentoSurfaceContext(style: .dropdown, close: {}))
                    .frame(maxHeight: .infinity, alignment: .top))
            },
        ]
    }
}
#endif
