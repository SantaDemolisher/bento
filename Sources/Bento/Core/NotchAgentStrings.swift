// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

struct NotchAgentStrings {
    let title = "AI Agents"
    var hubDescription: String { "See local agent usage, plan limits and active sessions in the Dynamic Island." }
    var settingsDescription: String { "Reads local usage logs, including Gemini CLI sessions. Bento keeps usage counters on this Mac." }
    let restingTitle = "AI limits"
    let limitsCard = "Limits"
    let spendCard = "Spending"
    let liveCard = "Now"
    let trendCard = "Trend"
    let modelsCard = "Models"
    let projectsCard = "Projects"
    let activityCard = "Activity"
    let today = "Today"
    let week = "7 days"
    let month = "30 days"
    let session = "Session"
    let weekly = "Week"
    let estimated = "Estimated from this Mac"
    let claudeLimitsHint = "Set up plan limits…"
    let waitingForLimits = "Limits appear after the next reply"
    let noSession = "No session running"
    let apiValue = "API value"
    let tokensFormat = "%@ tokens"
    let cachedFormat = "%@ from cache"
    let writtenFormat = "%@ written"
    let savedFormat = "%@ saved by the cache"
    let planMultipleFormat = "%1$@ the price of %2$@"
    let idle = "Idle"
    let noActivity = "Nothing in this period"
    var empty: String { "Start an agent session to see local usage here." }
    let loading = "Reading usage…"
    let noCards = "Choose what this page shows in Dynamic Island settings."
    let partialCostNote = "Missing token counts or model prices can leave costs incomplete. Any amount shown is a lower bound. A dash means the cost is unknown."
    let streak = "Days in a row"
    let activeDays = "Active days"
    let busiestDay = "Busiest day"
    let finishedFormat = "%@ finished"
    let limitRenewed = "Limit renewed"
    let budgetTitle = "Daily budget"
    let leftFormat = "%@ left"
    let usedFormat = "%@ used"
    let agents = "Agents"
    let found = "Found on this Mac"
    let notFound = "Not found on this Mac"
    let cardsTitle = "Cards"
    let cardsHint = "Drag to reorder. Charts take the full width of the island."
    let limitsAs = "Show limits as"
    let remaining = "Left"
    let used = "Used"
    let limitFocus = "Limit to show"
    let mostUsed = "Most used"
    let liveTitle = "While an agent works"
    let liveActivity = "Show it in the closed Dynamic Island"
    let readout = "Beside the camera"
    let readoutElapsed = "Time"
    let readoutTokens = "Tokens written"
    let readoutLimit = "Limit"
    let alerts = "Alerts"
    let finishAlert = "When a task finishes"
    let finishAfter = "For tasks longer than"
    let anyLength = "Any length"
    let limitAlert = "Near a plan limit"
    let limitAt = "Warn at"
    let forecastAlert = "Warn early if it won’t last" // Bento: limit-forecast
    let budget = "Daily API value budget"
    let off = "Off"
    let updatedFormat = "Updated %@"
    let claudeLimitsTitle = "Claude plan limits"
    let claudeLimitsCurrentFormat = "Read from the Claude app, updated %@"
    let claudeLimitsStaleFormat = "The Claude app last checked them %@."
    let claudeLimitsMenuBar = "Claude checks your limits only while its icon is in the menu bar. Turn the icon on in the Claude app settings, and your limits appear here within minutes."
    let claudeLimitsNoApp = "Plan limits come from Claude Code or from the Claude app, which is not on this Mac. Until then, the 5-hour session is estimated from Claude Code activity."
    let claudeLimitsPrivacy = "Claude Code checks your account’s limits, including use on other machines, with its own sign-in, which Bento never reads. No prompt is sent. When it cannot check, the percentages the Claude app saves on this Mac are used."
    let claudeCodeMissing = "Claude Code was not found on this Mac."
    let claudeCodeSignedOut = "Sign in to Claude Code so it can check your account’s limits."
    let claudeCodeOutdated = "Update Claude Code so it can check your account’s limits."
    let claudeCodeUnreachable = "Claude Code could not check your account’s limits. It tries again later."
    let openClaude = "Open Claude"
    let getClaude = "Get the Claude app"
    let priceUpdates = "Keep prices up to date"
    let priceUpdatesHint = "Downloads the public price list from GitHub once a day, so new models get an API value without an app update. Nothing about your usage is sent."
    let pricesFromFormat = "Price list of %@"
    let valueNote = "API value is what the same work would cost at API list prices. Plans charge a fixed price instead."
    let resetsCard = "Resets"
    let useReset = "Use a reset"
    let resetConfirm = "Reset the session and weekly limits now?"
    let confirmReset = "Reset"
    let resetting = "Resetting…"
    let resetDone = "Limits reset"
    let resetNotNeeded = "Your usage doesn’t need a reset yet"
    let resetTaken = "That reset was already used"
    let resetFailed = "Couldn’t use the reset"
    let resetsNone = "No resets available"
    let resetsExpiryFormat = "Next expires %@"
    let resetsNeedCodex = "Needs the Codex app or CLI"
    let resetsSignIn = "Sign in to Codex with a plan to see resets"
    let resetsUpdate = "Update Codex to use resets here"
    let resetsCheckFailed = "Couldn’t check resets"
    let resetsHelp = "A reset renews the Codex session and weekly limits at once. Codex checks your resets with its own sign-in, which Bento never reads."

    func tokens(_ count: String) -> String { String(format: tokensFormat, count) }
    func cached(_ share: String) -> String { String(format: cachedFormat, share) }
    func written(_ count: String) -> String { String(format: writtenFormat, count) }
    func saved(_ amount: String) -> String { String(format: savedFormat, amount) }
    func costDescription(_ reading: String, partial: Bool) -> String {
        partial ? reading + " · " + partialCostNote : reading
    }
    func planMultiple(_ multiple: String, plan: String) -> String { String(format: planMultipleFormat, multiple, plan) }
    func finished(_ agent: String) -> String { String(format: finishedFormat, agent) }
    func left(_ share: String) -> String { String(format: leftFormat, share) }
    func usedShare(_ share: String) -> String { String(format: usedFormat, share) }
    func updated(_ when: String) -> String { String(format: updatedFormat, when) }
    func claudeLimitsCurrent(_ when: String) -> String { String(format: claudeLimitsCurrentFormat, when) }
    func claudeLimitsStale(_ when: String) -> String { String(format: claudeLimitsStaleFormat, when) }
    func pricesFrom(_ day: String) -> String { String(format: pricesFromFormat, day) }
    func resetsExpiry(_ when: String) -> String { String(format: resetsExpiryFormat, when) }

    /// Why Claude Code could not check the account's limits.
    func claudeCode(_ failure: AgentClaudeServer.Failure) -> String {
        switch failure {
        case .missing: return claudeCodeMissing
        case .needsSignIn: return claudeCodeSignedOut
        case .outdated: return claudeCodeOutdated
        case .unreachable: return claudeCodeUnreachable
        }
    }

    func period(_ period: AgentPeriod) -> String {
        switch period {
        case .today: return today
        case .week: return week
        case .month: return month
        }
    }

    func card(_ card: NotchAgentCard) -> String {
        switch card {
        case .limits: return limitsCard
        case .spend: return spendCard
        case .live: return liveCard
        case .trend: return trendCard
        case .models: return modelsCard
        case .projects: return projectsCard
        case .activity: return activityCard
        case .resets: return resetsCard
        case .review: return ReviewQueueStrings.enUS.title // Bento: ready-to-check
        }
    }

    func readout(_ readout: NotchAgentReadout) -> String {
        switch readout {
        case .elapsed: return readoutElapsed
        case .tokens: return readoutTokens
        case .cost: return apiValue.prefix(1).uppercased() + apiValue.dropFirst()
        case .limit: return readoutLimit
        }
    }

    func limitFocus(_ focus: NotchAgentLimitFocus) -> String {
        switch focus {
        case .mostUsed: return mostUsed
        case .session: return session
        case .weekly: return weekly
        }
    }
}

extension FeatureStrings {
    static func notchAgents(_ language: AppLanguage) -> NotchAgentStrings { .enUS }
}

extension NotchAgentStrings {
    static let enUS = NotchAgentStrings()
}
