// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// Gemini CLI records counters on model messages. Current versions append
/// JSONL, while older sessions put those same messages in a JSON document.
struct GeminiReader: AgentHarnessReader {
    var provider: AgentProvider { .gemini }

    func parse(_ line: Data, state: inout AgentLogState, now: Date) -> [AgentLogEntry] {
        guard let json = AgentLogParser.object(line) else { return [] }
        if let session = json["sessionId"] as? String, !session.isEmpty {
            state.session = session
            state.project = "Gemini CLI"
        }
        guard !state.session.isEmpty else { return [] }
        let checkpoint = json["$set"] as? [String: Any]
        let messages = (json["messages"] ?? checkpoint?["messages"]) as? [[String: Any]] ?? [json]
        return messages.compactMap { message in
            guard message["type"] as? String == "gemini", let id = message["id"] as? String, !id.isEmpty,
                  let date = AgentLogParser.timestamp(message["timestamp"]), date <= now,
                  let counts = message["tokens"] as? [String: Any] else { return nil }
            let prompt = AgentLogParser.int(counts["input"])
            let cached = min(prompt, AgentLogParser.int(counts["cached"]))
            let reasoning = AgentLogParser.int(counts["thoughts"])
            let tokens = AgentTokens(input: prompt - cached + AgentLogParser.int(counts["tool"]),
                                     cacheRead: cached, output: AgentLogParser.int(counts["output"]) + reasoning,
                                     reasoning: reasoning)
            guard tokens.total > 0 else { return nil }
            let model = message["model"] as? String ?? ""
            let record = AgentUsageRecord(provider: .gemini, date: date, model: model, project: state.project,
                                          session: state.session, tokens: tokens, cost: nil, savings: 0)
            return .usage(key: "gemini:\(state.session.utf8.count):\(state.session):\(id)", record: record,
                          billable: AgentBillable(tokens: tokens))
        }
    }
}
