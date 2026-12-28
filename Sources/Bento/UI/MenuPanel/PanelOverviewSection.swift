// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import CoreBluetooth
import CoreLocation
import SwiftUI

/// Bento: refine — the panel's first tab: one legible line per thing Apple's
/// menu bar items would tell you, each opening its full tab. Reads only what
/// the services already publish; a reading that is missing drops its row.
struct PanelOverviewSection: View {
    var collapsible = true
    var model = PanelOverviewModel.live

    var body: some View {
        PanelSection(.overview, title: "Overview", collapsible: collapsible) {
            PanelOverviewRows(model: model)
        }
    }
}

/// One Overview line, decided before it is drawn so snapshots can feed it.
struct PanelOverviewRow: Identifiable, Hashable {
    enum Accessory: Hashable {
        case none
        case join(URL, service: String)
        case weather(code: Int, isDay: Bool, temperature: String)
        case meetingAndWeather(URL, service: String, code: Int, isDay: Bool, temperature: String)
    }

    let id: String
    let section: PanelSectionID
    let symbol: String
    let tint: Color
    let label: String
    let value: String
    var secondary: Bool = false
    var accessory: Accessory = .none
    var symbolValue: Double? = nil
}

/// Builds the rows from live services, or from fixed rows in a snapshot.
struct PanelOverviewModel {
    var fixedRows: [PanelOverviewRow]?

    static let live = PanelOverviewModel(fixedRows: nil)
}

struct PanelOverviewRows: View {
    let model: PanelOverviewModel
    @ObservedObject private var calendar = TodayCalendarService.shared
    @ObservedObject private var weather = WeatherService.shared
    @ObservedObject private var monitor = SystemMonitor.shared
    @ObservedObject private var power = PowerControlService.shared
    @ObservedObject private var wifi = WiFiPanelService.shared
    @ObservedObject private var bluetooth = BluetoothPanelService.shared
    @ObservedObject private var mixer = AppVolumeMixer.shared
    @ObservedObject private var music = NotchMusicService.shared
    @ObservedObject private var focus = FocusService.shared
    @ObservedObject private var timer = NotchTimerService.shared
    @ObservedObject private var keepAwake = KeepAwakeManager.shared
    @ObservedObject private var features = FeatureRuntime.shared
    @ObservedObject private var pins = MenuBarPins.shared // Bento: pin
    // Bento: notes
    @AppStorage(DefaultsKey.panelShowWeather) private var weatherTab = true
    @AppStorage(DefaultsKey.panelTodayShowsWeather) private var weatherJoinsToday = false
    @AppStorage(DefaultsKey.panelSectionOrder) private var sectionOrder = ""
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.notchPresentation) private var notchPresentation
    @State private var hovered: String?
    @State private var watchingWiFi = false
    @State private var watchingBluetooth = false
    @State private var started = false
    /// The link read once without the Wi-Fi service, when watching it would
    /// first have to ask for Location: the Overview never prompts.
    @State private var quietWiFi: WiFiSignalSupport.State?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let rows = model.fixedRows ?? liveRows(now: context.date)
            PanelRowGroup(items: rows) { row in
                rowView(row)
            }
        }
        .watchesWeather(when: model.fixedRows == nil && weatherPlacement != .off)
        .onAppear(perform: startWatching)
        .onDisappear(perform: stopWatching)
    }

    private var weatherPlacement: WeatherPlacement.Panel {
        WeatherPlacement.panel(ownTab: weatherTab, joined: weatherJoinsToday)
    }

    // MARK: Row view

    private func rowView(_ row: PanelOverviewRow) -> some View {
        let opens = model.fixedRows != nil || PanelLayout.isVisibleInPanel(row.section)
        return HStack(spacing: 9) {
            icon(row)
            Text(row.label)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(width: 66, alignment: .leading)
            Text(row.value)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(row.secondary ? Color.secondary : Color.primary)
                .lineLimit(1)
                .truncationMode(.tail)
                // Bento: pin — readings roll to their new value.
                .contentTransition(.numericText())
                .animation(.snappy, value: row.value)
                .frame(maxWidth: .infinity, alignment: .leading)
            accessory(row.accessory)
            if opens {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(minHeight: 24)
        .panelRowInsets()
        .background(PanelRowHighlight(isVisible: hovered == row.id && opens))
        .contentShape(Rectangle())
        .onHover { hovered = $0 ? row.id : (hovered == row.id ? nil : hovered) }
        .onTapGesture { if opens { MenuPanelFocus.shared.focus(row.section) } }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(opens ? .isButton : [])
        .accessibilityHint(opens ? "Opens \(row.section.title(L10n.shared.s))" : "")
        .help(opens ? "Open \(row.section.title(L10n.shared.s))" : "")
        // Bento: pin — drag a row onto the menu bar to pin its readout, or
        // its tab's icon when it has none; right-click offers both.
        .menuBarPinSource(model.fixedRows == nil ? primaryPin(row) : nil,
                          extraPins: MenuBarPinSupport.pins(forOverviewRow: row.id, section: row.section.rawValue)) {
            let pin = primaryPin(row)
            return MenuBarPinPreview(symbol: row.symbol, tint: row.tint,
                                     title: pin.map(pins.title) ?? row.label,
                                     value: pin == .clock || pin == .weather ? pin.flatMap(pins.reading) : row.value)
        }
    }

    private func primaryPin(_ row: PanelOverviewRow) -> MenuBarPin? {
        MenuBarPinSupport.pins(forOverviewRow: row.id, section: row.section.rawValue).first(where: pins.isOffered)
    }

    private func icon(_ row: PanelOverviewRow) -> some View {
        Group {
            if let value = row.symbolValue {
                Image(systemName: row.symbol, variableValue: value)
            } else {
                Image(systemName: row.symbol)
            }
        }
        .font(.system(size: 11, weight: .semibold))
        // Bento: pin — glyph and chip carry a gentle gradient of the accent.
        .foregroundStyle(LinearGradient(colors: [row.tint.opacity(0.8), row.tint],
                                        startPoint: .topLeading, endPoint: .bottomTrailing))
        .frame(width: 22, height: 22)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(LinearGradient(colors: [row.tint.opacity(colorScheme == .dark || notchPresentation ? 0.30 : 0.20),
                                              row.tint.opacity(colorScheme == .dark || notchPresentation ? 0.14 : 0.08)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
        )
        .animation(.easeOut(duration: 0.25), value: row.symbolValue)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func accessory(_ accessory: PanelOverviewRow.Accessory) -> some View {
        switch accessory {
        case .none:
            EmptyView()
        case let .join(url, service):
            joinButton(url, service: service)
        case let .weather(code, isDay, temperature):
            weatherGlance(code: code, isDay: isDay, temperature: temperature)
        case let .meetingAndWeather(url, service, code, isDay, temperature):
            joinButton(url, service: service)
            weatherGlance(code: code, isDay: isDay, temperature: temperature)
        }
    }

    private func joinButton(_ url: URL, service: String) -> some View {
        Button {
            NSWorkspace.shared.open(url)
        } label: {
            Label("Join", systemImage: "video.fill")
                .font(.system(size: 10, weight: .semibold))
                .labelStyle(.titleAndIcon)
                .padding(.horizontal, 6)
                .frame(height: 20)
                .background(Capsule().fill(Color.accentColor))
                .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
        .help("Join on \(service)")
    }

    private func weatherGlance(code: Int, isDay: Bool, temperature: String) -> some View {
        HStack(spacing: 3) {
            WeatherGlyph(code: code, isDay: isDay, size: 11)
            Text(temperature)
                .font(.system(size: 11, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .fixedSize()
    }

    // MARK: Live rows

    private func liveRows(now: Date) -> [PanelOverviewRow] {
        _ = features.revision
        var rows: [PanelOverviewRow] = []
        if let row = todayRow(now: now) { rows.append(row) }
        if let row = weatherRow(now: now) {
            _ = sectionOrder
            let leads = WeatherPlacement.weatherLeadsToday(order: PanelLayout.order.map(\.rawValue))
            rows.insert(row, at: leads ? 0 : rows.count)
        }
        if let row = batteryRow() { rows.append(row) }
        if let row = wifiRow() { rows.append(row) }
        if let row = bluetoothRow() { rows.append(row) }
        rows += soundRows()
        // Focus and Keep Awake are switches more than readings: with their
        // tab hidden, their lines leave the Overview too.
        if PanelLayout.isVisibleInPanel(.focus), let row = focusRow() { rows.append(row) }
        if PanelLayout.isVisibleInPanel(.keepAwake), let row = keepAwakeRow(now: now) { rows.append(row) }
        return rows
    }

    private func todayRow(now: Date) -> PanelOverviewRow? {
        guard AppFeature.menuBarClock.isAvailable else { return nil }
        let date = now.formatted(.dateTime.weekday(.abbreviated).day())
        let events = calendar.access == .granted ? calendar.events : []
        let times = events.map { PanelOverviewSupport.EventTimes(start: $0.start, end: $0.end, allDay: $0.allDay) }
        var value = calendar.access == .granted ? "No more events today" : now.formatted(.dateTime.month(.wide).day())
        var meeting: (URL, String)?
        var secondary = calendar.access == .granted
        if let index = PanelOverviewSupport.upcomingIndex(times, now: now) {
            let event = events[index]
            value = PanelOverviewSupport.eventWhen(start: event.start, end: event.end, now: now) + " · " + event.title
            meeting = event.meeting.map { ($0.url, $0.service.title) }
            secondary = false
        }
        var accessory = PanelOverviewRow.Accessory.none
        let forecast = weatherPlacement == .withToday ? weather.usableSnapshot : nil
        switch (meeting, forecast) {
        case let ((url, service)?, snapshot?):
            accessory = .meetingAndWeather(url, service: service, code: snapshot.current.weatherCode,
                                           isDay: snapshot.current.isDay,
                                           temperature: WeatherSupport.temperatureText(snapshot.current.temperature))
        case let ((url, service)?, nil):
            accessory = .join(url, service: service)
        case let (nil, snapshot?):
            accessory = .weather(code: snapshot.current.weatherCode, isDay: snapshot.current.isDay,
                                 temperature: WeatherSupport.temperatureText(snapshot.current.temperature))
        case (nil, nil):
            break
        }
        return PanelOverviewRow(id: "today", section: .today, symbol: "calendar", tint: PanelSectionID.today.accent,
                                label: date, value: value, secondary: secondary, accessory: accessory)
    }

    /// Bento: notes — the weather's own line, there and gone with its tab.
    private func weatherRow(now: Date) -> PanelOverviewRow? {
        guard weatherPlacement == .ownTab, PanelLayout.isVisibleInPanel(.weather),
              let snapshot = weather.usableSnapshot else { return nil }
        return PanelOverviewRow(id: "weather", section: .weather,
                                symbol: WeatherSupport.symbolName(code: snapshot.current.weatherCode, isDay: snapshot.current.isDay),
                                tint: PanelSectionID.weather.accent, label: "Weather",
                                value: PanelOverviewSupport.weatherLine(snapshot, now: now))
    }

    private func batteryRow() -> PanelOverviewRow? {
        guard AppFeature.monitorPower.isAvailable, PowerSampler.hasInternalBattery,
              let reading = monitor.snapshot.power, reading.hasBattery else { return nil }
        let limit = power.enabled ? power.preferences.limit : nil
        let battery = PanelOverviewSupport.Battery(percent: reading.chargePercent, charging: reading.isCharging,
                                                   onPower: reading.externalConnected,
                                                   timeRemaining: reading.timeRemainingSeconds,
                                                   limit: limit.flatMap { $0 < 100 ? $0 : nil })
        guard let value = PanelOverviewSupport.batteryLine(battery) else { return nil }
        let percent = reading.chargePercent ?? 0
        let symbol = reading.isCharging ? "battery.100percent.bolt"
            : percent > 87 ? "battery.100percent" : percent > 62 ? "battery.75percent"
            : percent > 37 ? "battery.50percent" : percent > 12 ? "battery.25percent" : "battery.0percent"
        return PanelOverviewRow(id: "battery", section: .power, symbol: symbol,
                                tint: percent <= 20 && !reading.externalConnected ? .red : PanelSectionID.power.accent,
                                label: "Battery", value: value)
    }

    private func wifiRow() -> PanelOverviewRow? {
        guard AppFeature.wifiPanel.isAvailable else { return nil }
        let state: WiFiSignalSupport.State
        var ssid: String?
        var rssi: Int?
        if watchingWiFi, let link = wifi.link, link.interface != nil {
            state = WiFiSignalSupport.state(powered: link.powered, rssi: link.signal?.rssi)
            ssid = link.ssid
            rssi = link.signal?.rssi
        } else if let quiet = monitor.snapshot.wifi ?? quietWiFi {
            state = quiet
        } else {
            return nil
        }
        let symbol = WiFiSignalSupport.symbol(for: state)
        return PanelOverviewRow(id: "wifi", section: .wifi, symbol: symbol.name, tint: PanelSectionID.wifi.accent,
                                label: "Wi-Fi", value: PanelOverviewSupport.wifiLine(state: state, ssid: ssid, rssi: rssi),
                                secondary: state == .disconnected || state == .off, symbolValue: symbol.value)
    }

    private func bluetoothRow() -> PanelOverviewRow? {
        guard AppFeature.bluetoothPanel.isAvailable, bluetooth.authorization == .allowedAlways,
              let powered = bluetooth.powered else { return nil }
        let batteries = monitor.snapshot.peripheralBatteries
        let connected = bluetooth.devices.filter(\.connected).map { device in
            PanelOverviewSupport.Accessory(name: device.name, percent: device.battery(in: batteries)?.percent)
        }
        let value = !powered ? "Bluetooth off"
            : PanelOverviewSupport.bluetoothLine(connected) ?? "No devices connected"
        return PanelOverviewRow(id: "bluetooth", section: .bluetooth, symbol: "wave.3.right", tint: PanelSectionID.bluetooth.accent,
                                label: "Bluetooth", value: value, secondary: connected.isEmpty || !powered)
    }

    private func soundRows() -> [PanelOverviewRow] {
        guard AppFeature.mixer.isAvailable || AppFeature.audioPriority.isAvailable else { return [] }
        var rows: [PanelOverviewRow] = []
        let device = mixer.outputDevices.first { $0.uid == mixer.currentOutputDeviceUID }
        if let value = PanelOverviewSupport.soundLine(device: device?.name, volume: mixer.systemOutputVolume,
                                                      muted: mixer.systemOutputMuted) {
            let muted = mixer.systemOutputMuted == true
            let symbol = muted ? "speaker.slash.fill" : device?.isHeadphones == true ? "headphones" : "speaker.wave.2.fill"
            rows.append(PanelOverviewRow(id: "sound", section: .mixer, symbol: symbol, tint: PanelSectionID.mixer.accent,
                                         label: "Sound", value: value))
        }
        if let playback = music.playback,
           let value = PanelOverviewSupport.nowPlayingLine(title: playback.track.title, artist: playback.track.artist) {
            rows.append(PanelOverviewRow(id: "nowPlaying", section: .mixer,
                                         symbol: playback.isPlaying ? "play.fill" : "pause.fill", tint: PanelSectionID.mixer.accent,
                                         label: playback.isPlaying ? "Playing" : "Paused", value: value,
                                         secondary: !playback.isPlaying))
        }
        return rows
    }

    private func focusRow() -> PanelOverviewRow? {
        guard AppFeature.focus.isAvailable else { return nil }
        let session = timer.session
        var state: String?
        if session.isFocusOwned, session.hasSession {
            if session.completed {
                state = "Session complete"
            } else {
                let phase = session.isPaused ? "Paused" : (session.phase == .focus ? "Focusing" : "Break")
                state = phase + " · " + NotchTimerSupport.clockText(for: session, at: timer.now)
            }
        }
        let value = PanelOverviewSupport.focusLine(sessionText: state, intention: focus.configuration.intention)
        return PanelOverviewRow(id: "focus", section: .focus, symbol: AppFeature.focus.symbolName, tint: PanelSectionID.focus.accent,
                                label: "Focus", value: value, secondary: state == nil)
    }

    private func keepAwakeRow(now: Date) -> PanelOverviewRow? {
        guard AppFeature.keepAwake.isAvailable else { return nil }
        let value = PanelOverviewSupport.keepAwakeLine(active: keepAwake.isActive, until: keepAwake.endDate, now: now)
        return PanelOverviewRow(id: "keepAwake", section: .keepAwake,
                                symbol: keepAwake.isActive ? "cup.and.saucer.fill" : "moon.zzz.fill",
                                tint: keepAwake.isActive ? PanelSectionID.keepAwake.accent : .gray,
                                label: "Keep Awake", value: value, secondary: !keepAwake.isActive)
    }

    // MARK: Live sources

    /// Wi-Fi and Bluetooth refresh only while someone watches them; the
    /// Overview is such a viewer, exactly like their own tabs.
    private func startWatching() {
        guard model.fixedRows == nil, !started else { return }
        started = true
        // Watching Wi-Fi or Bluetooth asks for Location or Bluetooth access
        // the first time; their own tabs do that, the Overview never does.
        if AppFeature.wifiPanel.isAvailable {
            if CLLocationManager().authorizationStatus != .notDetermined {
                wifi.begin()
                watchingWiFi = true
            } else {
                quietWiFi = WiFiSignalReader.read()
            }
        }
        if AppFeature.bluetoothPanel.isAvailable, CBManager.authorization == .allowedAlways {
            bluetooth.begin()
            watchingBluetooth = true
        }
        if AppFeature.menuBarClock.isAvailable {
            calendar.load(month: Date())
        }
        power.refresh()
    }

    private func stopWatching() {
        started = false
        if watchingWiFi { wifi.end(); watchingWiFi = false }
        if watchingBluetooth { bluetooth.end(); watchingBluetooth = false }
    }
}

/// Bento: refine — the panel's size. 392 pt (368 of content) leaves room for
/// labeled tabs four to a row; every section fills the content width.
/// Bento: refine — one accent per area, shared by the Overview's icon
/// chips and the navigation, so each area reads at a glance.
extension PanelSectionID {
    var accent: Color {
        switch self {
        case .overview: return .teal
        case .today: return .orange
        case .focus: return .purple
        case .keepAwake: return .orange
        case .power: return .green
        case .wifi: return .blue
        case .bluetooth: return .indigo
        case .mixer: return .pink
        case .brightness: return .yellow
        // Bento: final — the agreed palette: system teal, network cyan,
        // disk slate, home amber, and a colour of their own for the tools.
        case .system: return .teal
        case .network: return .cyan
        case .disk: return PanelPalette.slate
        case .fanControl: return .mint
        case .home: return PanelPalette.amber
        case .utilities: return .brown
        case .controls: return PanelPalette.coral
        case .toggles: return PanelPalette.steel
        case .wallpaper: return PanelPalette.magenta
        case .weather: return PanelPalette.sky // Bento: notes
        }
    }
}

enum PanelMetrics {
    static let contentWidth: CGFloat = 368
    static let panelWidth: CGFloat = contentWidth + 24
    static let tabHeight: CGFloat = 40
    /// The panel's own parts around the tabs and the page: mark, footer, spacing and padding.
    static let chromeHeight: CGFloat = 130
}
