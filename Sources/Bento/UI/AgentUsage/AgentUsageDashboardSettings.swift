// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

struct AgentUsageDashboardSettings: View {
    @AppStorage(DefaultsKey.agentUsagePin) private var pin = AgentUsageDashboard.Pin.off.rawValue
    @AppStorage(DefaultsKey.agentUsageCheckStatus) private var checkStatus = true
    @AppStorage(DefaultsKey.notchAgentsLimitFocus) private var focus = NotchAgentLimitFocus.mostUsed.rawValue
    @AppStorage(DefaultsKey.notchAgentsPriceUpdates) private var updatePrices = true
    @AppStorage(DefaultsKey.notchAgentsLimitDisplay) private var display = NotchAgentLimitDisplay.remaining.rawValue
    @AppStorage(DefaultsKey.notchAgentsCodex) private var codex = true
    @AppStorage(DefaultsKey.notchAgentsClaude) private var claude = true
    @AppStorage(DefaultsKey.notchAgentsClaudeProfile) private var claudeProfile = ""
    @AppStorage(DefaultsKey.notchAgentsOpenCode) private var openCode = true
    @AppStorage(DefaultsKey.notchAgentsCopilot) private var copilot = true
    @AppStorage(DefaultsKey.notchAgentsCursor) private var cursor = true

    var body: some View {
        Form {
            Section("AI Usage") {
                Button("Show Dashboard…") { AgentUsageDashboard.shared.show() }
                BentoSurfaceStylePicker(key: DefaultsKey.agentUsageOpenAs)
                Picker("Pin Quotas to the Menu Bar", selection: $pin) {
                    ForEach(AgentUsageDashboard.Pin.allCases) { Text($0.title).tag($0.rawValue) }
                }
                .onChange(of: pin) { _, _ in AgentUsageDashboard.shared.syncWithPreferences() }
                Picker("Show Quotas As", selection: $display) {
                    Text("Remaining").tag(NotchAgentLimitDisplay.remaining.rawValue)
                    Text("Used").tag(NotchAgentLimitDisplay.used.rawValue)
                }
                .onChange(of: display) { _, _ in syncSurfaces() }
                if pin != AgentUsageDashboard.Pin.off.rawValue {
                    Picker("Pinned Quota Window", selection: $focus) {
                        Text("Closest to Limit").tag(NotchAgentLimitFocus.mostUsed.rawValue)
                        Text("Session").tag(NotchAgentLimitFocus.session.rawValue)
                        Text("Weekly").tag(NotchAgentLimitFocus.weekly.rawValue)
                    }
                    .onChange(of: focus) { _, _ in syncSurfaces() }
                }
                Toggle("Keep model prices up to date", isOn: $updatePrices)
                    .onChange(of: updatePrices) { _, _ in AgentUsageService.shared.syncWithPreferences() }
                Toggle("Check public provider status", isOn: $checkStatus)
                    .onChange(of: checkStatus) { _, _ in AgentUsageDashboard.shared.syncWithPreferences() }
            }
            Section("Providers") {
                Toggle("Codex", isOn: $codex)
                Toggle("Claude", isOn: $claude)
                Toggle("OpenCode", isOn: $openCode)
                Toggle("GitHub Copilot", isOn: $copilot)
                Toggle("Cursor", isOn: $cursor)
                Text("These choices also apply to the Dynamic Island’s Agents page.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if codex {
                Section("Codex Accounts") { CodexAccountsSettings(standalone: true) }
            }
            if claude {
                Section("Claude Account") { ClaudeAccountSettings() }
            }
        }
        .formStyle(.grouped)
        .onChange(of: [codex, claude, openCode, copilot, cursor]) { _, _ in syncSurfaces() }
        .onChange(of: claudeProfile) { _, _ in syncSurfaces() }
    }

    private func syncSurfaces() {
        FeatureRuntime.shared.sync([.notch, .agentUsage])
    }
}
