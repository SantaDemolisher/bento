// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Combine
import SwiftUI

final class AgentUsageDashboard: ObservableObject {
    static let shared = AgentUsageDashboard()

    enum Pin: String, CaseIterable, Identifiable {
        case off, both, codex, claude
        var id: Self { self }
        var title: String {
            switch self {
            case .off: return "Off"
            case .both: return "Codex and Claude"
            case .codex: return "Codex"
            case .claude: return "Claude"
            }
        }
        var providers: [AgentProvider] {
            switch self {
            case .off: return []
            case .both: return [.codex, .claude]
            case .codex: return [.codex]
            case .claude: return [.claude]
            }
        }
    }

    @Published private(set) var status: [AgentProvider: AgentProviderStatus] = [:]
    @Published private(set) var providers: [AgentProvider] = []
    /// Kept here, not in the view, so popping the dropdown out keeps it.
    @Published var provider: AgentProvider = .claude
    /// Bento: the "All" tab, every provider's quotas on one page. Opens there
    /// by default; picking a provider chip shows that provider's detail.
    @Published var overview = UserDefaults.standard.bool(forKey: DefaultsKey.agentUsageOverview) {
        didSet { UserDefaults.standard.set(overview, forKey: DefaultsKey.agentUsageOverview) }
    }
    @Published var profileID = ""
    // Bento: aiusage — a dropdown under its menu bar item, or a window.
    private lazy var surface: BentoSurfacePresenter = {
        let surface = BentoSurfacePresenter(id: "agentUsage", title: "AI Usage", styleKey: DefaultsKey.agentUsageOpenAs,
                                            dropdownSize: CGSize(width: 392, height: 0),
                                            windowSize: CGSize(width: 560, height: 760),
                                            minimumSize: CGSize(width: 420, height: 480))
        surface.providesOwnHeader = true
        surface.settingsDestination = AppFeature.agentUsage.settingsDestination // Bento: settingslinks
        return surface
    }()
    private var windowVisible = false
    private var claudeQuotas = (visible: false, pinned: false)
    private var pinnedProviders: [AgentProvider] = []
    private var item: NSStatusItem?
    private var quotaSubscription: AnyCancellable?
    private var timer: Timer?
    private var statusJob: Task<Void, Never>?
    private var statusAttempted = Date.distantPast
    private var statusProviders: Set<AgentProvider> = []
    private var menuReadoutKey = ""

    /// Opens AI Usage as the person prefers: by default a dropdown hanging
    /// from `anchor`, or from Bento's own item when opened elsewhere.
    func show(anchor: NSStatusBarButton? = nil, style: BentoSurfaceStyle? = nil) {
        guard AppFeature.agentUsage.isAvailable else { return }
        windowVisible = true
        syncWithPreferences()
        surface.show(anchor: anchor, style: style, onClose: { [weak self] in self?.closed() }) {
            LiveAgentUsageDashboard(model: self)
        }
    }

    func selectAvailableProvider() {
        if !providers.contains(provider), let first = providers.first { provider = first }
    }

    private func closed() {
        windowVisible = false
        syncWithPreferences()
    }

    func syncWithPreferences() {
        guard AppFeature.agentUsage.isAvailable else {
            deactivate()
            surface.close()
            return
        }
        let pin = Pin(rawValue: UserDefaults.standard.string(forKey: DefaultsKey.agentUsagePin) ?? "") ?? .off
        providers = NotchAgentSupport.usageProviders()
        let pinned = pin.providers.filter(providers.contains)
        let claude = (visible: windowVisible && providers.contains(.claude), pinned: pinned.contains(.claude))
        if claudeQuotas != claude {
            claudeQuotas = claude
            AgentUsageService.shared.dashboardVisibilityChanged(claude.visible, pinned: claude.pinned)
        }
        CodexProfileLimitsService.shared.dashboardVisibilityChanged(windowVisible && providers.contains(.codex))
        syncMenuItem(with: pinned)
        if !windowVisible || providers.isEmpty { stopStatusChecks() }
        if (windowVisible && !providers.isEmpty) || !pinned.isEmpty {
            refreshIfStale()
            if timer == nil {
                let timer = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
                    guard let self else { return }
                    self.refreshIfStale()
                    self.updateMenuItem(providers: self.pinnedProviders)
                }
                timer.tolerance = 10
                RunLoop.main.add(timer, forMode: .common)
                self.timer = timer
            }
        } else {
            timer?.invalidate()
            timer = nil
        }
    }

    func refresh(_ provider: AgentProvider, profileID: String?) {
        guard AppFeature.agentUsage.isAvailable, providers.contains(provider) else { return }
        switch provider {
        case .codex:
            if let profileID {
                CodexProfileLimitsService.shared.refresh(id: profileID, force: true)
            } else {
                let service = AgentCodexResetService.shared
                service.refresh(searchingShell: service.failure == .missing)
            }
        case .claude:
            AgentUsageService.shared.checkClaudeAccount()
        case .opencode, .copilot, .cursor, .gemini:
            break
        }
        refreshStatus(force: true)
    }

    private func refreshIfStale() {
        let codexVisible = windowVisible && providers.contains(.codex)
        if (codexVisible || pinnedProviders.contains(.codex)), !AgentUsageService.screenIsAway {
            AgentCodexResetService.shared.refreshIfStale(idle: !codexVisible)
        }
        if windowVisible { refreshStatus() }
    }

    private func stopStatusChecks() {
        guard let statusJob else { return }
        statusJob.cancel()
        self.statusJob = nil
        statusAttempted = .distantPast
    }

    private func refreshStatus(force: Bool = false) {
        guard windowVisible, UserDefaults.standard.bool(forKey: DefaultsKey.agentUsageCheckStatus) else {
            stopStatusChecks()
            status = [:]
            statusAttempted = .distantPast
            return
        }
        let wanted = Set(providers.filter { AgentProviderStatus.page(for: $0) != nil })
        if statusProviders != wanted {
            stopStatusChecks()
            statusProviders = wanted
            status = status.filter { wanted.contains($0.key) }
            statusAttempted = .distantPast
        }
        guard !wanted.isEmpty, statusJob == nil,
              force || Date().timeIntervalSince(statusAttempted) >= 300 else { return }
        statusAttempted = Date()
        statusJob = Task { @MainActor [weak self] in
            let results = await withTaskGroup(of: (AgentProvider, AgentProviderStatus?).self) { group in
                for provider in wanted { group.addTask { (provider, await AgentProviderStatus.read(provider)) } }
                var readings: [AgentProvider: AgentProviderStatus] = [:]
                for await (provider, reading) in group { readings[provider] = reading }
                return readings
            }
            guard !Task.isCancelled, let self else { return }
            self.statusJob = nil
            // Preserve the last successful status and show when it was checked.
            self.status.merge(results) { _, new in new }
        }
    }

    private func syncMenuItem(with pinnedProviders: [AgentProvider]) {
        self.pinnedProviders = pinnedProviders
        if pinnedProviders.isEmpty {
            removeMenuItem()
            return
        }
        if item == nil {
            let created = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            created.autosaveName = "BentoAIUsage"
            created.button?.target = self
            created.button?.action = #selector(openFromMenu)
            created.button?.imagePosition = .imageOnly
            item = created
            quotaSubscription = AgentUsageService.shared.$snapshot
                .combineLatest(AgentCodexResetService.shared.$overview)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] snapshot, codex in
                    guard let self else { return }
                    self.updateMenuItem(providers: self.pinnedProviders, snapshot: snapshot, codex: codex)
                }
        }
        updateMenuItem(providers: pinnedProviders)
    }

    private func updateMenuItem(providers: [AgentProvider], snapshot: AgentUsageSnapshot? = nil,
                                codex: AgentCodexAccountOverview? = nil) {
        guard let button = item?.button else { return }
        let snapshot = snapshot ?? AgentUsageService.shared.snapshot
        let codex = codex ?? AgentCodexResetService.shared.overview
        let now = Date()
        let display = NotchAgentSupport.limitDisplay()
        let readouts = providers.map { provider -> (provider: AgentProvider, label: String, tooltip: String) in
            let account = provider == .codex ? codex?.limits : nil
            let newest = [snapshot.limits[provider], account].compactMap { $0 }.max { $0.observedAt < $1.observedAt }
            let limit = NotchAgentSupport.focusedLimit(newest?.unexpired(at: now), focus: NotchAgentSupport.limitFocus(), now: now)
            let value = limit.map { AgentFormat.percent(display == .remaining ? $0.remainingFraction : $0.usedFraction) } ?? "—"
            let suffix = display == .remaining ? "remaining" : "used"
            let tooltip = limit == nil ? "\(provider.displayName) quota unavailable" : "\(provider.displayName) \(value) \(suffix)"
            return (provider, value, tooltip)
        }
        // Bento: aiusage — each reading behind its provider's mark, so two
        // percentages are never ambiguous.
        let key = readouts.map { "\($0.provider.rawValue)\($0.label)" }.joined(separator: "|")
        if menuReadoutKey != key {
            menuReadoutKey = key
            button.title = ""
            button.image = AgentMenuBarReadout.image(readouts.map { ($0.provider, $0.label) })
        }
        button.toolTip = readouts.map(\.tooltip).joined(separator: "\n")
        button.setAccessibilityLabel("AI Usage, " + readouts.map(\.tooltip).joined(separator: ", "))
    }

    private func deactivate() {
        windowVisible = false
        claudeQuotas = (false, false)
        AgentUsageService.shared.dashboardVisibilityChanged(false, pinned: false)
        CodexProfileLimitsService.shared.dashboardVisibilityChanged(false)
        pinnedProviders = []
        removeMenuItem()
        timer?.invalidate()
        timer = nil
        stopStatusChecks()
        statusAttempted = .distantPast
        status = [:]
        providers = []
    }

    private func removeMenuItem() {
        quotaSubscription = nil
        menuReadoutKey = ""
        if let item { NSStatusBar.system.removeStatusItem(item) }
        item = nil
    }

    @objc private func openFromMenu() {
        guard let button = item?.button else { return show() }
        guard AppFeature.agentUsage.isAvailable else { return }
        windowVisible = true
        syncWithPreferences()
        surface.toggle(anchor: button, onClose: { [weak self] in self?.closed() }) { LiveAgentUsageDashboard(model: self) }
    }
}
