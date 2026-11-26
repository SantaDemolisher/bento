// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// Where a period's tokens and estimated cost went, by kind of token. The
/// headline token total is mostly cache reads, which are cheap; this is what
/// makes that visible.
struct AgentUsageBreakdown: Equatable {
    enum Kind: String, CaseIterable, Identifiable {
        case input, output, cacheWrite, cacheRead
        var id: String { rawValue }

        var title: String {
            switch self {
            case .input: return "Input"
            case .output: return "Output"
            case .cacheWrite: return "Cache Write"
            case .cacheRead: return "Cache Read"
            }
        }
    }

    struct Part: Equatable, Identifiable {
        let kind: Kind
        let tokens: Int
        /// Estimated API cost of this kind; nil when no model in the period
        /// has a known price.
        let cost: Double?
        var id: Kind { kind }
    }

    let parts: [Part]
    /// Thinking tokens, already part of `output`.
    let reasoning: Int
    let toolCalls: Int
    let requests: Int
    let cost: Double
    let partialCost: Bool
    let webSearchCost: Double
    let otherCost: Double

    var tokens: Int { parts.reduce(0) { $0 + $1.tokens } }
    func part(_ kind: Kind) -> Part { parts.first { $0.kind == kind } ?? Part(kind: kind, tokens: 0, cost: nil) }

    /// The share of all tokens that were cache reads.
    var cacheReadShare: Double {
        tokens > 0 ? Double(part(.cacheRead).tokens) / Double(tokens) : 0
    }

    init(totals: AgentTotals, charges: AgentCharges = AgentCharges()) {
        let t = totals.tokens
        let counts: [Kind: Int] = [.input: t.input, .output: t.output, .cacheWrite: t.cacheWrite, .cacheRead: t.cacheRead]
        let costs: [Kind: Double] = [.input: charges.input, .output: charges.output,
                                     .cacheWrite: charges.cacheWrite, .cacheRead: charges.cacheRead]
        parts = Kind.allCases.map { Part(kind: $0, tokens: counts[$0] ?? 0,
                                         cost: charges.pricedResponses > 0 ? max(0, costs[$0] ?? 0) : nil) }
        webSearchCost = max(0, charges.webSearch)
        // Providers may report a total without an itemized bill.
        let remainder = totals.cost - charges.total
        otherCost = remainder > 1e-10 ? remainder : 0
        reasoning = t.reasoning
        toolCalls = t.toolCalls
        requests = totals.requests
        cost = totals.cost
        partialCost = totals.hasPartialCost
    }

    static func forProvider(_ provider: AgentProvider, in usage: AgentPeriodUsage) -> AgentUsageBreakdown {
        AgentUsageBreakdown(totals: usage.byProvider[provider] ?? AgentTotals(),
                            charges: usage.chargesByProvider[provider] ?? AgentCharges())
    }
}

/// Chart axis labels without scientific notation: 200M, not 2.0E8.
enum AgentAxisFormat {
    static func tokens(_ value: Double, locale: Locale = .autoupdatingCurrent) -> String {
        let magnitude = abs(value)
        func trimmed(_ scaled: Double, _ suffix: String) -> String {
            scaled.formatted(.number.precision(.fractionLength(0...1)).locale(locale)) + suffix
        }
        switch magnitude {
        case ..<1000: return String(Int(value.rounded()))
        case ..<1_000_000: return trimmed(value / 1000, "K")
        case ..<1_000_000_000: return trimmed(value / 1_000_000, "M")
        default: return trimmed(value / 1_000_000_000, "B")
        }
    }

    static func cost(_ value: Double, locale: Locale = .autoupdatingCurrent) -> String {
        if abs(value) >= 1000 { return "$" + tokens(value, locale: locale) }
        let digits = value.rounded() == value ? 0 : 2
        return "$" + value.formatted(.number.precision(.fractionLength(digits)).grouping(.never).locale(locale))
    }
}
