// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// "Will my limit last?" in the launcher: one row per account, with the answer under the question.
enum LimitForecastCommands {
    static func register() {
        LauncherCommands.register(id: "limit-forecast") {
            guard NotchAgentSupport.showsUsage() else { return [] }
            return entries(AgentUsageService.shared.snapshot, now: Date())
        }
    }

    static func entries(_ snapshot: AgentUsageSnapshot, now: Date) -> [CommandBarEntry] {
        AgentProvider.allCases.compactMap { provider in
            guard let limits = snapshot.limits[provider],
                  let answer = answer(limits, snapshot: snapshot, now: now) else { return nil }
            return CommandBarEntry(id: "action.limitForecast.\(provider.rawValue)",
                                   title: "Will my \(provider.displayName) limit last?", subtitle: answer,
                                   keywords: "will my limit last ai usage plan quota run out forecast reset session weekly",
                                   icon: .symbol("hourglass")) { _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    if AppFeature.agentUsage.isAvailable { AgentUsageDashboard.shared.show() } else { NotchService.shared.open(.agents) }
                }
            }
        }
    }

    /// The window that runs out first, else the one with the least left.
    static func answer(_ limits: AgentLimits, snapshot: AgentUsageSnapshot, now: Date) -> String? {
        let forecasts = limits.windows.compactMap { window in
            snapshot.forecast(window, at: now).map { (window: window, forecast: $0) }
        }
        if let first = forecasts.filter({ $0.forecast.runsOut != nil }).min(by: { $0.forecast.runsOut! < $1.forecast.runsOut! }) {
            return name(first.window) + ": " + first.forecast.sentence(now: now)
        }
        guard let window = AgentLimitSupport.binding(limits, now: now) else { return nil }
        if let forecast = snapshot.forecast(window, at: now) { return name(window) + ": " + forecast.sentence(now: now) }
        let left = "\(name(window)): \(AgentFormat.percent(window.remainingFraction)) left. "
        let age = now.timeIntervalSince(limits.observedAt)
        guard age < 15 * 60 else {
            return left + "Last checked \(AgentFormat.duration(age, locale: .autoupdatingCurrent, units: 1, style: .full)) ago."
        }
        guard window.usedPercent < 100 else { return left + "It’s used up until it resets." }
        if let minutes = window.minutes, let time = window.resetsAt?.timeIntervalSince(now), time < Double(minutes) * 30 {
            return left + "Resets in \(AgentFormat.duration(time, locale: .autoupdatingCurrent, units: 1, style: .full))."
        }
        return left + "Too early to tell if it lasts."
    }

    private static func name(_ window: AgentLimitWindow) -> String {
        let kind = window.kind == .session ? "Session" : window.kind == .weekly ? "Weekly" : "Limit"
        return window.scope.map { "\(kind) · \($0)" } ?? kind
    }
}
