// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// `--ai-usage-breakdown`: reads this Mac's Claude Code and Codex logs with
/// the app's own parser and store, and prints what AI Usage shows per period
/// and provider, so the numbers can be checked against the logs by hand.
/// Reads only; it writes no cache and starts no app.
enum AgentUsageBreakdownReport {
    static let flag = "--ai-usage-breakdown"
    private static let posix = Locale(identifier: "en_US_POSIX")

    static func runIfRequestedAndExit(arguments: [String] = CommandLine.arguments) {
        guard arguments.contains(flag) else { return }
        let now = Date()
        // The binary may run outside its bundle; the repository's copy is the same list.
        let shipped = AgentPriceSource.bundled()
            ?? (try? Data(contentsOf: URL(fileURLWithPath: "Resources/agent-prices.json"))).flatMap(AgentPriceList.decode)
        if let list = AgentPriceList.newer(shipped, AgentPriceSource.cached()?.list) { AgentPricing.install(list) }
        let providers: Set<AgentProvider> = [.claude, .codex]
        let horizon = Calendar.current.startOfDay(for: now).addingTimeInterval(-31 * 86_400)
        let store = AgentUsageStore()
        let logs = AgentLogReader.discover(AgentLogRoot.all(providers: providers), since: horizon)
        for log in logs {
            let cursor = AgentLogCursor(path: log.path, provider: log.provider)
            var entries: [AgentLogEntry] = []
            AgentLogReader.readAppended(cursor) { line in
                switch log.provider {
                case .claude: entries += AgentLogParser.parseClaude(line, state: &cursor.state, now: now)
                case .codex: entries += AgentLogParser.parseCodex(line, state: &cursor.state, now: now)
                default: break
                }
            }
            store.apply(entries, file: log.path, provider: log.provider, tracksTurns: cursor.tracksTurns,
                        parent: cursor.parent, modified: cursor.modified, now: now)
        }
        let snapshot = store.snapshot(plans: [:], providers: providers, now: now)
        print("AI Usage breakdown · \(logs.count) logs · \(now.formatted())")
        for period in AgentPeriod.allCases {
            let usage = snapshot.usage(period)
            for provider in [AgentProvider.claude, .codex] {
                let b = AgentUsageBreakdown.forProvider(provider, in: usage)
                guard b.requests > 0 || b.toolCalls > 0 else { continue }
                print("\n[\(period.rawValue)] \(provider.displayName)")
                for part in b.parts {
                    let cost = part.cost.map { String(format: "$%.2f", locale: posix, $0) } ?? "—"
                    let name = part.kind.title.padding(toLength: 12, withPad: " ", startingAt: 0)
                    let count = String(repeating: " ", count: max(0, 15 - part.tokens.formatted().count)) + part.tokens.formatted()
                    print("  \(name)\(count)  \(cost)")
                }
                for (name, cost) in [("Web Search", b.webSearchCost), ("Other Charges", b.otherCost)] where cost > 0 {
                    print("  \(name) \(String(format: "$%.2f", locale: posix, cost))")
                }
                print("  total tokens \(b.tokens.formatted()) · cache reads \(String(format: "%.1f", locale: posix, b.cacheReadShare * 100))%")
                print("  reasoning \(b.reasoning.formatted()) · tool calls \(b.toolCalls.formatted()) · requests \(b.requests.formatted()) · cost \(String(format: "$%.2f", locale: posix, b.cost))")
                let models = usage.models.filter { $0.provider == provider }.map { "\($0.model)=\($0.totals.requests)" }
                print("  models \(models.joined(separator: ", "))")
            }
        }
        exit(0)
    }
}
