// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// AI Usage's token breakdown: input, output, cache writes and reads, tool
/// calls and requests, read through the production parser and store.
enum AIUsageBreakdownTests {
    static func run(_ suite: TestSuite) {
        let previous = AgentPricing.list
        let shipped = (try? Data(contentsOf: URL(fileURLWithPath: "Resources/agent-prices.json"))).flatMap(AgentPriceList.decode)
        suite.expect(shipped != nil, "the shipped price list decodes")
        AgentPricing.install(shipped ?? .empty)
        defer { AgentPricing.install(previous) }
        suite.expect(Set(AgentProvider.allCases.filter(\.reportsToolCalls)) == [.claude, .codex],
                     "the Tool Calls metric is available only for readers that count calls")
        let malformed = AgentLogParser.codexWindows(["primary": ["used_percent": true],
                                                     "individual_limit": ["remaining_percent": false]], observed: Date())
        suite.expect(malformed?.isEmpty != false, "boolean fields in a Codex reply do not report invented percentages")
        let now = Date()
        let renewed = AgentLimitWindow(id: "session", kind: .session, minutes: 300, scope: nil, usedPercent: 95, resetsAt: now)
        let weekly = AgentLimitWindow(id: "week", kind: .weekly, minutes: 10080, scope: nil, usedPercent: 30,
                                      resetsAt: now.addingTimeInterval(600))
        let limits = AgentLimits(provider: .codex, windows: [renewed, weekly], observedAt: now, source: .account)
        suite.expect(limits.unexpired(at: now)?.windows == [weekly] && limits.unexpired(at: weekly.resetsAt!) == nil,
                     "the pinned quota falls back to the valid week, then becomes unknown until a new reading")
        var estimated = weekly
        estimated.estimatedResetsAt = now.addingTimeInterval(100)
        suite.expect(AgentLimitSupport.displayedReset(estimated, now: now) == estimated.estimatedResetsAt
                     && !estimated.hasRenewed(at: now.addingTimeInterval(101)),
                     "the Claude countdown uses its estimate while the later bound controls expiration")
        claudeFixture(suite)
        codexToolCalls(suite)
        costSplit(suite)
        archiveKeepsToolCalls(suite)
        axisLabels(suite)
    }

    private static func line(_ text: String) -> Data { Data(text.utf8) }

    /// One streamed content block, as Claude Code writes it: every block of a
    /// reply repeats its usage, and the output count grows to its final value.
    private static func claudeBlock(id: String, request: String, time: String, input: Int, write: Int, read: Int,
                                    output: Int, tool: String? = nil, session: String = "s1") -> Data {
        let content = tool.map { #"[{"type":"tool_use","id":"\#($0)","name":"Read","input":{}}]"# }
            ?? #"[{"type":"text","text":"private"}]"#
        return line("""
        {"type":"assistant","timestamp":"\(time)","sessionId":"\(session)","cwd":"/Users/me/code/app",\
        "requestId":"\(request)","message":{"id":"\(id)","model":"claude-opus-5-5","role":"assistant",\
        "stop_reason":null,"content":\(content),"usage":{"input_tokens":\(input),\
        "cache_creation_input_tokens":\(write),"cache_read_input_tokens":\(read),"output_tokens":\(output)}}}
        """)
    }

    /// The same computation the numbers were checked with by hand: unique
    /// replies by message and request id, tool calls by their own id.
    private static func claudeFixture(_ suite: TestSuite) {
        let now = ISO8601DateFormatter().date(from: "2026-11-26T18:00:00Z")!
        let replyA = [
            claudeBlock(id: "msg_A", request: "req_A", time: "2026-11-26T15:00:00.000Z", input: 3, write: 1000, read: 50000, output: 10),
            claudeBlock(id: "msg_A", request: "req_A", time: "2026-11-26T15:00:01.000Z", input: 3, write: 1000, read: 50000, output: 60),
            claudeBlock(id: "msg_A", request: "req_A", time: "2026-11-26T15:00:02.000Z", input: 3, write: 1000, read: 50000,
                        output: 120, tool: "toolu_1"),
        ]
        let replyB = [
            claudeBlock(id: "msg_B", request: "req_B", time: "2026-11-26T15:01:00.000Z", input: 1, write: 200, read: 60000,
                        output: 300, tool: "toolu_2"),
            claudeBlock(id: "msg_B", request: "req_B", time: "2026-11-26T15:01:01.000Z", input: 1, write: 200, read: 60000,
                        output: 300, tool: "toolu_3"),
        ]
        let store = AgentUsageStore()
        var state = AgentLogState()
        var entries: [AgentLogEntry] = []
        for data in replyA + replyB { entries += AgentLogParser.parseClaude(data, state: &state, now: now) }
        store.apply(entries, file: "a.jsonl", provider: .claude, tracksTurns: true, modified: now, now: now)
        // A resumed session copies reply B into a second log.
        var copyState = AgentLogState()
        var copy: [AgentLogEntry] = []
        for data in replyB { copy += AgentLogParser.parseClaude(data, state: &copyState, now: now) }
        store.apply(copy, file: "b.jsonl", provider: .claude, tracksTurns: true, modified: now, now: now)

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let snapshot = store.snapshot(plans: [:], providers: [.claude], now: now, calendar: calendar)
        let b = AgentUsageBreakdown.forProvider(.claude, in: snapshot.usage(.today))
        suite.expect(b.part(.input).tokens == 4, "input sums unique replies: \(b.part(.input).tokens)")
        suite.expect(b.part(.output).tokens == 420, "output keeps each reply's final count: \(b.part(.output).tokens)")
        suite.expect(b.part(.cacheWrite).tokens == 1200, "cache writes: \(b.part(.cacheWrite).tokens)")
        suite.expect(b.part(.cacheRead).tokens == 110_000, "cache reads: \(b.part(.cacheRead).tokens)")
        suite.expect(b.tokens == 111_624, "the parts add up to the total: \(b.tokens)")
        suite.expect(b.toolCalls == 3, "tool calls across a reply's lines and copies count once each: \(b.toolCalls)")
        suite.expect(b.requests == 2, "two replies: \(b.requests)")
        suite.expectClose(b.cacheReadShare, 110_000.0 / 111_624.0, "cache read share")
        let costs = b.parts.compactMap(\.cost)
        suite.expect(costs.count == 4, "every kind of a priced model gets an estimate")
        suite.expectClose(costs.reduce(0, +), b.cost, "the cost parts add up to the estimate", tol: 1e-9)
        suite.expect((b.part(.cacheRead).cost ?? 0) < (b.part(.cacheWrite).cost ?? 0) * 10,
                     "cache reads cost a fraction of their share of tokens")
    }

    private static func codexToolCalls(_ suite: TestSuite) {
        let now = AgentTimestamp.parse("2026-11-26T18:00:00Z")!
        func event(_ time: String, _ body: String) -> Data {
            line(#"{"timestamp":"2026-11-26T15:00:\#(time)Z","type":\#(body)}"#)
        }
        let metadata = event("00.000", #""session_meta","payload":{"id":"t1","cwd":"/Users/me/app"}"#)
        let context = event("00.100", #""turn_context","payload":{"model":"gpt-6-sol","cwd":"/Users/me/app"}"#)
        let start = event("00.200", #""event_msg","payload":{"type":"task_started"}"#)
        let firstCall = event("01.000", #""response_item","payload":{"type":"function_call","name":"shell","arguments":"{}","call_id":"c1"}"#)
        let output = event("01.100", #""response_item","payload":{"type":"function_call_output","call_id":"c1","output":"private"}"#)
        let totals = event("02.000", #""event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":1000,"cached_input_tokens":800,"output_tokens":50,"reasoning_output_tokens":20}}}"#)
        let lastCall = event("03.000", #""response_item","payload":{"type":"custom_tool_call","name":"apply_patch","input":"","call_id":"c2"}"#)
        let end = event("03.100", #""event_msg","payload":{"type":"task_complete"}"#)
        let nextStart = event("04.000", #""event_msg","payload":{"type":"task_started"}"#)
        let nextUsage = event("05.000", #""token_usage_record","payload":{"response_id":"next","usage":{"input_tokens":1500,"cached_input_tokens":1000,"output_tokens":40}}"#)

        let store = AgentUsageStore()
        var state = AgentLogState()
        func apply(_ lines: [Data], file: String, state: inout AgentLogState) {
            let entries = lines.flatMap { AgentLogParser.parseCodex($0, state: &state, now: now) }
            store.apply(entries, file: file, provider: .codex, tracksTurns: true, modified: now, now: now)
        }
        apply([metadata, context, start, firstCall, output, totals, firstCall, lastCall], file: "a", state: &state)
        suite.expect(store.turns["a"]?.tokens.toolCalls == 2,
                     "both calls belong to the original turn, even after its last token reading")
        apply([end, nextStart, nextUsage], file: "a", state: &state)
        suite.expect(store.turns["a"]?.tokens.toolCalls == 0, "a call never rolls into the next turn")
        let search = event("06.000", #""response_item","payload":{"type":"web_search_call","id":"search1"}"#)
        apply([search], file: "a", state: &state)
        suite.expect(store.turns["a"]?.tokens.toolCalls == 1, "provider tools can identify a call by item ID")

        var copied = AgentLogState()
        let copiedUsage = event("02.000", #""token_usage_record","payload":{"response_id":"copy","usage":{"input_tokens":1000,"output_tokens":50}}"#)
        apply([metadata, context, start, firstCall, copiedUsage, lastCall, end], file: "b", state: &copied)
        let contents = AgentUsageArchive.Contents(providers: [.codex], store: store.saved, cursors: [])
        let decoded = AgentUsageArchive.decode(AgentUsageArchive.encode(contents, build: "t"), build: "t")
        suite.expect(decoded == contents, "the archive round-trips stable Codex call identities")
        let loaded = AgentUsageStore(saved: decoded?.store ?? .init())
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let snapshot = loaded.snapshot(plans: [:], providers: [.codex], now: now, calendar: calendar)
        let b = AgentUsageBreakdown.forProvider(.codex, in: snapshot.usage(.today))
        suite.expect(b.toolCalls == 3 && b.requests == 3 && b.reasoning == 20,
                     "copies with different usage keys deduplicate calls without adding requests or tokens")
        suite.expect(store.saved.records.first { $0.key == "codex-tool:c2" }?.sources == ["a", "b"],
                     "both logs refer to the same tool call in the saved store")

        // Copy read first: the live log's turn still gets its calls, once.
        let reversed = AgentUsageStore()
        func applyTo(_ target: AgentUsageStore, _ lines: [Data], file: String, state: inout AgentLogState) {
            let entries = lines.flatMap { AgentLogParser.parseCodex($0, state: &state, now: now) }
            target.apply(entries, file: file, provider: .codex, tracksTurns: true, modified: now, now: now)
        }
        var copyFirst = AgentLogState()
        applyTo(reversed, [metadata, context, start, firstCall, copiedUsage, lastCall, end], file: "b", state: &copyFirst)
        var liveAfter = AgentLogState()
        applyTo(reversed, [metadata, context, start, firstCall, output, totals, firstCall, lastCall], file: "a", state: &liveAfter)
        suite.expect(reversed.turns["a"]?.tokens.toolCalls == 2,
                     "the emitting turn is credited even when a copy was read first: \(reversed.turns["a"]?.tokens.toolCalls ?? -1)")
        let reversedSnapshot = AgentUsageStore(saved: reversed.saved).snapshot(plans: [:], providers: [.codex], now: now, calendar: calendar)
        suite.expect(AgentUsageBreakdown.forProvider(.codex, in: reversedSnapshot.usage(.today)).toolCalls == 2,
                     "either read order still counts each call once")
    }

    private static func costSplit(_ suite: TestSuite) {
        let now = AgentTimestamp.parse("2026-11-26T18:00:00Z")!
        let model = "claude-sonnet-4-5"
        let usage = #"""
        {"input_tokens":200000,"cache_creation_input_tokens":1000,"cache_read_input_tokens":20000,
        "output_tokens":1000,"cache_creation":{"ephemeral_1h_input_tokens":500}}
        """#
        func entry(usage: String, state: inout AgentLogState) -> [AgentLogEntry] {
            let json = """
            {"type":"assistant","timestamp":"2026-11-26T15:00:00.000Z","sessionId":"s1","requestId":"req",
            "message":{"id":"msg","model":"\(model)","role":"assistant","content":[],"usage":\(usage)}}
            """
            return AgentLogParser.parseClaude(line(json), state: &state, now: now)
        }

        let store = AgentUsageStore()
        var state = AgentLogState()
        func apply(_ entries: [AgentLogEntry]) {
            store.apply(entries, file: "charges.jsonl", provider: .claude, tracksTurns: false, modified: now, now: now)
        }
        func breakdown() -> AgentUsageBreakdown {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(secondsFromGMT: 0)!
            let snapshot = store.snapshot(plans: [:], providers: [.claude], now: now, calendar: calendar)
            return .forProvider(.claude, in: snapshot.usage(.today))
        }
        apply(entry(usage: usage, state: &state))
        suite.expectClose(breakdown().webSearchCost, 0, "no web search fee before the final usage update")
        let withSearch = usage.dropLast() + #","server_tool_use":{"web_search_requests":1}}"#
        apply(entry(usage: String(withSearch), state: &state))

        // This response uses the same model but has no price for its service tier.
        let unpriced = AgentTokens(input: 300_000, output: 20_000)
        apply([.usage(key: "unpriced", record: AgentUsageRecord(provider: .claude, date: now, model: model,
                     project: "", session: "s1", tokens: unpriced, cost: nil, savings: 0),
                     billable: AgentBillable(tokens: unpriced, serviceTier: .unknown))])
        let other = AgentTokens(output: 100)
        apply([.usage(key: "reported", record: AgentUsageRecord(provider: .claude, date: now, model: model,
                     project: "", session: "s1", tokens: other, cost: 0.05, savings: 0, reportedCost: true),
                     billable: AgentBillable(tokens: other))])
        let b = breakdown()
        suite.expect(b.part(.input).tokens == 500_000 && b.part(.output).tokens == 21_100 && b.partialCost,
                     "unpriced responses keep their tokens and mark the total partial")
        suite.expectClose(b.part(.input).cost ?? -1, 1.2, "long-context input uses its own rate")
        suite.expectClose(b.part(.output).cost ?? -1, 0.0225, "long-context output uses its own rate")
        suite.expectClose(b.part(.cacheRead).cost ?? -1, 0.012, "cache reads use the long-context input multiplier")
        suite.expectClose(b.part(.cacheWrite).cost ?? -1, 0.00975, "short and long-lived writes use their respective rates")
        suite.expectClose(b.webSearchCost, 0.01, "a web search reported later is charged separately")
        suite.expectClose(b.otherCost, 0.05, "a reported lump-sum charge remains unitemized")
        suite.expectClose(b.parts.compactMap(\.cost).reduce(0, +) + b.webSearchCost + b.otherCost, b.cost,
                          "all categories add up to the total", tol: 1e-9)
        store.reprice()
        suite.expectClose(breakdown().webSearchCost, b.webSearchCost, "repricing preserves the itemized charges")
    }

    private static func archiveKeepsToolCalls(_ suite: TestSuite) {
        let now = ISO8601DateFormatter().date(from: "2026-11-26T18:00:00Z")!
        let store = AgentUsageStore()
        var state = AgentLogState()
        let entries = AgentLogParser.parseClaude(
            claudeBlock(id: "msg_C", request: "req_C", time: "2026-11-26T15:00:00.000Z", input: 1, write: 2, read: 3,
                        output: 4, tool: "toolu_9"), state: &state, now: now)
        store.apply(entries, file: "c.jsonl", provider: .claude, tracksTurns: true, modified: now, now: now)
        let cursor = AgentLogCursor(path: "/tmp/c.jsonl", provider: .claude)
        cursor.state = state
        let contents = AgentUsageArchive.Contents(providers: [.claude], store: store.saved, cursors: [cursor.saved])
        let decoded = AgentUsageArchive.decode(AgentUsageArchive.encode(contents, build: "t"), build: "t")
        suite.expect(decoded?.store.records.first?.record.tokens.toolCalls == 1, "the archive keeps tool calls")
        suite.expect(decoded?.cursors.first?.state.claudeToolIDs == ["toolu_9"], "the archive keeps a reply's call ids")
        suite.expect(decoded == contents, "the archive round-trips")
    }

    private static func axisLabels(_ suite: TestSuite) {
        let us = Locale(identifier: "en_US")
        suite.expect(AgentAxisFormat.tokens(200_000_000, locale: us) == "200M", "no scientific notation on token axes")
        suite.expect(AgentAxisFormat.tokens(2_500_000, locale: us) == "2.5M", "one decimal when needed")
        suite.expect(AgentAxisFormat.tokens(0, locale: us) == "0" && AgentAxisFormat.tokens(1_200, locale: us) == "1.2K",
                     "small values")
        suite.expect(AgentAxisFormat.tokens(1_500_000_000, locale: us) == "1.5B", "billions")
        suite.expect(AgentAxisFormat.cost(150, locale: us) == "$150" && AgentAxisFormat.cost(2.5, locale: us) == "$2.50",
                     "cost axis")
        suite.expect(AgentAxisFormat.tokens(2_500_000, locale: Locale(identifier: "de_DE")) == "2,5M", "in the reader's region")
    }
}
