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
    @State private var showAllNetworks = false
    @State private var joiningOther = false
    @State private var otherName = ""
    @FocusState private var formFocused: Bool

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
            } else {
                MacSettingsLink(title: "Wi-Fi Settings…", page: .wifi)
            }
        }
        .onAppear { if interactive { wifi.begin() } }
        .onDisappear {
            if interactive { wifi.end() }
            diagnostics.reset()
            if !settingsMode {
                PanelInteractionState.shared.joiningWiFi = false
                PanelInteractionState.shared.cancelInlineForm = nil
            }
        }
        .onChange(of: wifi.link?.networkID) { _, _ in diagnostics.reset() }
        // Copying the password from another app, or answering macOS's prompt, keeps the panel open.
        .onChange(of: wifi.changing || showsForm, initial: true) { _, joining in
            if !settingsMode { PanelInteractionState.shared.joiningWiFi = joining }
        }
        .onChange(of: showsForm, initial: true) { _, shown in
            guard !settingsMode else { return }
            PanelInteractionState.shared.cancelInlineForm = shown ? { networkToJoin = nil; joiningOther = false } : nil
        }
    }

    private var showsForm: Bool { wifi.link?.powered == true && (networkToJoin != nil || joiningOther) }

    private var connectionCard: some View {
        let state = WiFiSignalSupport.state(powered: wifi.link?.powered ?? false, rssi: wifi.link?.signal?.rssi)
        let symbol = WiFiSignalSupport.symbol(for: state)
        let connected = wifi.link?.powered == true && wifi.link?.signal != nil
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                // Bento: final — the hero chip fills with the area's blue
                // while joined, its arcs showing the signal.
                PanelIconChip(symbol: symbol.name, tint: PanelSectionID.wifi.accent, size: 34,
                              filled: connected, variableValue: symbol.value)
                VStack(alignment: .leading, spacing: 2) {
                    Text(connectionTitle).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                        .contentTransition(.opacity)
                    Text(connectionDetail).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                if wifi.changing { ProgressView().controlSize(.small) }
                Toggle("Wi-Fi", isOn: Binding(get: { wifi.link?.powered ?? false }, set: wifi.setPower))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
                    .tint(PanelSectionID.wifi.accent)
                    .disabled(wifi.link?.interface == nil || wifi.radioBusy)
            }
            if let error = wifi.actionError {
                Label(error, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
            }
        }
        .panelHeroCard(tint: PanelSectionID.wifi.accent, active: connected)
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
        // Bento: final — what the link is like, not its hardware address.
        if link.ssid != nil, let signal = link.signal {
            let quality = WiFiSignalSupport.quality(bars: WiFiSignalSupport.bars(rssi: signal.rssi))
            let band = link.channel?.components(separatedBy: " · ").last
            return [quality + " signal", band, link.rate.map { "\($0) Mbps" }].compactMap { $0 }.joined(separator: " · ")
        }
        if let bssid = link.bssid { return bssid }
        if !link.powered { return link.interface == nil ? "No wireless interface found" : "Wireless radio disabled" }
        if link.signal == nil { return link.addresses.isEmpty ? "No active link detected" : "Network has an IP address" }
        return wifi.canSeeNames ? "Network name unavailable" : "Network name requires Location access"
    }

    private func linkCard(_ link: WiFiLink) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            if let signal = link.signal {
                HStack(spacing: 0) {
                    reading("RSSI", value: "\(signal.rssi)", unit: "dBm", tint: PanelSectionID.wifi.accent)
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
                .foregroundStyle(PanelSectionID.wifi.accent)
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

    /// Bento: final — the strongest few; the rest fold behind "Show all".
    private static let nearbyFolded = 7

    private var nearbyCard: some View {
        let networks = wifi.networks
        let shown = showAllNetworks ? networks : Array(networks.prefix(Self.nearbyFolded))
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                PanelCardCaption(title: "Nearby Networks", tint: PanelSectionID.wifi.accent,
                                 trailing: networks.isEmpty ? nil : "\(networks.count)")
                if wifi.scanning { ProgressView().controlSize(.mini) }
                if wifi.canSeeNames {
                    Button(action: wifi.scan) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Rescan nearby networks")
                    .help("Rescan nearby networks")
                    .disabled(wifi.radioBusy)
                }
            }
            hotspotRow
            Divider()
            if let networkToJoin {
                passwordForm(networkToJoin)
            } else if joiningOther {
                otherNetworkForm()
            } else {
                networkList(networks, shown: shown)
            }
            Divider()
            HStack {
                if wifi.canSeeNames {
                    Button("Other Network…") {
                        otherName = ""
                        password = ""
                        joiningOther = true
                    }
                    .buttonStyle(.link)
                    .font(.system(size: 11))
                    .disabled(wifi.radioBusy || joiningOther || networkToJoin != nil)
                    .help("Join a network that hides its name")
                }
                Spacer()
                MacSettingsLink(title: "Wi-Fi Settings…", page: .wifi,
                                help: "Disconnect, forget a network or join a company or school network")
            }
        }
        .controlSize(.small)
        .panelCard()
    }

    @ViewBuilder
    private func networkList(_ networks: [WiFiNearbyNetwork], shown: [WiFiNearbyNetwork]) -> some View {
        if !wifi.canSeeNames {
            Text("Allow Location access to see network names and join nearby Wi-Fi.")
                .font(.system(size: 11)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Location Settings…") {
                openSettings("settings.PrivacySecurity.extension?Privacy_LocationServices")
            }
        } else if let error = wifi.scanError {
            Text(error).font(.caption).foregroundStyle(.orange)
        } else if networks.isEmpty {
            Text(wifi.scanning ? "Looking for networks…" : "No nearby networks found")
                .font(.system(size: 11)).foregroundStyle(.secondary)
        }
        VStack(spacing: 0) {
            ForEach(shown) { network in networkRow(network) }
        }
        .animation(.easeOut(duration: 0.2), value: showAllNetworks)
        if networks.count > Self.nearbyFolded {
            Button {
                showAllNetworks.toggle()
            } label: {
                HStack(spacing: 4) {
                    Text(showAllNetworks ? "Show fewer" : "Show all \(networks.count)")
                    Image(systemName: showAllNetworks ? "chevron.up" : "chevron.down")
                        .font(.system(size: 8.5, weight: .bold))
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(PanelSectionID.wifi.accent)
                .frame(maxWidth: .infinity)
                .frame(height: 22)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(showAllNetworks ? "Show fewer networks" : "Show all \(networks.count) networks")
        }
    }

    /// Only macOS can find an iPhone or iPad whose hotspot is idle and turn it
    /// on, so this opens Wi-Fi Settings, which lists those devices.
    private var hotspotRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "personalhotspot")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(PanelSectionID.wifi.accent)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text("Personal Hotspot").font(.system(size: 11, weight: .medium))
                Text("Opens Wi-Fi Settings")
                    .font(.system(size: 10)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 5)
            Button("Choose…", action: MacSettingsPage.wifi.open)
                .accessibilityLabel("Choose a Personal Hotspot in Wi-Fi Settings")
        }
        .frame(minHeight: 28)
    }

    private func networkRow(_ network: WiFiNearbyNetwork) -> some View {
        let bars = WiFiSignalSupport.bars(rssi: network.rssi)
        let current = network.id == wifi.link?.connectedNetworkID
        return HStack(spacing: 8) {
            Image(systemName: network.isHotspot ? "personalhotspot" : "wifi", variableValue: Double(bars) / 3)
                .accessibilityLabel(network.isHotspot ? "Personal Hotspot" : "Wi-Fi")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(current ? AnyShapeStyle(PanelSectionID.wifi.accent) : AnyShapeStyle(.secondary))
                .frame(width: 16)
            Text(network.name).lineLimit(1)
                .fontWeight(current ? .semibold : .regular)
            if network.security != .open {
                Image(systemName: "lock.fill")
                    .font(.system(size: 8))
                    .foregroundStyle(.tertiary)
                    .accessibilityLabel("Secured")
            }
            Spacer(minLength: 5)
            Text("\(network.rssi) dBm").monospacedDigit().foregroundStyle(.tertiary)
            if current {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(PanelSectionID.wifi.accent)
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
                    case .system: MacSettingsPage.wifi.open()
                    }
                }
                .disabled(wifi.radioBusy)
                .accessibilityLabel("Join \(network.name)")
            }
        }
        .font(.system(size: 11))
        .frame(minHeight: 24)
    }

    private func requestPassword(for network: WiFiNearbyNetwork) {
        password = ""
        networkToJoin = network
    }

    private func passwordForm(_ network: WiFiNearbyNetwork) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Join \(network.name)").font(.system(size: 12, weight: .semibold)).lineLimit(1)
            SecureField("Wi-Fi password", text: $password).focused($formFocused)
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
                .disabled(password.isEmpty || wifi.radioBusy)
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding(.vertical, 4)
        .onAppear { formFocused = true }
        .onDisappear { password = "" }
    }

    private func otherNetworkForm() -> some View {
        let name = otherName.trimmingCharacters(in: .whitespacesAndNewlines)
        return VStack(alignment: .leading, spacing: 8) {
            Text("Join Other Network").font(.system(size: 12, weight: .semibold))
            TextField("Network name", text: $otherName).focused($formFocused)
            SecureField("Password, if it has one", text: $password)
            HStack {
                Spacer()
                Button("Cancel") { joiningOther = false }
                    .keyboardShortcut(.cancelAction)
                Button("Join") {
                    wifi.joinOther(name: name, password: password)
                    joiningOther = false
                }
                .keyboardShortcut(.defaultAction)
                .disabled(name.isEmpty || wifi.radioBusy)
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding(.vertical, 4)
        .onAppear { formFocused = true }
        .onDisappear { password = "" }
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
