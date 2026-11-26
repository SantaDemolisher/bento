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

    var tokens: Int { parts.reduce(0) { $0 + $1.tokens } }
    func part(_ kind: Kind) -> Part { parts.first { $0.kind == kind } ?? Part(kind: kind, tokens: 0, cost: nil) }

    /// The share of all tokens that were cache reads.
    var cacheReadShare: Double {
        tokens > 0 ? Double(part(.cacheRead).tokens) / Double(tokens) : 0
    }

    /// `models` are the period's model rows for the same scope as `totals`.
    /// Each priced model's cost is split by what each kind of token costs at
    /// its list rates, so the parts add up to the reported estimate even when
    /// a tier or long-context premium applied.
    init(totals: AgentTotals, models: [AgentShare], price: (String) -> AgentPrice? = { AgentPricing.price(for: $0) }) {
        var costs: [Kind: Double] = [:]
        var priced = false
        for model in models {
            guard let rates = price(model.model), model.totals.cost > 0 else { continue }
            let t = model.totals.tokens
            let weights: [Kind: Double] = [
                .input: Double(t.input) * rates.input / 1_000_000,
                .output: Double(t.output) * rates.output / 1_000_000,
                .cacheWrite: Double(t.cacheWrite) * rates.cacheWrite / 1_000_000,
                .cacheRead: Double(t.cacheRead) * rates.cacheRead / 1_000_000,
            ]
            let sum = weights.values.reduce(0, +)
            guard sum > 0 else { continue }
            priced = true
            // Cache writes bill at a short- or long-lived rate the totals do
            // not separate. At standard rates whatever the other kinds leave
            // is the writes' own cost; otherwise every kind shares a premium.
            let others = sum - (weights[.cacheWrite] ?? 0)
            let residual = model.totals.cost - others
            let writes = Double(t.cacheWrite) / 1_000_000
            if residual >= writes * rates.cacheWrite * 0.999 - 1e-9,
               residual <= writes * max(rates.cacheWrite, rates.cacheWriteLong) * 1.001 + 1e-9 {
                for (kind, weight) in weights where kind != .cacheWrite { costs[kind, default: 0] += weight }
                costs[.cacheWrite, default: 0] += max(0, residual)
            } else {
                let scale = model.totals.cost / sum
                for (kind, weight) in weights { costs[kind, default: 0] += weight * scale }
            }
        }
        let t = totals.tokens
        let counts: [Kind: Int] = [.input: t.input, .output: t.output, .cacheWrite: t.cacheWrite, .cacheRead: t.cacheRead]
        parts = Kind.allCases.map { Part(kind: $0, tokens: counts[$0] ?? 0, cost: priced ? costs[$0] ?? 0 : nil) }
        reasoning = t.reasoning
        toolCalls = t.toolCalls
        requests = totals.requests
        cost = totals.cost
        partialCost = totals.hasPartialCost
    }

    static func forProvider(_ provider: AgentProvider, in usage: AgentPeriodUsage) -> AgentUsageBreakdown {
        AgentUsageBreakdown(totals: usage.byProvider[provider] ?? AgentTotals(),
                            models: usage.models.filter { $0.provider == provider })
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
