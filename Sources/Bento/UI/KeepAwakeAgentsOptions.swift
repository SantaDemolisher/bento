// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import SwiftUI

/// What the agent rule needs said and set, under the condition tiles.
struct KeepAwakeAgentsOptions: View {
    @ObservedObject private var awake = KeepAwakeManager.shared
    @ObservedObject private var usage = AgentUsageService.shared
    @AppStorage(DefaultsKey.keepAwakeAgentsGrace) private var grace = 5
    @AppStorage(DefaultsKey.keepAwakePauseWhenLocked) private var pausesWhenLocked = false
    var compact = false

    var body: some View {
        let strings = FeatureStrings.keepAwakeAutomation
        VStack(alignment: .leading, spacing: compact ? 6 : 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(strings.agentsGrace)
                    .font(.system(size: compact ? 10 : 12, weight: .medium))
                Spacer()
                Picker(strings.agentsGrace, selection: Binding(get: { KeepAwakeAgents.sanitizedGrace(grace) },
                                                               set: { grace = $0 })) {
                    ForEach(KeepAwakeAgents.graceChoices, id: \.self) { Text("\($0) min").tag($0) }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .controlSize(compact ? .small : .regular)
                .fixedSize()
            }
            if KeepAwakeAgents.tracked().isEmpty {
                note("Claude and Codex are both off in the AI settings, so there is nothing to follow.")
            } else if usage.snapshot.loaded, awake.workingAgents.isEmpty,
                      usage.snapshot.seen.isDisjoint(with: KeepAwakeAgents.agents) {
                note("No Claude or Codex sessions on this Mac yet.")
            }
            if PowerSampler.hasInternalBattery {
                note(awake.clamshellPreferred ? strings.agentsLid : strings.agentsLidOff)
                if !awake.clamshellPreferred {
                    Button("Allow Closed Lid…") { awake.clamshellPreferred = true }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    if awake.clamshellSetupFailed { note(L10n.s.sudoersFailed, color: .red) }
                } else if pausesWhenLocked {
                    note("Pause while the Mac is locked is on, so this stops when closing the lid locks the Mac.")
                }
            }
            if !compact { note(strings.agentsLimits) }
        }
    }

    private func note(_ text: String, color: Color = .secondary) -> some View {
        Text(text)
            .font(compact ? .system(size: 9.5) : .caption)
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
    }
}
