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
    @State private var confirmingReset = false

    var body: some View {
        AgentUsageDashboardView(snapshot: usage.snapshot, providers: model.providers, status: model.status,
                                account: model.provider == .codex ? codex.overview : nil,
                                profiles: profiles.states, provider: $model.provider, profileID: $model.profileID,
                                display: NotchAgentLimitDisplay(rawValue: display) ?? .remaining,
                                updating: updating(model.provider, profile: currentProfile),
                                failure: failure(model.provider, profile: currentProfile),
                                accountLabel: model.provider == .claude ? usage.claudeAccountIdentity?.email : nil,
                                refresh: {
                                    if model.overview && model.providers.count > 1 {
                                        for item in model.providers { model.refresh(item, profileID: nil) }
                                    } else {
                                        model.refresh(model.provider, profileID: currentProfile?.id)
                                    }
                                },
                                requestReset: codex.failure == nil && codex.summary.map { $0.available > 0 } == true
                                    && !codex.redeeming ? { confirmingReset = true } : nil,
                                overview: $model.overview, codexOverview: codex.overview,
                                overviewDetails: Dictionary(uniqueKeysWithValues: model.providers.map { item in
                                    (item, AgentOverviewDetail(
                                        updating: updating(item, profile: nil), failure: failure(item, profile: nil),
                                        accountLabel: item == .claude ? usage.claudeAccountIdentity?.email : nil))
                                }))
            .onAppear(perform: model.selectAvailableProvider)
            .onChange(of: model.providers) { _, _ in model.selectAvailableProvider() }
            .onChange(of: profiles.states.map(\.id)) { _, ids in
                if !ids.contains(model.profileID) { model.profileID = "" }
            }
            .confirmationDialog("Use a Codex reset?", isPresented: $confirmingReset) {
                Button("Use Reset", role: .destructive) { codex.redeem() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This consumes one banked reset on the default Codex account.")
            }
    }

    private var currentProfile: CodexProfileLimitsState? {
        profiles.states.first { $0.id == model.profileID }
    }

    private func updating(_ provider: AgentProvider, profile currentProfile: CodexProfileLimitsState?) -> Bool {
        switch provider {
        case .codex: return currentProfile?.checking ?? (codex.checking || codex.redeeming)
        case .claude: return usage.claudeAccountChecking
        case .opencode, .copilot, .cursor, .gemini: return false
        }
    }

    private func failure(_ provider: AgentProvider, profile currentProfile: CodexProfileLimitsState?) -> String? {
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
}

/// AI Usage: one card per provider, after CodexBar's menu. Quotas first, then
/// what local usage cost and where its tokens went.
struct AgentUsageDashboardView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.bentoSurface) private var surface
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
    /// Bento: the "All" tab and what it needs for every provider at once.
    var overview: Binding<Bool> = .constant(false)
    var codexOverview: AgentCodexAccountOverview?
    var overviewDetails: [AgentProvider: AgentOverviewDetail] = [:]

    @AppStorage(DefaultsKey.notchAgentsPeriod) private var period = AgentPeriod.today.rawValue
    @State private var contentHeight: CGFloat = 520

    private var dropdown: Bool { surface.style == .dropdown }
    private var tint: AgentProviderTint { AgentProviderTint(provider) }
    private var showsOverview: Bool { overview.wrappedValue && providers.count > 1 }

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .padding(.bottom, 10)
            if providers.isEmpty {
                ContentUnavailableView("No Providers Enabled", systemImage: "sparkles",
                                       description: Text("Choose providers in AI Usage settings."))
                    .frame(height: 220)
            } else {
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            if showsOverview {
                                ForEach(providers) { item in overviewCard(item, at: context.date) }
                            } else {
                                providerCard(at: context.date)
                                usageCard
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.bottom, 12)
                        .frame(maxWidth: dropdown ? .infinity : 640)
                        .frame(maxWidth: .infinity)
                        .background(GeometryReader { proxy in
                            Color.clear.preference(key: AgentUsageHeightKey.self, value: proxy.size.height)
                        })
                    }
                    .scrollIndicators(.never)
                    .frame(height: dropdown ? min(contentHeight, maximumDropdownHeight) : nil)
                }
                .onPreferenceChange(AgentUsageHeightKey.self) { contentHeight = $0 }
            }
        }
        .frame(minWidth: dropdown ? nil : 420)
        .animation(.snappy(duration: 0.28), value: provider)
        .animation(.snappy(duration: 0.28), value: showsOverview)
    }

    private var maximumDropdownHeight: CGFloat {
        min(860, max(1, (surface.visibleScreenHeight ?? NSScreen.main?.visibleFrame.height ?? 900) - 120))
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 8) {
            if providers.count > 1 {
                HStack(spacing: 4) {
                    overviewChip
                    ForEach(providers) { item in providerChip(item) }
                }
                .padding(3)
                .background(Capsule().fill(PanelSurface.controlFill(for: colorScheme)))
            } else {
                Text("AI Usage").font(.headline)
            }
            Spacer(minLength: 4)
            Button(action: refresh) {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 13, weight: .semibold))
                    .rotationEffect(.degrees(isRefreshing ? 360 : 0))
                    .animation(isRefreshing ? .linear(duration: 0.9).repeatForever(autoreverses: false) : .default,
                               value: isRefreshing)
                    .frame(width: 26, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .disabled(isRefreshing || providers.isEmpty)
            .help("Refresh")
            .accessibilityLabel("Refresh")
            BentoSurfaceSettingsButton() // Bento: settingslinks
            BentoPopOutButton()
        }
    }

    private var isRefreshing: Bool {
        showsOverview ? overviewDetails.values.contains(where: \.updating) : updating
    }

    private var overviewChip: some View {
        let selected = showsOverview
        return Button { overview.wrappedValue = true } label: {
            HStack(spacing: 5) {
                Image(systemName: "square.grid.2x2.fill").font(.system(size: 11, weight: .semibold))
                Text("All").font(.system(size: 12, weight: .semibold)).lineLimit(1)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .foregroundStyle(selected ? Color.white : Color.primary)
            .background {
                if selected {
                    Capsule().fill(LinearGradient(colors: providers.prefix(2).map { AgentProviderTint($0).primary },
                                                  startPoint: .leading, endPoint: .trailing))
                        .shadow(color: Color.black.opacity(0.2), radius: 4, y: 1)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("Every provider at once")
        .accessibilityLabel("All providers")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func providerChip(_ item: AgentProvider) -> some View {
        let selected = item == provider && !showsOverview
        let chipTint = AgentProviderTint(item)
        return Button {
            provider = item
            overview.wrappedValue = false
        } label: {
            HStack(spacing: 5) {
                AgentProviderGlyph(provider: item, size: 13)
                    .foregroundStyle(selected ? Color.white : chipTint.primary)
                if selected || providers.count <= 2 {
                    Text(item.displayName).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .foregroundStyle(selected ? Color.white : Color.primary)
            .background {
                if selected {
                    Capsule().fill(chipTint.gradient)
                        .shadow(color: chipTint.primary.opacity(0.35), radius: 4, y: 1)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(item.displayName)
        .accessibilityLabel(item.displayName)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: Provider card

    private var selectedProfile: CodexProfileLimitsState? {
        provider == .codex ? profiles.first { $0.id == profileID } : nil
    }

    private func providerCard(at now: Date) -> some View {
        let limit = if let profile = selectedProfile {
            profile.currentLimits(at: now)
        } else {
            limits(for: provider)
        }
        return VStack(alignment: .leading, spacing: 12) {
            identity(limit: limit, now: now)
            if let limit, !limit.windows.isEmpty {
                VStack(spacing: 12) {
                    ForEach(limit.windows) { window in allowance(window, now: now, tint: tint) }
                }
            } else if provider.reportsLimits {
                Text(updating ? "Checking account usage…" : "No account quotas for \(provider.displayName).")
                    .font(.callout).foregroundStyle(.secondary)
            } else if provider == .gemini {
                Text("Local Gemini CLI sessions").font(.callout).foregroundStyle(.secondary)
            }
            if let failure {
                Label(failure, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(PanelMetricColor.orange(for: colorScheme))
            }
            if provider == .codex && selectedProfile == nil { codexExtras }
        }
        .padding(12)
        .background(cardBackground(glow: true))
    }

    private func identity(limit: AgentLimits?, now: Date) -> some View {
        HStack(alignment: .center, spacing: 10) {
            AgentProviderGlyph(provider: provider, size: 18)
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(tint.gradient))
                .shadow(color: tint.primary.opacity(0.35), radius: 5, y: 2)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(provider.displayName).font(.system(size: 15, weight: .semibold))
                    if let plan = planName {
                        Text(plan)
                            .font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .foregroundStyle(tint.primary)
                            .background(Capsule().fill(tint.primary.opacity(0.14)))
                    }
                }
                Text(subtitle(limit: limit, now: now))
                    .font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 4)
            if provider == .codex, !profiles.isEmpty {
                Picker("Account", selection: $profileID) {
                    Text("Default").tag("")
                    ForEach(profiles) { Text($0.profile.name).lineLimit(1).tag($0.id) }
                }
                .labelsHidden()
                .fixedSize()
                .controlSize(.small)
            }
            statusBadge
        }
    }

    private var planName: String? {
        selectedProfile == nil ? plan(for: provider) : selectedProfile?.plan
    }

    private func codexAccount(for item: AgentProvider) -> AgentCodexAccountOverview? {
        item == .codex ? account ?? codexOverview : nil
    }

    private func limits(for item: AgentProvider) -> AgentLimits? {
        [snapshot.limits[item], codexAccount(for: item)?.limits].compactMap { $0 }.max { $0.observedAt < $1.observedAt }
    }

    private func plan(for item: AgentProvider) -> String? {
        codexAccount(for: item)?.plan ?? snapshot.plans[item]?.name
    }

    private func updatedText(_ limit: AgentLimits?, now: Date) -> String? {
        guard let limit else { return nil }
        let age = now.timeIntervalSince(limit.observedAt)
        return age < 60 ? "Updated just now" : "Updated \(AgentFormat.duration(age, locale: .current, units: 1)) ago"
    }

    // MARK: All tab

    /// One provider on the All tab: who it is, every quota bar, and what
    /// today cost locally. Tapping the header opens that provider's tab.
    private func overviewCard(_ item: AgentProvider, at now: Date) -> some View {
        let itemTint = AgentProviderTint(item)
        let detail = overviewDetails[item]
        let limit = limits(for: item)
        let today = AgentUsageBreakdown.forProvider(item, in: snapshot.usage(.today))
        let subtitle = [detail?.accountLabel, updatedText(limit, now: now)].compactMap { $0 }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 11) {
            Button {
                provider = item
                overview.wrappedValue = false
            } label: {
                HStack(alignment: .center, spacing: 9) {
                    AgentProviderGlyph(provider: item, size: 15)
                        .foregroundStyle(.white)
                        .frame(width: 28, height: 28)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(itemTint.gradient))
                        .shadow(color: itemTint.primary.opacity(0.35), radius: 4, y: 1)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 6) {
                            Text(item.displayName).font(.system(size: 14, weight: .semibold))
                            if let plan = plan(for: item) {
                                Text(plan)
                                    .font(.system(size: 10, weight: .semibold))
                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                    .foregroundStyle(itemTint.primary)
                                    .background(Capsule().fill(itemTint.primary.opacity(0.14)))
                            }
                        }
                        Text(subtitle.isEmpty ? "Local usage" : subtitle)
                            .font(.caption).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                    Spacer(minLength: 4)
                    if let status = status[item] {
                        Circle()
                            .fill(status.severity == .none ? PanelMetricColor.green(for: colorScheme)
                                                           : PanelMetricColor.orange(for: colorScheme))
                            .frame(width: 7, height: 7)
                            .help(status.summary)
                    }
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Open \(item.displayName)")
            if let limit, !limit.windows.isEmpty {
                VStack(spacing: 10) {
                    ForEach(limit.windows) { window in allowance(window, now: now, tint: itemTint) }
                }
            } else if item.reportsLimits {
                Text(detail?.updating == true ? "Checking account usage…" : "No account quotas for \(item.displayName).")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if let failure = detail?.failure {
                Label(failure, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(PanelMetricColor.orange(for: colorScheme))
            }
            if today.requests > 0 || today.cost > 0 {
                HStack(spacing: 6) {
                    Text("Today").foregroundStyle(.secondary)
                    if item != .gemini {
                        Text(AgentFormat.cost(today.cost, partial: today.partialCost))
                            .fontWeight(.semibold).foregroundStyle(itemTint.gradient)
                        Text("·").foregroundStyle(.tertiary)
                    }
                    Text("\(AgentFormat.tokens(today.tokens)) tokens").foregroundStyle(.secondary)
                    Spacer()
                }
                .font(.system(size: 11).monospacedDigit())
            }
        }
        .padding(12)
        .background(cardBackground(glow: true, tint: itemTint))
    }

    private func subtitle(limit: AgentLimits?, now: Date) -> String {
        var parts: [String] = []
        if let accountLabel { parts.append(accountLabel) }
        if let limit {
            let age = now.timeIntervalSince(limit.observedAt)
            parts.append(age < 60 ? "Updated just now" : "Updated \(AgentFormat.duration(age, locale: .current, units: 1)) ago")
        }
        return parts.isEmpty ? "Local usage" : parts.joined(separator: " · ")
    }

    @ViewBuilder private var statusBadge: some View {
        if let status = status[provider], let url = AgentProviderStatus.page(for: provider) {
            let healthy = status.severity == .none
            Link(destination: url) {
                Circle()
                    .fill(healthy ? PanelMetricColor.green(for: colorScheme) : PanelMetricColor.orange(for: colorScheme))
                    .frame(width: 8, height: 8)
                    .padding(6)
                    .contentShape(Rectangle())
            }
            .help("\(status.summary) · checked \(status.checkedAt.formatted(date: .omitted, time: .shortened))")
            .accessibilityLabel(status.summary)
        }
    }

    private func allowance(_ window: AgentLimitWindow, now: Date, tint: AgentProviderTint) -> some View {
        let used = window.usedFraction
        let resets = AgentLimitSupport.displayedReset(window, now: now)
        let due = window.hasRenewed(at: now)
        let remaining = display == .remaining
        let fraction = remaining ? window.remainingFraction : used
        let pace = due ? nil : AgentLimitSupport.pace(for: window, now: now).map {
            remaining ? 1 - $0.elapsed : $0.elapsed
        }
        let usageValue = "\(AgentFormat.percent(fraction)) \(remaining ? "remaining" : "used")"
        let accessibilityValue = pace.map {
            "\(usageValue), \(AgentFormat.percent($0)) of window time \(remaining ? "remaining" : "elapsed")"
        } ?? usageValue
        let title: String
        switch window.kind {
        case .session: title = window.minutes.map { $0 == 300 ? "Session · 5h" : "Session · \($0)m" } ?? "Session"
        case .weekly: title = "Weekly"
        case .other:
            title = window.minutes.map { minutes in
                minutes.isMultiple(of: 60) ? "\(minutes / 60)-Hour" : "\(minutes)-Minute"
            } ?? "Allowance"
        }
        let label = window.scope.map { "\(title) · \($0)" } ?? title
        let barTint = quotaGradient(used: used, tint: tint)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(label).font(.system(size: 12, weight: .semibold))
                Spacer()
                if due {
                    Text("Waiting for refresh").font(.caption).foregroundStyle(.secondary)
                } else {
                    Text(AgentFormat.percent(fraction))
                        .font(.system(size: 15, weight: .bold, design: .rounded).monospacedDigit())
                        .contentTransition(.numericText(value: fraction))
                        .foregroundStyle(used >= 0.8 ? AnyShapeStyle(barTint) : AnyShapeStyle(.primary))
                    Text(remaining ? "left" : "used").font(.caption).foregroundStyle(.secondary)
                }
            }
            AgentGradientBar(fraction: due ? 0 : fraction, gradient: barTint, pace: pace)
                .accessibilityElement()
                .accessibilityLabel(label)
                .accessibilityValue(due ? "Waiting for refresh" : accessibilityValue)
            HStack {
                if let resets {
                    Label("\(window.estimatedResetsAt != nil ? "Resets in about" : "Resets in") \(AgentFormat.duration(resets.timeIntervalSince(now), locale: .current, units: 2))",
                          systemImage: "clock.arrow.circlepath")
                        .help(resets.formatted())
                }
                Spacer()
                if !due {
                    Text("\(AgentFormat.percent(remaining ? used : window.remainingFraction)) \(remaining ? "used" : "left")")
                }
            }
            .font(.caption2).foregroundStyle(.secondary)
            .labelStyle(.titleAndIcon)
            // Bento: limit-forecast. Added Codex accounts are read too rarely for one.
            if showsOverview || selectedProfile == nil, let forecast = snapshot.forecast(window, at: now) {
                Text(forecast.sentence(now: now))
                    .font(.caption)
                    .foregroundStyle(forecast.runsOut == nil ? Color.secondary : PanelMetricColor.orange(for: colorScheme))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .animation(.snappy, value: fraction)
    }

    /// The provider's own colours while there is room, warming to orange and
    /// red as the allowance runs out.
    private func quotaGradient(used: Double, tint: AgentProviderTint) -> LinearGradient {
        if used >= 0.95 {
            return LinearGradient(colors: [PanelMetricColor.orange(for: colorScheme), PanelMetricColor.red(for: colorScheme)],
                                  startPoint: .leading, endPoint: .trailing)
        }
        if used >= 0.8 {
            return LinearGradient(colors: [PanelMetricColor.yellow(for: colorScheme), PanelMetricColor.orange(for: colorScheme)],
                                  startPoint: .leading, endPoint: .trailing)
        }
        return tint.gradient
    }

    @ViewBuilder private var codexExtras: some View {
        let credits = account?.credits
        let resets = account?.resets
        if credits != nil || resets != nil {
            HStack(spacing: 8) {
                if let credits {
                    miniStat("Credits", credits.unlimited ? "Unlimited" : (credits.balance ?? (credits.hasCredits ? "Available" : "0")),
                             symbol: "creditcard")
                }
                if let resets {
                    miniStat("Banked Resets", resets.available.formatted(), symbol: "arrow.counterclockwise.circle")
                        .help(resets.nextExpiry.map { "Next reset credit expires \($0.formatted(date: .abbreviated, time: .omitted))" } ?? "")
                    if let requestReset {
                        Button("Use…", action: requestReset).controlSize(.small)
                    }
                }
            }
        }
    }

    private func miniStat(_ title: String, _ value: String, symbol: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).foregroundStyle(tint.primary)
            VStack(alignment: .leading, spacing: 0) {
                Text(value).font(.system(size: 12, weight: .semibold).monospacedDigit())
                Text(title).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(PanelSurface.controlFill(for: colorScheme)))
    }

    // MARK: Usage card

    private var usageCard: some View {
        let chosen = AgentPeriod(rawValue: period) ?? .today
        let usage = snapshot.usage(chosen)
        let breakdown = AgentUsageBreakdown.forProvider(provider, in: usage)
        let history = chosen == .today ? snapshot.hours : Array(snapshot.days.suffix(chosen.days))
        let showsCost = provider != .gemini
        let models = usage.models.filter { $0.provider == provider }
            .sorted { $0.totals.weight(byCost: showsCost) > $1.totals.weight(byCost: showsCost) }.prefix(4)
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Local Usage").font(.system(size: 12, weight: .semibold))
                Spacer()
                Picker("Period", selection: $period) {
                    Text("Today").tag(AgentPeriod.today.rawValue)
                    Text("7 Days").tag(AgentPeriod.week.rawValue)
                    Text("30 Days").tag(AgentPeriod.month.rawValue)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize().controlSize(.small)
            }
            if breakdown.requests == 0 && breakdown.toolCalls == 0 {
                Text(snapshot.loaded ? "No \(provider.displayName) usage recorded in this period." : "Reading local usage logs…")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                heroStats(breakdown)
                AgentTokenBreakdownView(breakdown: breakdown, tint: tint, showsCost: showsCost)
                if history.contains(where: { ($0.byProvider[provider]?.cost ?? 0) > 0 }) {
                    costChart(history, hourly: chosen == .today)
                }
                if !models.isEmpty { modelRows(Array(models), total: showsCost ? breakdown.cost : Double(breakdown.tokens), showsCost: showsCost) }
            }
        }
        .padding(12)
        .background(cardBackground(glow: false))
        .animation(.snappy(duration: 0.3), value: period)
    }

    private func heroStats(_ b: AgentUsageBreakdown) -> some View {
        HStack(spacing: 0) {
            if provider != .gemini {
                hero(AgentFormat.cost(b.cost, partial: b.partialCost), "Est. API Cost", value: b.cost, emphasized: true)
            }
            hero(AgentFormat.tokens(b.tokens), "Tokens", value: Double(b.tokens))
            hero(b.requests.formatted(), "Requests", value: Double(b.requests))
            if provider.reportsToolCalls {
                hero(b.toolCalls.formatted(), "Tool Calls", value: Double(b.toolCalls))
            }
        }
    }

    private func hero(_ text: String, _ title: String, value: Double, emphasized: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(text)
                .font(.system(size: emphasized ? 19 : 15, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(emphasized ? AnyShapeStyle(tint.gradient) : AnyShapeStyle(.primary))
                .contentTransition(.numericText(value: value))
                .lineLimit(1).minimumScaleFactor(0.7)
            Text(title).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func costChart(_ history: [AgentBucket], hourly: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(hourly ? "Estimated cost by hour" : "Estimated cost by day").font(.caption2).foregroundStyle(.secondary)
            Chart(history) { bucket in
                BarMark(x: .value("Time", bucket.start, unit: hourly ? .hour : .day),
                        y: .value("Cost", bucket.byProvider[provider]?.cost ?? 0))
                    .foregroundStyle(tint.verticalGradient)
                    .cornerRadius(3)
            }
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { value in
                    AxisGridLine().foregroundStyle(Color.primary.opacity(0.08))
                    AxisValueLabel {
                        if let amount = value.as(Double.self) { Text(AgentAxisFormat.cost(amount)) }
                    }
                }
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: hourly ? 4 : 5)) { _ in
                    AxisValueLabel(format: hourly ? .dateTime.hour() : .dateTime.day().month(.abbreviated))
                }
            }
            .frame(height: dropdown ? 84 : 120)
            .accessibilityLabel(hourly ? "Estimated cost by hour today" : "Estimated cost by day")
        }
    }

    private func modelRows(_ models: [AgentShare], total: Double, showsCost: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Models").font(.caption2).foregroundStyle(.secondary)
            ForEach(models) { model in
                let share = total > 0 ? model.totals.weight(byCost: showsCost) / total : 0
                HStack(spacing: 8) {
                    Text(model.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                    Spacer(minLength: 4)
                    Text(AgentFormat.tokens(model.totals.tokens.total)).foregroundStyle(.secondary)
                    if showsCost { Text(AgentFormat.cost(model.totals)).frame(minWidth: 52, alignment: .trailing) }
                }
                .font(.system(size: 11).monospacedDigit())
                .background(alignment: .leading) {
                    GeometryReader { proxy in
                        Capsule().fill(tint.primary.opacity(0.12))
                            .frame(width: proxy.size.width * share, height: 3)
                            .offset(y: proxy.size.height + 1)
                    }
                }
            }
        }
    }

    private func cardBackground(glow: Bool, tint: AgentProviderTint? = nil) -> some View {
        let tint = tint ?? self.tint
        return RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(PanelSurface.cardFill(for: colorScheme))
            .overlay {
                if glow {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(LinearGradient(colors: [tint.primary.opacity(colorScheme == .dark ? 0.16 : 0.10), .clear],
                                             startPoint: .topLeading, endPoint: .center))
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(PanelSurface.border(for: colorScheme), lineWidth: 0.7))
    }
}

/// Per-provider state the All tab shows next to each card.
struct AgentOverviewDetail: Equatable {
    var updating = false
    var failure: String?
    var accountLabel: String?
}

private struct AgentUsageHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// Where the tokens went: a stacked bar and one row per kind, with cache
/// reads set back because they are many and cheap.
struct AgentTokenBreakdownView: View {
    @Environment(\.colorScheme) private var colorScheme
    let breakdown: AgentUsageBreakdown
    let tint: AgentProviderTint
    let showsCost: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            GeometryReader { proxy in
                HStack(spacing: 2) {
                    ForEach(breakdown.parts.filter { $0.tokens > 0 }) { part in
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(color(part.kind))
                            .frame(width: max(3, proxy.size.width * width(part)))
                    }
                }
            }
            .frame(height: 8)
            .clipShape(Capsule())
            .accessibilityHidden(true)
            VStack(spacing: 4) {
                ForEach(breakdown.parts) { part in
                    row(part)
                    if part.kind == .output, breakdown.reasoning > 0 {
                        detail("of which reasoning", AgentFormat.tokens(breakdown.reasoning))
                    }
                }
                if breakdown.webSearchCost > 0 { feeRow("Web Search", cost: breakdown.webSearchCost) }
                if breakdown.otherCost > 0 { feeRow("Other Charges", cost: breakdown.otherCost) }
            }
            if showsCost || breakdown.cacheReadShare > 0 {
                Text(footnote)
                    .font(.caption2).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Cache reads would otherwise fill the whole bar; the bar shows tokens
    /// with cache reads squeezed to a quarter of their true share.
    private func width(_ part: AgentUsageBreakdown.Part) -> Double {
        let weight = { (p: AgentUsageBreakdown.Part) in Double(p.tokens) * (p.kind == .cacheRead ? 0.25 : 1) }
        let total = breakdown.parts.map(weight).reduce(0, +)
        return total > 0 ? weight(part) / total : 0
    }

    private func row(_ part: AgentUsageBreakdown.Part) -> some View {
        let muted = part.kind == .cacheRead
        return HStack(spacing: 7) {
            RoundedRectangle(cornerRadius: 2).fill(color(part.kind)).frame(width: 8, height: 8)
            Text(part.kind.title).foregroundStyle(muted ? .secondary : .primary)
            Spacer(minLength: 4)
            Text(AgentFormat.tokens(part.tokens))
                .foregroundStyle(muted ? .secondary : .primary)
                .contentTransition(.numericText(value: Double(part.tokens)))
            if showsCost {
                Text(part.cost.map { AgentFormat.cost($0) } ?? "—")
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 52, alignment: .trailing)
            }
        }
        .font(.system(size: 11.5, weight: muted ? .regular : .medium).monospacedDigit())
        .help(part.tokens.formatted() + " tokens")
        .accessibilityElement(children: .combine)
    }

    private func feeRow(_ title: String, cost: Double) -> some View {
        HStack(spacing: 7) {
            Color.clear.frame(width: 8, height: 1)
            Text(title)
            Spacer(minLength: 4)
            Text(AgentFormat.cost(cost)).foregroundStyle(.secondary)
                .frame(minWidth: 52, alignment: .trailing)
        }
        .font(.system(size: 11.5, weight: .medium).monospacedDigit())
        .accessibilityElement(children: .combine)
    }

    private func detail(_ title: String, _ value: String) -> some View {
        HStack(spacing: 7) {
            Color.clear.frame(width: 8, height: 1)
            Text(title)
            Spacer()
            Text(value)
            if showsCost { Color.clear.frame(width: 52, height: 1) }
        }
        .font(.system(size: 10.5).monospacedDigit())
        .foregroundStyle(.secondary)
    }

    private var footnote: String {
        let share = AgentFormat.percent(breakdown.cacheReadShare)
        if !showsCost { return "\(share) of tokens read from the prompt cache." }
        let read = breakdown.part(.cacheRead)
        guard read.tokens > 0 else { return "Estimated at API list prices." }
        let cost = breakdown.cost > 0 ? (read.cost ?? 0) / breakdown.cost : 0
        return "Cache reads are context re-read from the prompt cache, billed at a small fraction of the input price: \(share) of tokens, \(AgentFormat.percent(cost)) of cost."
    }

    private func color(_ kind: AgentUsageBreakdown.Kind) -> Color {
        switch kind {
        case .input: return tint.primary
        case .output: return tint.secondary
        case .cacheWrite: return PanelMetricColor.yellow(for: colorScheme)
        case .cacheRead: return Color.primary.opacity(colorScheme == .dark ? 0.28 : 0.2)
        }
    }
}

/// The fill shows quota usage. The tick shows the matching share of the time window.
struct AgentGradientBar: View {
    let fraction: Double
    let gradient: LinearGradient
    let pace: Double?

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.08))
                Capsule().fill(gradient)
                    .frame(width: max(fraction > 0 ? 6 : 0, proxy.size.width * min(1, max(0, fraction))))
                    .shadow(color: .black.opacity(0.12), radius: 1, y: 0.5)
            }
            .overlay(alignment: .leading) {
                if let pace {
                    let markerWidth: CGFloat = 4
                    Capsule()
                        .fill(Color.primary)
                        .overlay { Capsule().strokeBorder(.background, lineWidth: 1) }
                        .frame(width: markerWidth, height: 13)
                        .offset(x: max(0, proxy.size.width - markerWidth) * pace)
                        .accessibilityHidden(true)
                }
            }
        }
        .frame(height: 7)
    }
}

/// Each provider's colours: vivid, and distinct from each other.
struct AgentProviderTint {
    let primary: Color
    let secondary: Color

    init(_ provider: AgentProvider) {
        switch provider {
        case .claude:
            primary = Color(red: 0.85, green: 0.47, blue: 0.34)
            secondary = Color(red: 0.95, green: 0.66, blue: 0.30)
        case .codex:
            primary = Color(red: 0.26, green: 0.52, blue: 0.98)
            secondary = Color(red: 0.55, green: 0.38, blue: 0.96)
        case .opencode:
            primary = Color(red: 0.06, green: 0.70, blue: 0.51)
            secondary = Color(red: 0.20, green: 0.83, blue: 0.75)
        case .copilot:
            primary = Color(red: 0.43, green: 0.25, blue: 0.79)
            secondary = Color(red: 0.89, green: 0.35, blue: 0.69)
        case .cursor:
            primary = Color(red: 0.32, green: 0.40, blue: 0.52)
            secondary = Color(red: 0.55, green: 0.64, blue: 0.78)
        case .gemini:
            primary = Color(red: 0.22, green: 0.52, blue: 0.95)
            secondary = Color(red: 0.81, green: 0.37, blue: 0.70)
        }
    }

    var gradient: LinearGradient {
        LinearGradient(colors: [primary, secondary], startPoint: .leading, endPoint: .trailing)
    }

    var verticalGradient: LinearGradient {
        LinearGradient(colors: [secondary, primary], startPoint: .top, endPoint: .bottom)
    }
}

/// The provider's mark from the app's images, drawn as a template so it takes
/// the surrounding colour; an SF Symbol when the image is missing.
struct AgentProviderGlyph: View {
    let provider: AgentProvider
    var size: CGFloat = 14

    var body: some View {
        if let image = AgentProviderGlyph.image(provider) {
            Image(nsImage: image)
                .renderingMode(.template)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
        } else {
            Image(systemName: provider.symbol)
                .font(.system(size: size * 0.85, weight: .semibold))
                .frame(width: size, height: size)
        }
    }

    private static var cache: [AgentProvider: NSImage] = [:]

    static func image(_ provider: AgentProvider) -> NSImage? {
        if let cached = cache[provider] { return cached }
        guard let url = Bundle.main.url(forResource: "provider-\(provider.rawValue)", withExtension: "svg",
                                        subdirectory: "Images"),
              let image = NSImage(contentsOf: url) else { return nil }
        image.isTemplate = true
        cache[provider] = image
        return image
    }
}

private extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self { min(max(self, range.lowerBound), range.upperBound) }
}
