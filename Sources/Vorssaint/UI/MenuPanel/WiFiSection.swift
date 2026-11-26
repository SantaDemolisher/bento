// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import Charts
import SwiftUI

struct WiFiSection: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var wifi: WiFiPanelService
    private let interactive: Bool
    private let settingsMode: Bool
    @StateObject private var diagnostics: WiFiDiagnostics
    @State private var showDiagnostics: Bool
    @State private var networkToJoin: WiFiNearbyNetwork?
    @State private var password = ""

    let collapsible: Bool

    init(collapsible: Bool = true, settingsMode: Bool = false,
         wifi: WiFiPanelService = .shared, interactive: Bool = true,
         diagnostics: WiFiDiagnostics? = nil, showDiagnostics: Bool = false) {
        self.collapsible = collapsible
        self.settingsMode = settingsMode
        self.wifi = wifi
        self.interactive = interactive
        _diagnostics = StateObject(wrappedValue: diagnostics ?? WiFiDiagnostics())
        _showDiagnostics = State(initialValue: showDiagnostics)
    }

    var body: some View {
        if settingsMode {
            controls
        } else {
            PanelSection(.wifi, title: PanelSectionID.wifi.title(l10n.s), collapsible: collapsible) { controls }
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 12) {
            connectionCard
            if let link = wifi.link, link.powered {
                if link.signal != nil || link.channel != nil || !link.addresses.isEmpty { linkCard(link) }
                nearbyCard
                toolsCard(link)
            }
        }
        .onAppear { if interactive { wifi.begin() } }
        .onDisappear {
            if interactive { wifi.end() }
            diagnostics.reset()
        }
        .onChange(of: wifi.link?.networkID) { _, _ in diagnostics.reset() }
        .popover(item: $networkToJoin, arrowEdge: .trailing) { network in
            passwordForm(network)
        }
    }

    private var connectionCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: wifi.link?.powered == false ? "wifi.slash" : "wifi")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(wifi.link?.powered == true ? Color.accentColor : .secondary)
                    .frame(width: 30, height: 30)
                VStack(alignment: .leading, spacing: 3) {
                    Text(connectionTitle).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    Text(connectionDetail).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer()
                if wifi.changing { ProgressView().controlSize(.small) }
                Toggle("Wi-Fi", isOn: Binding(get: { wifi.link?.powered ?? false }, set: wifi.setPower))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
                    .disabled(wifi.link?.interface == nil || wifi.changing || wifi.scanning)
            }
            if let error = wifi.actionError {
                Label(error, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
            }
        }
        .panelCard()
    }

    private var connectionTitle: String {
        guard let link = wifi.link else { return "Checking Wi-Fi…" }
        guard link.interface != nil else { return "Wi-Fi unavailable" }
        guard link.powered else { return "Wi-Fi is off" }
        if let name = link.ssid { return name }
        if link.signal != nil { return "Connected via Wi-Fi" }
        return "Wi-Fi is on"
    }

    private var connectionDetail: String {
        guard let link = wifi.link else { return "Reading the wireless interface" }
        if let bssid = link.bssid { return bssid }
        if !link.powered { return link.interface == nil ? "No wireless interface found" : "Wireless radio disabled" }
        if link.signal == nil { return link.addresses.isEmpty ? "No active link detected" : "Network has an IP address" }
        return wifi.canSeeNames ? "Network name unavailable" : "Network name requires Location access"
    }

    private func linkCard(_ link: WiFiLink) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            if let signal = link.signal {
                HStack(spacing: 0) {
                    reading("RSSI", value: "\(signal.rssi)", unit: "dBm", tint: .accentColor)
                    reading("Noise", value: "\(signal.noise)", unit: "dBm", tint: .secondary)
                    reading("SNR", value: "\(signal.snr)", unit: "dB", tint: .green)
                }
                if wifi.history.count > 1 { signalChart }
                Divider()
            }
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 5) {
                detail("Channel", link.channel)
                detail("PHY", link.phy)
                detail("Tx rate", link.rate.map { "\($0) Mbps" })
                addressRow(NetworkAddressDisplay.lines(link.addresses)) // Bento: livefix
                detail("Router", link.router)
                detail("DNS", link.dns.isEmpty ? nil : link.dns.joined(separator: ", "))
            }
        }
        .panelCard()
    }

    private var signalChart: some View {
        let first = 60 - wifi.history.count
        return Chart(Array(wifi.history.enumerated()), id: \.offset) { index, sample in
            LineMark(x: .value("Sample", first + index), y: .value("dBm", sample.rssi), series: .value("Reading", "RSSI"))
                .foregroundStyle(Color.accentColor)
            LineMark(x: .value("Sample", first + index), y: .value("dBm", sample.noise), series: .value("Reading", "Noise"))
                .foregroundStyle(Color.secondary.opacity(0.65))
            LineMark(x: .value("Sample", first + index), y: .value("dB", sample.snr), series: .value("Reading", "SNR"))
                .foregroundStyle(Color.green)
        }
        .chartXScale(domain: 0...59)
        .chartYScale(domain: -110...65)
        .chartXAxis(.hidden)
        .chartYAxis {
            AxisMarks(values: [-100, -50, 0, 50]) { _ in
                AxisGridLine()
                AxisValueLabel()
            }
        }
        .frame(height: 70)
        .accessibilityLabel("Recent Wi-Fi signal, noise and signal-to-noise ratio")
    }

    private func reading(_ title: String, value: String, unit: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 10, weight: .semibold)).foregroundStyle(tint)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value).font(.system(size: 17, weight: .semibold, design: .rounded)).monospacedDigit()
                Text(unit).font(.system(size: 10)).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func detail(_ label: String, _ value: String?) -> some View {
        if let value {
            GridRow(alignment: .firstTextBaseline) {
                Text(label).foregroundStyle(.secondary)
                Text(value).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            .font(.system(size: 11))
        }
    }

    /// Bento: livefix — IPv4 first, one compact IPv6, each on one line.
    @ViewBuilder
    private func addressRow(_ lines: [String]) -> some View {
        if !lines.isEmpty {
            GridRow(alignment: .firstTextBaseline) {
                Text("IP").foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(lines, id: \.self) { line in
                        Text(line)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(line.contains(":") ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                            .help(line)
                    }
                }
                .monospacedDigit()
                .textSelection(.enabled)
            }
            .font(.system(size: 11))
        }
    }

    private var nearbyCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Nearby Networks").font(.system(size: 12, weight: .semibold))
                Spacer()
                if wifi.scanning { ProgressView().controlSize(.small) }
                if wifi.canSeeNames {
                    Button(action: wifi.scan) { Image(systemName: "arrow.clockwise") }
                        .accessibilityLabel("Rescan nearby networks")
                        .help("Rescan nearby networks")
                        .disabled(wifi.scanning || wifi.changing)
                }
            }
            if !wifi.canSeeNames {
                Text("Allow Location access to see network names and join nearby Wi-Fi.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Location Settings…") {
                    openSettings("settings.PrivacySecurity.extension?Privacy_LocationServices")
                }
            } else if let error = wifi.scanError {
                Text(error).font(.caption).foregroundStyle(.orange)
            } else if wifi.networks.isEmpty {
                Text(wifi.scanning ? "Looking for networks…" : "No nearby networks found")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            ForEach(wifi.networks) { network in networkRow(network) }
        }
        .controlSize(.small)
        .panelCard()
    }

    private func networkRow(_ network: WiFiNearbyNetwork) -> some View {
        HStack(spacing: 7) {
            Image(systemName: network.security == .open ? "wifi" : "lock")
                .foregroundStyle(.secondary)
                .frame(width: 15)
            Text(network.name).lineLimit(1)
            Spacer(minLength: 5)
            Text("\(network.rssi) dBm").monospacedDigit().foregroundStyle(.secondary)
            if network.name == wifi.link?.ssid {
                Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                    .accessibilityLabel("Connected")
            } else {
                Button(network.security == .system ? "Settings…" : "Join") {
                    switch network.security {
                    case .open: wifi.join(network)
                    case .personal:
                        if network.remembered {
                            wifi.join(network) { requestPassword(for: network) }
                        } else {
                            requestPassword(for: network)
                        }
                    case .system: openSettings("wifi-settings-extension")
                    }
                }
                .disabled(wifi.changing || wifi.scanning)
                .accessibilityLabel("Join \(network.name)")
            }
        }
        .font(.system(size: 11))
        .padding(.vertical, 2)
    }

    private func requestPassword(for network: WiFiNearbyNetwork) {
        password = ""
        networkToJoin = network
    }

    func passwordForm(_ network: WiFiNearbyNetwork) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Join \(network.name)").font(.headline)
            SecureField("Wi-Fi password", text: $password)
            HStack {
                Spacer()
                Button("Cancel") { networkToJoin = nil; password = "" }
                    .keyboardShortcut(.cancelAction)
                Button("Join") {
                    wifi.join(network, password: password)
                    networkToJoin = nil
                    password = ""
                }
                .keyboardShortcut(.defaultAction)
                .disabled(password.isEmpty)
            }
        }
        .onDisappear { password = "" }
        .padding(14)
        .frame(width: 250)
    }

    private func toolsCard(_ link: WiFiLink) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            PanelSpeedTest { EmptyView() }
            Divider()
            DisclosureGroup("Connection Diagnostics", isExpanded: $showDiagnostics) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Check your router, DNS, internet and network sign-in. Internet checks use the Mac’s active route.")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(diagnostics.checks) { check in
                        HStack {
                            Image(systemName: check.passed == true ? "checkmark.circle"
                                  : check.passed == false ? "exclamationmark.circle" : "minus.circle")
                                .foregroundStyle(check.passed == true ? Color.green : .secondary)
                            Text(check.id)
                            Spacer()
                            Text(check.result).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .font(.system(size: 11))
                        .accessibilityElement(children: .combine)
                    }
                    Button(diagnostics.running ? "Checking…" : "Run diagnostics") { diagnostics.run(link: link) }
                        .controlSize(.small).disabled(diagnostics.running)
                        .padding(.top, 2)
                }
                .padding(.top, 6)
            }
            .font(.system(size: 11, weight: .medium))
        }
        .panelCard()
    }

    private func openSettings(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple." + pane) {
            NSWorkspace.shared.open(url)
        }
    }
}
