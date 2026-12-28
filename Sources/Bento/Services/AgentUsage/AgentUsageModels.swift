// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// The coding agents whose session logs the island reads. Their names are
/// product names and stay untranslated.
enum AgentProvider: String, CaseIterable, Identifiable, Codable {
    case claude, codex, opencode, copilot, cursor, gemini

    static let usageProviders: [Self] = [.claude, .codex, .gemini]

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .claude: return "Claude"
        case .codex: return "Codex"
        case .opencode: return "OpenCode"
        case .copilot: return "GitHub Copilot"
        case .cursor: return "Cursor"
        case .gemini: return "Gemini"
        }
    }

    var symbol: String {
        switch self {
        case .claude: return "sparkle"
        case .codex: return "chevron.left.forwardslash.chevron.right"
        case .opencode: return "terminal"
        case .copilot: return "infinity"
        case .cursor: return "cursorarrow"
        case .gemini: return "sparkles"
        }
    }

    /// Whether the provider records a plan allowance in its local logs.
    var reportsLimits: Bool { self != .copilot && self != .cursor && self != .gemini }

    /// Whether the local usage reader counts each tool call.
    var reportsToolCalls: Bool { self == .claude || self == .codex }
}

/// Token counts in the shape both logs can be reduced to. `input` excludes
/// cache traffic, and `output` already contains the reasoning tokens.
struct AgentTokens: Equatable {
    var input = 0
    var cacheWrite = 0
    var cacheRead = 0
    var output = 0
    var reasoning = 0
    /// Tool calls the responses asked for, each counted once by its call
    /// identifier. Not tokens: `total` leaves them out.
    var toolCalls = 0

    var total: Int { input + cacheWrite + cacheRead + output }
    /// Everything the model read, cached or not.
    var prompt: Int { input + cacheWrite + cacheRead }
    var cacheHitRate: Double? { prompt > 0 ? Double(cacheRead) / Double(prompt) : nil }

    static func += (lhs: inout AgentTokens, rhs: AgentTokens) {
        lhs.input += rhs.input
        lhs.cacheWrite += rhs.cacheWrite
        lhs.cacheRead += rhs.cacheRead
        lhs.output += rhs.output
        lhs.reasoning += rhs.reasoning
        lhs.toolCalls += rhs.toolCalls
    }

    static func - (lhs: AgentTokens, rhs: AgentTokens) -> AgentTokens {
        AgentTokens(input: lhs.input - rhs.input, cacheWrite: lhs.cacheWrite - rhs.cacheWrite,
                    cacheRead: lhs.cacheRead - rhs.cacheRead, output: lhs.output - rhs.output,
                    reasoning: lhs.reasoning - rhs.reasoning, toolCalls: lhs.toolCalls - rhs.toolCalls)
    }

    /// Streamed replies are logged once per content block, and the earlier
    /// blocks carry the output counted so far. The largest reading is final.
    func merged(with other: AgentTokens) -> AgentTokens {
        AgentTokens(input: max(input, other.input), cacheWrite: max(cacheWrite, other.cacheWrite),
                    cacheRead: max(cacheRead, other.cacheRead), output: max(output, other.output),
                    reasoning: max(reasoning, other.reasoning), toolCalls: max(toolCalls, other.toolCalls))
    }
}

/// One billed model response.
struct AgentUsageRecord: Equatable {
    let provider: AgentProvider
    var date: Date
    var model: String
    let project: String
    let session: String
    /// Model requests represented by this record; checkpoints may hold several.
    let requests: Int
    var tokens: AgentTokens
    /// What the response would cost at API list prices, in US dollars. Nil
    /// when the model has no known price.
    var cost: Double?
    /// What cache reads saved against paying the full input price.
    var savings: Double
    /// Whether cost was reported directly by the provider rather than derived from list pricing.
    var reportedCost: Bool = false

    init(provider: AgentProvider, date: Date, model: String, project: String, session: String,
         requests: Int = 1, tokens: AgentTokens, cost: Double?, savings: Double, reportedCost: Bool = false) {
        self.provider = provider
        self.date = date
        self.model = model
        self.project = project
        self.session = session
        self.requests = requests
        self.tokens = tokens
        self.cost = cost
        self.savings = savings
        self.reportedCost = reportedCost
    }
}

/// A usage allowance and how much of it is spent, as the provider reports it.
struct AgentLimitWindow: Equatable, Identifiable {
    enum Kind: String {
        case session, weekly, other
    }

    let id: String
    let kind: Kind
    /// How long the window lasts, when the provider says so.
    let minutes: Int?
    /// A model the allowance applies to; nil when it covers everything.
    let scope: String?
    let usedPercent: Double
    let resetsAt: Date?
    /// A presentation estimate, never a deadline for clearing usage or alerts.
    var estimatedResetsAt: Date? = nil

    var usedFraction: Double { min(1, max(0, usedPercent / 100)) }
    var remainingFraction: Double { 1 - usedFraction }

    func hasRenewed(at now: Date) -> Bool { resetsAt.map { $0 <= now } ?? false }
}

struct AgentLimits: Equatable {
    enum Source: Equatable {
        /// Saved on this Mac by the Claude app, which checks them itself.
        case claudeApp
        /// Copied by the agent into its session log with each response.
        case sessionLog
        /// Asked of the agent on request, which checks the account itself.
        case account
    }

    let provider: AgentProvider
    var windows: [AgentLimitWindow]
    let observedAt: Date
    let source: Source

    func unexpired(at now: Date) -> Self? {
        var reading = self
        reading.windows.removeAll { $0.hasRenewed(at: now) }
        return reading.windows.isEmpty ? nil : reading
    }

    /// Whether a warning at `threshold` could be near. Sessions fill fast, longer windows slowly.
    func nearsWarning(at threshold: Double) -> Bool {
        windows.contains { $0.usedPercent < threshold && $0.usedPercent >= threshold - ($0.kind == .session ? 50 : 10) }
    }

    /// Whether more was used than in `previous`, counting a window that reset since from zero.
    func rose(since previous: Self) -> Bool {
        windows.contains { window in
            let before = previous.windows.first { $0.id == window.id && !$0.hasRenewed(at: observedAt) }
            return window.usedPercent > before?.usedPercent ?? 0
        }
    }

    /// Whether a window started over between `date` and `now`.
    func renewed(since date: Date, by now: Date) -> Bool {
        windows.contains { window in window.resetsAt.map { $0 > date && $0 <= now } ?? false }
    }
}

/// The subscription an account is on, when the agent's local files say.
struct AgentPlan: Equatable {
    let name: String
    /// Monthly list price in US dollars, used only to compare API value.
    let monthlyPrice: Double?
}

/// A turn an agent is working on right now, from its session log.
struct AgentLiveSession: Equatable, Identifiable {
    let id: String
    let provider: AgentProvider
    let started: Date
    var lastActivity: Date
    var model: String
    var project: String
    var tokens: AgentTokens
    var cost: Double
    /// Codex calls already credited to this turn, even if a log is replayed.
    var toolCallCredits: Set<String> = []
}

/// Something worth a moment in the closed island.
enum AgentUsageEvent: Equatable {
    case finished(provider: AgentProvider, duration: TimeInterval, cost: Double, tokens: Int, project: String)
    case limitWarning(provider: AgentProvider, window: AgentLimitWindow)
    case limitReset(provider: AgentProvider, window: AgentLimitWindow)
    case budgetReached(spent: Double, budget: Double, partial: Bool)
    // Bento: limit-forecast
    case limitForecast(provider: AgentProvider, window: AgentLimitWindow, forecast: AgentLimitForecast)
}
