// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import SwiftUI

/// The "Monitor" settings page: pick what shows next to the menu bar icon, how
/// it looks and how often it refreshes, which blocks appear in the panel, when
/// to warn, and which metrics draw a history graph. Everything is opt-in or
/// reversible, so users keep only what they find useful. The live menu bar
/// preview stays pinned while the choices that change it scroll under it.
struct MonitorSettings: View {
    @ObservedObject private var features = FeatureRuntime.shared
    @AppStorage(DefaultsKey.menuBarMetricSpacing) private var metricSpacing = "standard"
    @AppStorage(DefaultsKey.menuBarMetricAppearance) private var metricAppearance = "values"
    @AppStorage(DefaultsKey.monitorInterval) private var interval = 2
    @AppStorage(DefaultsKey.temperatureUnit) private var temperatureUnit = TemperatureUnit.localeDefault().rawValue
    @AppStorage(DefaultsKey.networkSpeedUnit) private var networkSpeedUnit = NetworkSpeedUnit.bytes
    @AppStorage(DefaultsKey.monitorMemoryMetric) private var memoryMetric = "used"
    private let s = L10n.shared.s
    private let layoutText = FeatureStrings.monitorLayout(L10n.shared.language)

    var body: some View {
        // A plain stack, not a lazy one: a lazy stack estimates the rows it
        // has not built yet, and with the taller Bars options this page kept
        // it re-measuring and re-anchoring without ever settling, which hung
        // Settings on the first scroll. Pinned headers exist only on lazy
        // stacks, so the preview sits above the scroll view instead, where it
        // also stays in view for the shared units further down that change it.
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Caption(s.monitorMenuBarPreview)
                MenuBarMetricsPreview()
            }
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 22)
            .padding(.vertical, 10)
            Divider()
            SettingsPageScroll {
                PageHeader(s.tabMonitor, FeatureStrings.settingsPages(L10n.shared.language).monitorDescription)
                groupHeading(s.monitorMenuBarSection, symbol: "menubar.rectangle")
                SettingsCard {
                    Text(s.monitorMenuBarCaption)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    MenuBarMetricTiles()
                    Caption(FeatureStrings.notchEditor(L10n.shared.language).reorderHint)
                }
                menuBarStyleCard
                groupHeading(s.monitorPanelSection, symbol: "macwindow")
                SettingsCard {
                    MonitorPanelConfig(tiles: true)
                    Caption(s.monitorPanelConfigHint)
                    SettingsSwitch(symbol: "arrow.up.to.line",
                                   title: GraphScaleStrings.localized(L10n.shared.language).title,
                                   key: DefaultsKey.monitorGraphScale)
                }
                if AppFeature.monitorPower.isAvailable && PowerSampler.hasInternalBattery {
                    ChargingSettings()
                        .toggleStyle(TrailingSwitchToggleStyle())
                        .settingsSectionAnchor(.charging, cornerRadius: 16)
                }
                FeatureSection(.fanControl) {
                    SettingsCard {
                        FanControlPanelSwitch()
                        Caption(s.betaFeatureWarning).underRowText()
                    }
                }
                groupHeading(layoutText.shared, symbol: "slider.horizontal.3")
                readingsCard
                SettingsCard(title: FeatureStrings.monitorAlerts(L10n.shared.language).section) {
                    MonitorAlertsControls(compact: false)
                }
                .settingsSectionAnchor(.monitorAlerts, cornerRadius: 16)
            }
        }
        .toggleStyle(.switch)
        .onAppear {
            interval = Defaults.sanitizedMonitorInterval(interval)
            metricAppearance = Defaults.sanitizedMenuBarMetricAppearance(metricAppearance)
            if TemperatureUnit(rawValue: temperatureUnit) == nil {
                temperatureUnit = TemperatureUnit.localeDefault().rawValue
            }
            memoryMetric = Defaults.sanitizedMonitorMemoryMetric(memoryMetric)
        }
    }

    /// Splits the page into what the menu bar shows, what the panel shows,
    /// and what both share, so an option is never read as the other's.
    private func groupHeading(_ title: String, symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Divider()
            Label(title, systemImage: symbol)
                .font(.title3.weight(.semibold))
                .foregroundStyle(.primary)
                .accessibilityAddTraits(.isHeader)
        }
        .padding(.top, 8)
    }

    private var menuBarStyleCard: some View {
        let text = FeatureStrings.menuBarAppearance(L10n.shared.language)
        let bars = metricAppearance == MenuBarMetricAppearance.bars.rawValue
        return SettingsCard(title: text.label) {
            HStack(spacing: 10) {
                styleChoice(text.values, .values) {
                    block("CPU", "42%")
                    block("RAM", "61%")
                }
                styleChoice(text.bars, .bars) {
                    bar("CPU", fraction: 0.42)
                    bar("RAM", fraction: 0.61)
                }
            }
            Caption(text.caption)
            if bars {
                MenuBarUsageBarSettings(strings: text)
            } else {
                SettingsSwitch(symbol: "thermometer.medium", title: s.monitorCombineTemperatures,
                               caption: s.monitorCombineTemperaturesCaption,
                               key: DefaultsKey.menuBarCombineTemperatures)
            }
            Divider()
            SettingsChoiceRow(symbol: "arrow.left.and.right", title: s.menuBarSpacingLabel, selection: $metricSpacing,
                              choices: [(s.menuBarSpacingStandard, "standard"), (s.menuBarSpacingCompact, "compact")])
            SettingsSwitch(symbol: "eye.slash", title: s.menuBarHideIconToggle, caption: s.menuBarHideIconCaption,
                           key: DefaultsKey.menuBarHideIconWithMetrics)
            SettingsSwitch(symbol: "rectangle.split.3x1", title: s.monitorSeparateMenuBarMetrics,
                           caption: bars ? nil : s.monitorSeparateMenuBarMetricsCaption,
                           key: DefaultsKey.menuBarSeparateMetrics)
        }
    }

    private var readingsCard: some View {
        SettingsCard {
            SettingsRow(symbol: "timer", title: s.monitorIntervalLabel) {
                HStack(spacing: 6) {
                    ForEach([(1, s.monitorInterval1), (2, s.monitorInterval2), (5, s.monitorInterval5)], id: \.0) {
                        seconds, title in
                        ChoiceButton(isSelected: interval == seconds, action: { interval = seconds }) {
                            Text(title)
                                .font(.system(size: 11, weight: .medium))
                                .lineLimit(1)
                                .padding(.horizontal, 10)
                                .frame(height: 26)
                        }
                    }
                }
            }
            SettingsChoiceRow(symbol: "thermometer.medium", title: s.temperatures, selection: $temperatureUnit,
                              choices: [("°C", TemperatureUnit.celsius.rawValue),
                                        ("°F", TemperatureUnit.fahrenheit.rawValue)])
            if AppFeature.monitorNetwork.isAvailable {
                SettingsChoiceRow(symbol: "network", title: layoutText.networkSpeedUnit, selection: $networkSpeedUnit,
                                  choices: [("MB/s", NetworkSpeedUnit.bytes), ("Mbps", NetworkSpeedUnit.bits)])
            }
            if AppFeature.monitorMemory.isAvailable {
                SettingsChoiceRow(symbol: "memorychip", title: s.monitorMemoryMetricLabel, selection: $memoryMetric,
                                  choices: [(s.memoryMetricUsed, "used"), (s.memoryMetricApp, "app")])
            }
        }
    }

    // MARK: - Values or bars

    /// A style drawn the way the menu bar would draw it: the same proportions
    /// the real blocks use (MenuBarRenderer), reduced to two samples.
    private func styleChoice(_ title: String, _ style: MenuBarMetricAppearance,
                             @ViewBuilder sample: () -> some View) -> some View {
        let samples = HStack(spacing: 10, content: sample)
        return ChoiceButton(isSelected: metricAppearance == style.rawValue, look: .card,
                            action: { metricAppearance = style.rawValue }) {
            VStack(spacing: 8) {
                samples
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 36)
                    .background(Color.black.opacity(0.82), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                Text(title).font(.system(size: 11, weight: .medium))
            }
            .padding(8)
            .frame(maxWidth: .infinity)
        }
        .accessibilityLabel(title)
    }

    private func block(_ label: String, _ value: String) -> some View {
        VStack(spacing: -1) {
            Text(label).font(.system(size: 6.6, weight: .medium))
            Text(value).font(.system(size: 12, weight: .semibold, design: .monospaced))
        }
    }

    private func bar(_ label: String, fraction: CGFloat) -> some View {
        HStack(spacing: 2) {
            VStack(spacing: -1.8) {
                ForEach(Array(label.enumerated()), id: \.offset) { _, character in
                    Text(String(character)).font(.system(size: 6.1, weight: .semibold))
                }
            }
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 2.2, style: .continuous).stroke(Color.white, lineWidth: 1.15)
                RoundedRectangle(cornerRadius: 1.2, style: .continuous)
                    .fill(Color(red: 0.39, green: 0.82, blue: 1.0))
                    .frame(width: 4.8, height: 13.8 * fraction)
                    .padding(.bottom, 2.1)
            }
            .frame(width: 9, height: 18)
        }
    }
}

/// The menu bar readings as tiles: drag to put them in order, click the
/// checkmark to show or hide one. The order stays independent from which
/// metrics are visible, so toggles do not reshuffle it.
private struct MenuBarMetricTiles: View {
    @ObservedObject private var features = FeatureRuntime.shared
    @AppStorage(DefaultsKey.menuBarMetricOrder) private var metricOrder = ""
    @State private var order: [MenuBarMetric] = MenuBarMetric.order(in: .standard)
    @State private var dragging: MenuBarMetric?

    var body: some View {
        LazyVGrid(columns: monitorTokenColumns, spacing: 8) {
            // Metrics whose family left the hub keep their saved slot but stay
            // out of the editor until they return, so dragging moves within
            // the full saved order.
            ForEach(order.filter { $0.feature.isAvailable && $0.isAvailableOnCurrentHardware }) { metric in
                PanelReorderableItem(item: metric, order: $order, dragging: $dragging) {
                    MenuBarMetricTile(metric: metric)
                }
            }
        }
        .monitorTokenGroup()
        .onAppear { order = MenuBarMetric.order(in: .standard) }
        .onChange(of: order) { _, order in
            // Only a drag writes; reloading the saved order must not.
            if order != MenuBarMetric.order(in: .standard) { MenuBarMetric.setOrder(order) }
        }
        .onChange(of: metricOrder) { _, _ in order = MenuBarMetric.order(in: .standard) }
    }
}

extension MenuBarMetric: PanelOrderItem {}

/// One reading, backed by its own key so the preview above updates the
/// moment it is ticked. A reading with its own option carries it in its card.
private struct MenuBarMetricTile: View {
    let metric: MenuBarMetric
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage private var shown: Bool
    @AppStorage(DefaultsKey.menuBarMemoryStyle) private var memoryStyle = "percent"
    @AppStorage(DefaultsKey.menuBarNetworkUploadFirst) private var uploadFirst = false
    @AppStorage(DiskMenuBarStyle.defaultsKey) private var diskStyle = DiskMenuBarStyle.percent

    init(metric: MenuBarMetric) {
        self.metric = metric
        _shown = AppStorage(wrappedValue: false, metric.defaultsKey)
    }

    var body: some View {
        let (options, summary) = options
        MonitorToken(symbol: metric.symbolName, title: metric.title(L10n.shared.s), included: $shown,
                     options: options, optionsSummary: summary)
    }

    /// The reading's own option, and what it makes the menu bar show.
    private var options: (AnyView?, String) {
        let s = L10n.shared.s
        switch metric {
        case .memory:
            let showsDot = Defaults.sanitizedMenuBarMemoryStyle(memoryStyle) != "percent"
            return (AnyView(MonitorTokenOption(symbol: "circle.fill", title: s.monitorMemoryPressureDot,
                                               tint: PanelMetricColor.green(for: colorScheme),
                                               isOn: Binding(get: { showsDot },
                                                             set: { memoryStyle = $0 ? "both" : "percent" }))),
                    showsDot ? s.monitorMemoryPressureDot
                        : FeatureStrings.mouseClickDebounce(L10n.shared.language).moreOptions)
        case .network:
            return (AnyView(MonitorTokenOption(symbol: "arrow.up.arrow.down", title: s.monitorNetworkUploadFirst,
                                               isOn: $uploadFirst)),
                    uploadFirst ? "↑ ↓" : "↓ ↑")
        case .diskUsage:
            let styles: [(label: String, value: DiskMenuBarStyle)] = [
                (s.diskMenuBarUsedPercentage, .percent), (s.diskMenuBarAvailableSpace, .free),
                (s.diskMenuBarUsedSpace, .used),
            ]
            return (AnyView(ChoicePicker(s.diskMenuBarStyleLabel, $diskStyle, styles).pickerStyle(.menu)),
                    styles.first(where: { $0.value == diskStyle })?.label ?? s.diskMenuBarUsedPercentage)
        default:
            return (nil, "")
        }
    }
}

private struct MenuBarUsageBarSettings: View {
    let strings: MenuBarAppearanceStrings
    @AppStorage(DefaultsKey.menuBarUsageBarNormalColor) private var normal = MenuBarUsageBarSupport.defaultNormalColor
    @AppStorage(DefaultsKey.menuBarUsageBarElevatedColor)
    private var elevated = MenuBarUsageBarSupport.defaultElevatedColor
    @AppStorage(DefaultsKey.menuBarUsageBarCriticalColor)
    private var critical = MenuBarUsageBarSupport.defaultCriticalColor
    @AppStorage(DefaultsKey.menuBarUsageBarMediumThreshold)
    private var medium = MenuBarUsageBarSupport.defaultMediumThreshold
    @AppStorage(DefaultsKey.menuBarUsageBarHighThreshold) private var high = MenuBarUsageBarSupport.defaultHighThreshold

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(strings.customize).font(.subheadline.weight(.semibold))
            colorPicker(strings.normalColor, $normal, fallback: MenuBarUsageBarSupport.defaultNormalColor)
            colorPicker(strings.mediumColor, $elevated, fallback: MenuBarUsageBarSupport.defaultElevatedColor)
            colorPicker(strings.highColor, $critical, fallback: MenuBarUsageBarSupport.defaultCriticalColor)
            Divider()
            stepper(strings.mediumFrom, $medium.sanitized { min(max(1, $0), max(1, high - 1)) }, in: 1...99)
            stepper(strings.highFrom, $high.sanitized { min(100, max(medium + 1, $0)) }, in: 2...100)
        }
        .onAppear {
            (medium, high) = MenuBarUsageBarSupport.thresholds(medium: medium, high: high)
        }
    }

    private func stepper(_ title: String, _ value: Binding<Int>, in range: ClosedRange<Int>) -> some View {
        Stepper(value: value, in: range) {
            HStack {
                Text(title)
                Spacer()
                Text("\(value.wrappedValue)%").monospacedDigit()
            }
        }
    }

    private func colorPicker(_ title: String, _ storage: Binding<String>, fallback: String) -> some View {
        ColorPicker(title, selection: Binding {
            let rgb = MenuBarUsageBarSupport.rgb(for: storage.wrappedValue, fallback: fallback)
            return Color(red: rgb.red, green: rgb.green, blue: rgb.blue)
        } set: { color in
            guard let converted = NSColor(color).usingColorSpace(.sRGB) else { return }
            storage.wrappedValue = MenuBarUsageBarSupport.hex(red: Double(converted.redComponent),
                                                              green: Double(converted.greenComponent),
                                                              blue: Double(converted.blueComponent))
        }, supportsOpacity: false)
        .onAppear {
            storage.wrappedValue = MenuBarUsageBarSupport.sanitizedColorHex(storage.wrappedValue, fallback: fallback)
        }
    }
}

/// Shows or hides the fans in the panel; it does not turn fan control on or
/// off, so its spoken name says what it does.
struct FanControlPanelSwitch: View {
    @AppStorage(DefaultsKey.panelShowFanControl) private var isOn = false

    var body: some View {
        let fans = FeatureStrings.fanControl(L10n.shared.language)
        SettingsRow(symbol: "fanblades.fill", title: fans.title, badge: L10n.shared.s.betaBadge,
                    caption: fans.settingsCaption) {
            Toggle(fans.showInPanel, isOn: $isOn).labelsHidden().toggleStyle(.switch)
        }
    }
}
