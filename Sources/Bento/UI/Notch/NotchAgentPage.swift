// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// What the AI page shows at a width, read by the page to draw it and by the
/// island to make room for it, so the two never disagree.
struct NotchAgentPage {
    /// The logs are still being read for the first time.
    let loading: Bool
    /// Only agents that left something on this Mac, or whose accounts were
    /// added, get cards.
    let providers: [AgentProvider]
    let rows: [[NotchAgentTile]]
    /// The height of the question's card, which leads the page.
    let lead: CGFloat?

    /// As tall as its cards; nil while loading, when its progress fills the
    /// island.
    var height: CGFloat? { loading && lead == nil ? nil : NotchAgentSupport.contentHeight(lead: lead, rows) }

    /// What the island grows for past its budget: a whole question, and the
    /// top of what follows it.
    var shownWhole: CGFloat { lead.map { min($0 + 34, height ?? $0) } ?? 0 }

    static func current(width: CGFloat) -> NotchAgentPage {
        let service = AgentUsageService.shared, center = AgentSessionCenter.shared
        let usage = service.snapshot
        let claudeAccount = service.claudeProfile.isDefault ? nil : service.claudeProfile.id
        // Added Codex accounts have cards before, or without, any log.
        let accounts = NotchAgentSupport.showsCodexAccounts() ? CodexProfileLimitsService.shared.states.map(\.id) : []
        let loading = !usage.loaded && accounts.isEmpty
        // A session a hook reported counts too.
        let providers = center.pageProviders(NotchAgentSupport.pageProviders(
            snapshot: usage, hasCodexAccounts: !accounts.isEmpty, hasClaudeAccount: claudeAccount != nil))
        let lead = center.shownQuestion.map { request in
            MainActor.assumeIsolated { NotchAgentQuestionCard.height(request, width: width) }
        }
        let rows = loading || providers.isEmpty ? [] : NotchAgentSupport.rows(
            NotchAgentSupport.tiles(cards: NotchAgentSupport.cards(), providers: providers, codexAccounts: accounts,
                                    claudeAccount: claudeAccount, snapshot: usage, sessions: center.pageRows,
                                    asking: lead != nil, reviewHeight: ReviewQueue.shared.card.height),
            width: width)
        return NotchAgentPage(loading: loading, providers: providers, rows: rows, lead: lead)
    }
}
