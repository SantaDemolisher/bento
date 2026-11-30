// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

#if VORSSAINT_DEVELOPMENT
import AppKit
import SwiftUI

/// ws/aiusage views for `--render-snapshots`. Only ws/aiusage edits this file.
extension SnapshotCatalog {
    @MainActor static var aiusage: [Entry] {
        [
            Entry("aiusage-dropdown-all", width: 392, height: 900) {
                AnyView(AIUsageSnapshotFixtures.dashboard(.claude, style: .dropdown, overview: true))
            },
            Entry("aiusage-dropdown-claude", width: 392, height: 900) {
                AnyView(AIUsageSnapshotFixtures.dashboard(.claude, style: .dropdown))
            },
            Entry("aiusage-dropdown-codex", width: 392, height: 900) {
                AnyView(AIUsageSnapshotFixtures.dashboard(.codex, style: .dropdown, period: .week))
            },
            Entry("aiusage-window", width: 560, height: 960) {
                AnyView(AIUsageSnapshotFixtures.dashboard(.claude, style: .window, period: .month))
            },
            Entry("aiusage-menubar-readout", width: 260, height: 60) {
                AnyView(AIUsageSnapshotFixtures.readout)
            },
            Entry("aiusage-surface-header", width: 420, height: 120) {
                AnyView(AIUsageSnapshotFixtures.genericHeader)
            },
        ]
    }
}

@MainActor
enum AIUsageSnapshotFixtures {
    /// The current minute, so quota bars read as live rather than "waiting
    /// for refresh" whenever the fixtures are rendered.
    static var now: Date {
        Date(timeIntervalSinceReferenceDate: (Date().timeIntervalSinceReferenceDate / 60).rounded(.down) * 60)
    }

    static func totals(input: Int, output: Int, write: Int, read: Int, reasoning: Int = 0, tools: Int, requests: Int,
                       cost: Double) -> AgentTotals {
        var totals = AgentTotals()
        totals.tokens = AgentTokens(input: input, cacheWrite: write, cacheRead: read, output: output,
                                    reasoning: reasoning, toolCalls: tools)
        totals.requests = requests
        totals.cost = cost
        return totals
    }

    static var snapshot: AgentUsageSnapshot {
        var snapshot = AgentUsageSnapshot()
        snapshot.loaded = true
        snapshot.now = now
        let claudeToday = totals(input: 3_162, output: 1_330_955, write: 3_931_187, read: 497_142_813, reasoning: 462_090,
                                 tools: 1_727, requests: 1_537, cost: 156.26)
        let codexToday = totals(input: 2_804_055, output: 666_240, write: 0, read: 115_804_928, reasoning: 204_669,
                                tools: 804, requests: 817, cost: 31.40)
        let claudeWeek = totals(input: 6_515, output: 2_980_456, write: 12_255_929, read: 836_739_275, reasoning: 1_146_336,
                                tools: 3_544, requests: 3_075, cost: 312.80)
        let codexWeek = totals(input: 6_468_653, output: 1_075_384, write: 0, read: 292_205_824, reasoning: 319_804,
                               tools: 1_899, requests: 1_966, cost: 74.12)
        let claudeMonth = totals(input: 45_119, output: 21_386_112, write: 97_494_864, read: 4_843_162_240,
                                 reasoning: 10_281_952, tools: 24_214, requests: 21_458, cost: 2_318.40)
        func usage(_ claude: AgentTotals, _ codex: AgentTotals, fable: Bool) -> AgentPeriodUsage {
            var period = AgentPeriodUsage()
            period.byProvider = [.claude: claude, .codex: codex]
            var total = claude
            total += codex
            period.total = total
            var opus = claude
            var models = [AgentShare(id: "claude:Opus 5.5", name: "Opus 5.5", provider: .claude, totals: opus,
                                     model: "claude-opus-5-5")]
            if fable {
                opus.cost *= 0.82
                models = [AgentShare(id: "claude:Opus 5.5", name: "Opus 5.5", provider: .claude, totals: opus,
                                     model: "claude-opus-5-5"),
                          AgentShare(id: "claude:Fable 5.2", name: "Fable 5.2", provider: .claude,
                                     totals: totals(input: 900, output: 210_000, write: 1_200_000, read: 61_000_000,
                                                    tools: 410, requests: 540, cost: claude.cost * 0.18),
                                     model: "claude-fable-5-2")]
            }
            models.append(AgentShare(id: "codex:GPT-6.2 Sol", name: "GPT-6.2 Sol", provider: .codex, totals: codex,
                                     model: "gpt-6.2-sol"))
            period.models = models
            return period
        }
        snapshot.periods = [.today: usage(claudeToday, codexToday, fable: false),
                            .week: usage(claudeWeek, codexWeek, fable: true),
                            .month: usage(claudeMonth, codexWeek, fable: true)]
        let startOfDay = Calendar.current.startOfDay(for: now)
        let costs: [Double] = [0, 0, 0, 0, 0, 0, 0, 3.2, 14.6, 28.1, 41.7, 36.9, 31.8]
        snapshot.hours = (0..<24).map { hour in
            var bucket = AgentBucket(start: startOfDay.addingTimeInterval(Double(hour) * 3600))
            let cost = hour < costs.count ? costs[hour] : 0
            bucket.byProvider[.claude] = totals(input: 0, output: 0, write: 0, read: Int(cost * 3_000_000), tools: 0,
                                                requests: 1, cost: cost)
            bucket.byProvider[.codex] = totals(input: 0, output: 0, write: 0, read: 0, tools: 0, requests: 1, cost: cost * 0.2)
            return bucket
        }
        snapshot.days = (0..<30).map { offset in
            var bucket = AgentBucket(start: startOfDay.addingTimeInterval(Double(offset - 29) * 86_400))
            let cost = [42.0, 88, 120, 64, 0, 18, 95, 143, 77, 156][offset % 10]
            bucket.byProvider[.claude] = totals(input: 0, output: 0, write: 0, read: 0, tools: 0, requests: 1, cost: cost)
            bucket.byProvider[.codex] = totals(input: 0, output: 0, write: 0, read: 0, tools: 0, requests: 1, cost: cost * 0.3)
            return bucket
        }
        snapshot.limits[.claude] = AgentLimits(provider: .claude, windows: [
            AgentLimitWindow(id: "five_hour", kind: .session, minutes: 300, scope: nil, usedPercent: 9,
                             resetsAt: now.addingTimeInterval(2 * 3600 + 13 * 60)),
            AgentLimitWindow(id: "seven_day", kind: .weekly, minutes: 10_080, scope: nil, usedPercent: 16,
                             resetsAt: now.addingTimeInterval(3 * 86_400 + 5 * 3600)),
            AgentLimitWindow(id: "seven_day_opus", kind: .weekly, minutes: 10_080, scope: "Opus", usedPercent: 86,
                             resetsAt: now.addingTimeInterval(3 * 86_400 + 5 * 3600)),
        ], observedAt: now.addingTimeInterval(-120), source: .account)
        snapshot.limits[.codex] = AgentLimits(provider: .codex, windows: [
            AgentLimitWindow(id: "primary", kind: .session, minutes: 300, scope: nil, usedPercent: 41,
                             resetsAt: now.addingTimeInterval(3 * 3600 + 2 * 60)),
            AgentLimitWindow(id: "secondary", kind: .weekly, minutes: 10_080, scope: nil, usedPercent: 97,
                             resetsAt: now.addingTimeInterval(18 * 3600)),
        ], observedAt: now.addingTimeInterval(-40), source: .sessionLog)
        snapshot.plans[.claude] = AgentPlan(name: "Max 20x", monthlyPrice: 200)
        snapshot.plans[.codex] = AgentPlan(name: "Pro", monthlyPrice: 200)
        return snapshot
    }

    static func dashboard(_ provider: AgentProvider, style: BentoSurfaceStyle, period: AgentPeriod = .today,
                          overview: Bool = false) -> some View {
        UserDefaults.standard.set(period.rawValue, forKey: DefaultsKey.notchAgentsPeriod)
        if let list = AgentPriceSource.bundled() { AgentPricing.install(list) }
        let context = BentoSurfaceContext(style: style, popOut: style == .dropdown ? {} : nil,
                                          dockBack: style == .window ? {} : nil, close: {})
        let account = provider == .codex
            ? AgentCodexAccountOverview(limits: nil, plan: "Pro", credits: AgentCodexCredits(balance: "$12.40", unlimited: false, hasCredits: true),
                                        resets: nil, checkedAt: now)
            : nil
        return AgentUsageDashboardView(
            snapshot: snapshot, providers: [.claude, .codex],
            status: [provider: AgentProviderStatus(summary: "All Systems Operational", severity: .none, checkedAt: now)],
            account: account, profiles: [], provider: .constant(provider), profileID: .constant(""),
            display: .remaining, updating: false, failure: nil,
            accountLabel: provider == .claude ? "me@example.com" : nil, refresh: {},
            overview: .constant(overview),
            codexOverview: AgentCodexAccountOverview(limits: nil, plan: "Pro",
                                                     credits: AgentCodexCredits(balance: "$12.40", unlimited: false,
                                                                                hasCredits: true),
                                                     resets: nil, checkedAt: now),
            overviewDetails: [.claude: AgentOverviewDetail(accountLabel: "me@example.com"), .codex: AgentOverviewDetail()])
            .environment(\.bentoSurface, context)
            .frame(maxHeight: .infinity, alignment: .top)
            .panelGlassSurface()
    }

    static var readout: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                if let image = AgentMenuBarReadout.image([(.claude, "91%"), (.codex, "84%")]) {
                    Image(nsImage: image).renderingMode(.template).foregroundStyle(.primary)
                }
                Spacer()
            }
            .frame(height: 30)
            .background(.bar)
        }
        .padding(10)
    }

    static var genericHeader: some View {
        let context = BentoSurfaceContext(style: .dropdown, popOut: {}, dockBack: nil, close: {})
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("Recall").font(.headline)
                Spacer()
                BentoPopOutButton()
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)
            .padding(.bottom, 6)
            Divider()
            Spacer()
        }
        .environment(\.bentoSurface, context)
        .panelGlassSurface()
    }
}
#endif
