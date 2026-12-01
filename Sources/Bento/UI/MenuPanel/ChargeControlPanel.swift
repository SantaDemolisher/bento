// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import SwiftUI

struct ChargeControlPanel: View {
    @ObservedObject private var service = PowerControlService.shared
    @State private var showSetup = false
    @State private var confirmCalibration = false

    var body: some View {
        ChargeControlCard(
            status: ChargeControlStatus(service),
            limit: Binding(get: { service.effectiveLimit }, set: { value in service.update { $0.limit = value } }),
            openSetup: { showSetup = true },
            setLowPower: { service.setLowPowerMode($0) },
            run: { action in
                if action == .calibrate { confirmCalibration = true }
                else { service.perform(action) }
            }, resume: service.resumeChargeLimit, openSettings: openPowerSettings
        )
        .panelCard()
        .onAppear { service.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: .menuPanelWillShow)) { _ in service.refresh() }
        .sheet(isPresented: $showSetup) {
            ChargeHelperSetup(access: service.access, authorize: service.authorize)
        }
        .confirmationDialog("Calibrate the battery?", isPresented: $confirmCalibration, titleVisibility: .visible) {
            Button("Start calibration") { service.perform(.calibrate) }
        } message: {
            Text("Bento charges to 100%, runs the battery down, then recharges it. Keep the adapter attached. The cycle can take several hours.")
        }
    }

    private func openPowerSettings() {
        SettingsRouter.shared.request(FeatureSettingsDestination(.monitor, sectionAnchor: .charging),
                                      targetFeature: .monitorPower)
        (NSApp.delegate as? AppDelegate)?.openSettingsWindow()
    }
}

struct ChargeControlStatus {
    var access: PowerControlService.Access = .setup
    var verifiedHelper = false
    var enabled = false
    var state: ChargeEngineState = .exit
    var conflict: ExternalSMCController?
    var failure: PowerControlFailure?
    var backend: ChargeBackend?
    var adapter = false
    var batteryPower = BatteryPowerSupport.State.unavailable
    var batteryFull = false
    var percent: Int?
    var canDischarge = false
    var hasMagSafeLED = false
    var hasOverride = false
    var calibration: PowerControlService.Calibration?
    var lowPowerMode = false
    var lowPowerModeFailed = false

    init() {}

    init(_ service: PowerControlService) {
        access = service.access
        verifiedHelper = service.verifiedHelper
        enabled = service.enabled
        state = service.state
        conflict = service.conflict
        failure = service.failure
        backend = service.capabilities.backend
        adapter = service.battery?.adapterPresent == true
        batteryPower = service.batteryPower
        batteryFull = service.battery?.isFull == true
        percent = service.percent
        canDischarge = service.capabilities.canDischarge
        hasMagSafeLED = service.capabilities.magSafeLED
        hasOverride = service.hasOverride
        calibration = service.calibration
        lowPowerMode = service.lowPowerMode
        lowPowerModeFailed = service.lowPowerModeFailed
    }

    var canSetLowPowerMode: Bool { access == .ready && verifiedHelper }
    var canAct: Bool { enabled && canSetLowPowerMode && adapter && backend != nil && conflict == nil && calibration == nil }

    var subtitle: String {
        if let conflict { return "Bento waits while \(conflict.rawValue) or its helper is running." }
        if let failure {
            switch failure {
            case .overridden: return "Charge control stopped after repeated hardware overrides."
            case .restoreFailed: return "The helper is still restoring system charging."
            case .busy: return "Another session is using the helper or adapter control."
            case .telemetry: return "Waiting for reliable battery or adapter readings."
            case .conflict: return "Another charge controller is active."
            case .unsupported: return "This battery controller does not support the requested action."
            case .invalidRequest, .writeFailed:
                if access == .setup { return "Bento couldn’t start its helper. Try setting it up again." }
                if access == .update { return "Bento couldn’t update its helper. Try again." }
                return "Bento couldn’t apply the setting. Try again from Power Settings."
            }
        }
        if access == .setup { return "Battery readings are available. Set up the helper to control charging." }
        if access == .approval { return "Allow the Bento helper in Login Items & Extensions." }
        if access == .update { return "Update the shared Bento helper to enable charging features." }
        if !verifiedHelper { return "Connecting to the Bento helper…" }
        if !enabled { return "macOS is managing charging." }
        if state == .heatProtect {
            if backend == .native, let percent, percent < 80 {
                return "Heat protection set the macOS limit to 80%. Charging can continue below it."
            }
            return state.label
        }
        if state == .calibration, let calibration,
           calibration.phase == .holdingAtFull || calibration.phase == .waitingAtLow
            || calibration.phase == .returningToLimit {
            return calibration.phase.label
        }
        return BatteryPowerSupport.chargeControlLabel(power: batteryPower, policy: state,
                                                      full: batteryFull, calibration: calibration?.phase)
    }
}

struct ChargeControlCard: View {
    var status: ChargeControlStatus
    @Binding var limit: Int
    let openSetup: () -> Void
    let setLowPower: (Bool) -> Void
    let run: (ScheduledActionKind) -> Void
    let resume: () -> Void
    let openSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                PanelIconChip(symbol: "battery.75percent", tint: PanelSectionID.power.accent, size: 24,
                              filled: status.canAct) // Bento: final
                VStack(alignment: .leading, spacing: 3) {
                    Text("Charge control").font(.system(size: 12, weight: .semibold))
                    Text(status.subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(status.conflict != nil || status.failure != nil ? Color.orange : Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Button(action: openSettings) {
                    Image(systemName: "gearshape")
                        .font(.system(size: 12))
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Power Settings")
                .accessibilityLabel("Power Settings")
            }

            if status.access != .ready {
                Button(status.access == .setup ? "Set Up Helper…" : (status.access == .approval ? "Approve Helper…" : "Update Helper…"),
                       action: openSetup)
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)
                    .tint(PanelSectionID.power.accent)
            } else if status.enabled {
                chargeActions
            } else {
                Button("Configure Charge Limit…", action: openSettings)
                    .buttonStyle(.link)
                    .controlSize(.small)
            }

            Divider()
            // Bento: polish — label left, switch at the trailing edge at the
            // panel's small size, like every other switch in the panel.
            HStack {
                Label("Low Power Mode", systemImage: "leaf")
                    .font(.system(size: 11))
                Spacer(minLength: 8)
                Toggle("Low Power Mode", isOn: Binding(get: { status.lowPowerMode }, set: setLowPower))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }
            .disabled(!status.canSetLowPowerMode)
            .help("Change the mode for the current power source")
            if status.lowPowerModeFailed {
                Text("Bento couldn’t change Low Power Mode.").font(.caption).foregroundStyle(.secondary)
            }
            MacSettingsLink(title: "Battery Settings…", page: .battery,
                            help: "Change Low Power Mode and other energy modes in macOS")
        }
    }

    private var chargeActions: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Charge limit")
                Spacer()
                Text("\(limit)%").monospacedDigit().fontWeight(.semibold)
                    .foregroundStyle(PanelVibrance.fill(PanelVibrance.batteryColors(percent: 100, charging: false)))
                    .contentTransition(.numericText())
                    .animation(.snappy, value: limit)
            }
            .font(.system(size: 11, weight: .medium))
            // Bento: pin — the charge now against the limit it stops at.
            if let percent = status.percent {
                PanelLevelBar(fraction: Double(percent) / 100,
                              colors: PanelVibrance.batteryColors(percent: percent, charging: false),
                              height: 4, marker: Double(limit) / 100)
                    .padding(.vertical, 2)
            }
            let limitRange = ChargeLimitRange.range(for: status.backend)
            Slider(value: Binding(get: { Double(limit) }, set: { limit = Int($0) }),
                   in: Double(limitRange.lowerBound)...Double(limitRange.upperBound), step: 1) {
                Text("Charge limit")
            }
            .labelsHidden()
            .controlSize(.small)
            .tint(PanelSectionID.power.accent)
            .disabled(status.calibration != nil)

            if status.hasOverride || status.calibration != nil {
                Button(status.calibration != nil ? "Cancel Calibration" : "Resume Charge Limit", action: resume)
                    .controlSize(.small)
            } else {
                HStack(spacing: 7) {
                    action("Top Up", icon: "bolt", kind: .topUp)
                    action("Pause", icon: "pause", kind: .pauseCharging)
                    Menu {
                        Button("Discharge to \(limit)%") { run(.discharge) }
                            .disabled(!status.canDischarge || (status.percent ?? 0) <= limit)
                        Button("Calibrate Battery…") { run(.calibrate) }
                            .disabled(!status.canDischarge)
                    } label: { Image(systemName: "ellipsis").accessibilityLabel("More charge actions") }
                    .fixedSize()
                    .disabled(!status.canAct)
                }
                .controlSize(.small)
            }
        }
    }

    private func action(_ title: LocalizedStringKey, icon: String, kind: ScheduledActionKind) -> some View {
        Button { run(kind) } label: {
            Label(title, systemImage: icon)
        }
        .disabled(!status.canAct || (kind == .pauseCharging
            && !ChargeLimitRange.range(for: status.backend).contains(status.percent ?? -1)))
    }
}

struct ChargeHelperSetup: View {
    let access: PowerControlService.Access
    let authorize: () -> Void
    @Environment(\.dismiss) private var dismiss

    private var title: LocalizedStringKey {
        switch access {
        case .approval: return "Approve the Bento helper"
        case .update: return "Update the Bento helper"
        default: return "Set up charge control"
        }
    }

    private func approvalStep(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            SetupStepNumber(number: number, tint: PanelSectionID.power.accent, done: false)
            Text(text)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PanelIconChip(symbol: "lock.shield.fill", tint: PanelSectionID.power.accent, size: 44, filled: true)
            Text(title).font(.title2.weight(.semibold))
            Text("Bento uses a shared helper for charging, Low Power Mode, and fans. macOS may ask for an administrator password or approval in Login Items & Extensions.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            // Bento: final — approval is three plain steps.
            if access == .approval {
                VStack(alignment: .leading, spacing: 8) {
                    approvalStep(1, "Click Open System Settings below.")
                    approvalStep(2, "In Login Items & Extensions, turn on Bento under Allow in the Background.")
                    approvalStep(3, "Come back here: charge control turns on by itself.")
                }
            }
            Text("Battery readings and history work without setup.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(access == .approval ? "Open System Settings" : (access == .update ? "Update Helper" : "Set Up Helper")) {
                    dismiss()
                    authorize()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .tint(PanelSectionID.power.accent)
            }
        }
        .padding(24)
        .frame(width: 390)
        .fixedSize(horizontal: false, vertical: true)
    }
}
