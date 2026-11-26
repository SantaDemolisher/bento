// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Charts
import SwiftUI

struct LiveAgentUsageDashboard: View {
    @ObservedObject var model: AgentUsageDashboard
    @ObservedObject private var usage = AgentUsageService.shared
    @ObservedObject private var codex = AgentCodexResetService.shared
    @ObservedObject private var profiles = CodexProfileLimitsService.shared
    @AppStorage(DefaultsKey.notchAgentsLimitDisplay) private var display = NotchAgentLimitDisplay.remaining.rawValue
    @State private var provider: AgentProvider = .codex
    @State private var selectedProfile = ""
    @State private var confirmingReset = false

    var body: some View {
        AgentUsageDashboardView(snapshot: usage.snapshot, providers: model.providers, status: model.status,
                                account: provider == .codex ? codex.overview : nil,
                                profiles: profiles.states, provider: $provider, profileID: $selectedProfile,
                                display: NotchAgentLimitDisplay(rawValue: display) ?? .remaining,
                                updating: updating, failure: failure,
                                accountLabel: provider == .claude ? usage.claudeAccountIdentity?.email : nil,
                                refresh: { model.refresh(provider, profileID: currentProfile?.id) },
                                requestReset: codex.failure == nil && codex.summary.map { $0.available > 0 } == true
                                    && !codex.redeeming ? { confirmingReset = true } : nil)
            .onAppear(perform: selectAvailableProvider)
            .onChange(of: model.providers) { _, _ in selectAvailableProvider() }
            .onChange(of: profiles.states.map(\.id)) { _, ids in
                if !ids.contains(selectedProfile) { selectedProfile = "" }
            }
            .confirmationDialog("Use a Codex reset?", isPresented: $confirmingReset) {
                Button("Use Reset", role: .destructive) { codex.redeem() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This consumes one banked reset on the default Codex account.")
            }
    }

    private var currentProfile: CodexProfileLimitsState? {
        profiles.states.first { $0.id == selectedProfile }
    }

    private var updating: Bool {
        switch provider {
        case .codex: return currentProfile?.checking ?? (codex.checking || codex.redeeming)
        case .claude: return usage.claudeAccountChecking
        case .opencode, .copilot, .cursor: return false
        }
    }

    private var failure: String? {
        if provider == .codex, let currentProfile {
            switch currentProfile.failure {
            case .needsSignIn: return "Sign in to this Codex account to read its quotas."
            case .missingCLI: return "Bento couldn’t find the Codex app or CLI."
            case .invalidProfile: return "This Codex home is no longer available."
            case .outdated: return "Update Codex to read account limits."
            case .unavailable: return "This account didn’t return a quota reading."
            default: return nil
            }
        }
        if provider == .codex {
            switch codex.failure {
            case .needsSignIn: return "Sign in to Codex to refresh account usage."
            case .missing: return "Bento couldn’t find the Codex app or CLI."
            case .outdated where codex.overview == nil: return "Update Codex to read account limits."
            case .unreachable, .refused: return "The last Codex account check failed."
            default: return nil
            }
        }
        if provider == .claude {
            switch usage.claudeAccountFailure {
            case .needsSignIn: return "Sign in to Claude Code to refresh account usage."
            case .missing: return "Bento couldn’t find the Claude Code CLI."
            case .outdated: return "Update Claude Code to read account limits."
            case .unreachable: return "The last Claude account check failed."
            case nil: return nil
            }
        }
        return nil
    }

    private func selectAvailableProvider() {
        if !model.providers.contains(provider), let first = model.providers.first { provider = first }
    }
}

struct AgentUsageDashboardView: View {
    @Environment(\.colorScheme) private var colorScheme
    let snapshot: AgentUsageSnapshot
    let providers: [AgentProvider]
    let status: [AgentProvider: AgentProviderStatus]
    let account: AgentCodexAccountOverview?
    let profiles: [CodexProfileLimitsState]
    @Binding var provider: AgentProvider
    @Binding var profileID: String
    let display: NotchAgentLimitDisplay
    let updating: Bool
    let failure: String?
    var accountLabel: String?
    let refresh: () -> Void
    var requestReset: (() -> Void)?

    @AppStorage(DefaultsKey.notchAgentsPeriod) private var period = AgentPeriod.today.rawValue

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                if !providers.isEmpty {
                    Picker("Provider", selection: $provider) {
                        ForEach(providers) { Text($0.displayName).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                Spacer(minLength: 12)
                if updating { ProgressView().controlSize(.small) }
                Button("Refresh", systemImage: "arrow.clockwise", action: refresh)
                    .disabled(updating || providers.isEmpty)
            }
            .padding(16)
            Divider()
            if providers.isEmpty {
                ContentUnavailableView("No Providers Enabled", systemImage: "sparkles",
                                       description: Text("Choose providers in AI Usage settings."))
            } else {
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            heading
                            quotas(at: context.date)
                            activity
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(18)
                    }
                }
            }
        }
        .frame(minWidth: 550, minHeight: 420)
    }

    private var selectedProfile: CodexProfileLimitsState? {
        provider == .codex ? profiles.first { $0.id == profileID } : nil
    }

    private var heading: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: provider.symbol)
                .font(.title2).foregroundStyle(.tint)
                .frame(width: 38, height: 38)
                .background(.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
            VStack(alignment: .leading, spacing: 4) {
                Text(provider.displayName).font(.title2.weight(.semibold))
                let plan = selectedProfile == nil ? account?.plan ?? snapshot.plans[provider]?.name : selectedProfile?.plan
                let details = [plan, accountLabel].compactMap { $0 }.joined(separator: " · ")
                if !details.isEmpty {
                    Text(details).font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle).help(details)
                }
            }
            Spacer()
            if let status = status[provider], let url = AgentProviderStatus.page(for: provider) {
                Link(destination: url) {
                    Label(status.summary, systemImage: status.severity == .none ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                        .font(.caption).foregroundStyle(status.severity == .none ? .green : .orange)
                        .lineLimit(2)
                }
                .help("Checked \(status.checkedAt.formatted(date: .omitted, time: .shortened))")
                .frame(maxWidth: 220)
            }
        }
    }

    private func quotas(at now: Date) -> some View {
        let limit = if let profile = selectedProfile {
            profile.currentLimits(at: now)
        } else {
            [snapshot.limits[provider], account?.limits].compactMap { $0 }.max { $0.observedAt < $1.observedAt }
        }
        return VStack(alignment: .leading, spacing: 11) {
            HStack {
                Label("Account Quotas", systemImage: "gauge.with.dots.needle.50percent").font(.headline)
                Spacer()
                if provider == .codex, !profiles.isEmpty {
                    Picker("Account", selection: $profileID) {
                        Text("Default Account").tag("")
                        ForEach(profiles) { Text($0.profile.name).lineLimit(1).tag($0.id) }
                    }
                    .frame(maxWidth: 210)
                    .labelsHidden()
                }
            }
            if let limit, !limit.windows.isEmpty {
                ForEach(limit.windows) { window in
                    allowance(window, now: now)
                }
                Text("\(quotaSource(limit.source)) · \(limit.observedAt.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption2).foregroundStyle(.secondary)
            } else {
                Text(updating ? "Checking account usage…" : "No account quotas are available for this provider.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if let failure { Label(failure, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange) }
            if provider == .codex && selectedProfile == nil {
                supplementaryCodex
            }
        }
        .padding(13)
        .background(.quaternary.opacity(0.46), in: RoundedRectangle(cornerRadius: 10))
    }

    private func allowance(_ window: AgentLimitWindow, now: Date) -> some View {
        let used = window.usedFraction
        let resets = window.resetsAt ?? window.estimatedResetsAt
        let due = window.resetsAt.map { $0 <= now } == true
        let fraction = display == .remaining ? 1 - used : used
        let title: String
        switch window.kind {
        case .session: title = window.minutes.map { $0 == 300 ? "5-Hour Window" : "\($0)-Minute Window" } ?? "Session"
        case .weekly: title = "Weekly Window"
        case .other:
            title = window.minutes.map { minutes in
                minutes.isMultiple(of: 60) ? "\(minutes / 60)-Hour Window" : "\(minutes)-Minute Window"
            } ?? "Allowance"
        }
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(window.scope.map { "\(title) · \($0)" } ?? title).font(.subheadline.weight(.medium))
                Spacer()
                if due {
                    Text("Waiting for refresh").foregroundStyle(.secondary)
                } else {
                    Text("\(AgentFormat.percent(fraction)) \(display == .remaining ? "remaining" : "used")")
                        .foregroundStyle(used >= 0.8 ? quotaTint(used: used) : .primary)
                        .monospacedDigit()
                }
            }
            .font(.callout)
            // Bento: polish — coloured by what is left, with the island's
            // thresholds: plenty, running low (80 % used), nearly out (95 %).
            UsageBar(fraction: due ? 0 : fraction, tint: due ? Color.secondary : quotaTint(used: used))
                .accessibilityElement()
                .accessibilityLabel(title)
                .accessibilityValue("\(AgentFormat.percent(fraction)) \(display == .remaining ? "remaining" : "used")")
            if let resets, resets > now {
                Text("\(window.resetsAt == nil ? "Estimated reset" : "Resets") in \(AgentFormat.duration(resets.timeIntervalSince(now), locale: .current, units: 2))")
                    .font(.caption).foregroundStyle(.secondary)
                    .help(resets.formatted())
            }
        }
    }

    private func quotaTint(used: Double) -> Color {
        if used >= 0.95 { return PanelMetricColor.red(for: colorScheme) }
        if used >= 0.8 { return PanelMetricColor.orange(for: colorScheme) }
        return PanelMetricColor.green(for: colorScheme)
    }

    private func quotaSource(_ source: AgentLimits.Source) -> String {
        switch source {
        case .account: return "Account"
        case .claudeApp: return "Claude desktop"
        case .sessionLog: return "Local session"
        }
    }

    @ViewBuilder private var supplementaryCodex: some View {
        if let credits = account?.credits {
            Divider()
            LabeledContent("Purchased Credits", value: credits.unlimited ? "Unlimited" : (credits.balance ?? (credits.hasCredits ? "Available" : "0")))
                .font(.callout)
        }
        if let resets = account?.resets {
            HStack {
                LabeledContent("Banked Resets", value: resets.available.formatted()).font(.callout)
                if let requestReset { Button("Use Reset…", action: requestReset) }
            }
            if let nextExpiry = resets.nextExpiry {
                Text("Next reset credit expires \(nextExpiry.formatted(date: .abbreviated, time: .omitted))")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var activity: some View {
        let chosen = AgentPeriod(rawValue: period) ?? .today
        let usage = snapshot.usage(chosen)
        let totals = usage.byProvider[provider] ?? AgentTotals()
        let history = chosen == .today ? snapshot.hours : Array(snapshot.days.suffix(chosen.days))
        let models = usage.models.filter { $0.provider == provider }.prefix(5)
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Local Usage", systemImage: "chart.bar.xaxis").font(.headline)
                Spacer()
                Picker("Period", selection: $period) {
                    Text("Today").tag(AgentPeriod.today.rawValue)
                    Text("7 Days").tag(AgentPeriod.week.rawValue)
                    Text("30 Days").tag(AgentPeriod.month.rawValue)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            HStack(spacing: 18) {
                activityStat("Tokens", AgentFormat.tokens(totals.tokens.total))
                activityStat("Requests", totals.requests.formatted())
                activityStat("Estimated API Cost", AgentFormat.cost(totals))
            }
            if history.contains(where: { ($0.byProvider[provider]?.tokens.total ?? 0) > 0 }) {
                Chart(history) { bucket in
                    BarMark(x: .value("Time", bucket.start, unit: chosen == .today ? .hour : .day),
                            y: .value("Tokens", bucket.byProvider[provider]?.tokens.total ?? 0))
                        .foregroundStyle(.tint)
                        .cornerRadius(3)
                }
                .frame(height: 112)
                .accessibilityLabel(chosen == .today ? "Tokens recorded today" : "Tokens recorded over \(chosen.days) days")
            } else {
                Text(snapshot.loaded ? "No token usage recorded in this period." : "Reading local usage logs…")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if !models.isEmpty {
                Divider()
                ForEach(models) { model in
                    LabeledContent(model.name, value: AgentFormat.tokens(model.totals.tokens.total))
                        .font(.callout)
                }
            }
        }
        .padding(13)
        .background(.quaternary.opacity(0.46), in: RoundedRectangle(cornerRadius: 10))
    }

    private func activityStat(_ name: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value).font(.title3.weight(.semibold).monospacedDigit())
            Text(name).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
