// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

#if BENTO_DEVELOPMENT
import SwiftUI

extension SnapshotCatalog {
    @MainActor static var fable: [Entry] {
        [false, true].map { overview in
            Entry(overview ? "fable-overview" : "fable-claude", width: 392, height: 820) {
                var snapshot = AIUsageSnapshotFixtures.snapshot
                let reset = ISO8601DateFormatter().string(from: snapshot.now.addingTimeInterval(3 * 86_400))
                snapshot.limits[.claude] = AgentClaudeServer.limits([
                    "rate_limits_available": true, "rate_limits": [
                        "five_hour": ["utilization": 9], "seven_day": ["utilization": 16],
                        "model_scoped": [["display_name": "Fable", "utilization": 37, "resets_at": reset]]
                    ]
                ], observed: snapshot.now)
                return AnyView(AgentUsageDashboardView(
                    snapshot: snapshot, providers: [.claude, .codex], status: [:], account: nil, profiles: [],
                    provider: .constant(.claude), profileID: .constant(""), display: .remaining,
                    updating: false, failure: nil, refresh: {}, overview: .constant(overview))
                    .environment(\.bentoSurface, BentoSurfaceContext(style: .dropdown))
                    .panelGlassSurface())
            }
        }
    }
}
#endif
