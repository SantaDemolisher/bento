// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import Combine
import SwiftUI

extension Notification.Name {
    static let menuPanelWillShow = Notification.Name("BentoMenuPanelWillShow")
}

struct MenuPanelFocusRequest: Equatable {
    let target: MenuPanelFocusTarget
    let serial: Int
}

enum MenuPanelFocusTarget: Equatable {
    case normal
    case section(PanelSectionID)
    case metric(MetricDetailKind)
}

final class MenuPanelFocus: ObservableObject {
    static let shared = MenuPanelFocus()

    @Published private(set) var request: MenuPanelFocusRequest?
    @Published private(set) var isSwitchingMetricAnchor = false
    @Published private(set) var popoverIsVisible = false
    private var serial = 0

    private init() {}

    func showNormalPanel() {
        show(.normal)
    }

    func focus(_ section: PanelSectionID) {
        show(.section(section))
    }

    func show(_ target: MenuPanelFocusTarget) {
        serial += 1
        request = MenuPanelFocusRequest(target: target, serial: serial)
    }

    func setSwitchingMetricAnchor(_ switching: Bool) {
        isSwitchingMetricAnchor = switching
    }

    func setPopoverVisible(_ visible: Bool) {
        guard popoverIsVisible != visible else { return }
        popoverIsVisible = visible
    }
}

/// Content of the menu bar popover: keep-awake controls, the volume mixer and
/// the system monitor.
struct MenuPanelView: View {
    var notchSize: CGSize? = nil
    /// Bento: refine — fixed Overview rows for offscreen snapshots, which
    /// must never start live services (or their permission prompts).
    var overviewFixture: [PanelOverviewRow]? = nil
    /// Bento: compact — fixed tabs for offscreen snapshots of the navigation.
    var navigationFixture: [PanelSectionID]? = nil
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var updates = UpdateService.shared
    @ObservedObject private var panelFocus = MenuPanelFocus.shared
    @ObservedObject private var features = FeatureRuntime.shared
    @ObservedObject private var menuBarPins = MenuBarPins.shared // Bento: pin
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(DefaultsKey.panelShowBluetooth) private var showBluetooth = true
    @AppStorage(DefaultsKey.panelShowWiFi) private var showWiFi = true
    @AppStorage(DefaultsKey.monitorShowMixer) private var showMixer = true
    @AppStorage(DefaultsKey.monitorShowSystem) private var showSystem = true
    @AppStorage(DefaultsKey.monitorShowNetwork) private var showNetwork = true
    @AppStorage(DefaultsKey.monitorShowDisk) private var showDisk = true
    @AppStorage(DefaultsKey.monitorShowPower) private var showPower = true
    @AppStorage(DefaultsKey.panelShowFocus) private var showFocus = true
    @AppStorage(DefaultsKey.panelShowFanControl) private var showFanControl = true
    @AppStorage(DefaultsKey.panelShowKeepAwake) private var showKeepAwake = true
    @AppStorage(DefaultsKey.panelShowBrightness) private var showBrightness = true
    @AppStorage(DefaultsKey.panelShowHome) private var showHome = true
    @AppStorage(DefaultsKey.brightnessControlEnabled) private var brightnessEnabled = false
    @AppStorage(DefaultsKey.panelShowUtilities) private var showUtilities = true
    @AppStorage(DefaultsKey.panelShowControls) private var showControls = true
    @AppStorage(DefaultsKey.panelShowToggles) private var showToggles = true
    @AppStorage(DefaultsKey.panelShowWallpaper) private var showWallpaper = true
    @AppStorage(DefaultsKey.panelShowToday) private var showToday = true // Bento: menubar
    @AppStorage(DefaultsKey.panelShowOverview) private var showOverview = true // Bento: refine
    @AppStorage(DefaultsKey.panelShowWeather) private var showWeather = true // Bento: notes
    @AppStorage(DefaultsKey.panelSectionOrder) private var sectionOrderRaw = ""
    @State private var navigableContentHeight: CGFloat = 0
    @State private var metricContentHeight: CGFloat = 0
    @State private var updateBannerHeight: CGFloat = 0
    @State private var selectedSection: PanelSectionID = PanelLayout.order.first ?? .keepAwake
    @State private var selectedMetric: MetricDetailKind?
    @State private var appliedFocus: MenuPanelFocusRequest?
    @FocusState private var focusedSection: PanelSectionID?

    /// Cap the panel to the usable screen height so it never overflows the menu
    /// bar; taller content scrolls inside. Measured against the display the
    /// menu bar icon is on, which is not always the one holding the key window.
    /// The popover's window is the panel plus 13 pt for the arrow and 13 pt
    /// below it, and a window taller than the usable height makes AppKit open
    /// the popover beside the icon instead of under it. The cap leaves those
    /// 26 pt and 2 more.
    private var maxHeight: CGFloat {
        let anchored = PanelInteractionState.shared.anchorScreen
            .flatMap { anchor in anchor.isStillAttached ? anchor : nil }
        return max(360, ((anchored ?? NSScreen.withMenuBar)?.visibleFrame.height ?? 760) - 28)
    }

    var body: some View {
        // Bento: final — a ZStack, not a Group: a Group hands its modifiers
        // to whichever child is showing, so switching between a metric and
        // the tabs ran the old child's onDisappear (clearing the shared
        // sampling plan) after the new child's onAppear had set it.
        ZStack(alignment: .top) {
            if let notchSize {
                embeddedPanel(size: notchSize)
            } else if selectedMetric != nil {
                metricPanel
            } else {
                navigablePanel
            }
        }
        // Bento: fixb
        .environment(\.weatherSurfaceVisible, overviewFixture == nil && (notchSize != nil || panelFocus.popoverIsVisible))
        .onAppear {
            applyFocus(panelFocus.request)
            KeepAwakeManager.shared.refreshPasswordlessStatus()
            syncMonitorSampling()
        }
        .onReceive(NotificationCenter.default.publisher(for: .menuPanelWillShow)) { _ in
            syncMonitorSampling()
        }
        .onDisappear {
            if !panelFocus.isSwitchingMetricAnchor {
                SystemMonitor.shared.setMenuPanelNeeds(.none)
            }
        }
        .onChange(of: monitorNeeds) { _, _ in
            syncMonitorSampling()
        }
        .onChange(of: updates.state) { _, state in
            if !state.showsMenuPanelBanner {
                updateBannerHeight = 0
            }
        }
        .onChange(of: panelFocus.request) { _, request in
            applyFocus(request)
        }
        .onChange(of: focusedSection) { _, section in
            if let section { selectedSection = section }
        }
    }

    /// The popover keeps its host after closing, and nothing in it disappears by itself. Whatever
    /// reads sensors or services is taken out then, which ends its readings.
    private var showsLiveContent: Bool {
        PanelNavigationSupport.showsLiveContent(inIsland: notchSize != nil, popoverVisible: panelFocus.popoverIsVisible,
                                                switchingAnchor: panelFocus.isSwitchingMetricAnchor)
    }

    private var monitorNeeds: SystemMonitorPanelNeeds {
        if let selectedMetric {
            return selectedMetric.monitorNeeds
        }
        switch activeSection {
        case .system: return SystemMonitorPanelNeeds(system: true)
        case .network: return SystemMonitorPanelNeeds(network: true)
        case .disk: return SystemMonitorPanelNeeds(disk: true)
        case .power: return SystemMonitorPanelNeeds(power: true, powerCard: true)
        case .overview: return SystemMonitorPanelNeeds(power: true) // Bento: refine
        default: return .none
        }
    }

    private func syncMonitorSampling() {
        SystemMonitor.shared.setMenuPanelNeeds(monitorNeeds)
    }

    /// Applies each request once. The panel can come back by itself, such as
    /// after macOS closes it, and has to keep the tab chosen since the request.
    private func applyFocus(_ request: MenuPanelFocusRequest?) {
        guard let request, request != appliedFocus else { return }
        appliedFocus = request
        switch request.target {
        case .normal:
            selectedMetric = nil
        case .section(let section):
            guard isSectionVisible(section) else { return }
            selectedMetric = nil
            selectedSection = section
            focusedSection = section
        case .metric(let metric):
            focusedSection = nil
            selectedMetric = metric
            selectedSection = metric.panelSection
        }
    }

    /// Uses the same sections and actions inside an existing surface. The
    /// host already supplies the title and material; one native scroll view
    /// keeps long sections usable without nesting two scroll regions.
    private func embeddedPanel(size: CGSize) -> some View {
        let topRowHeight = selectedMetric == nil ? navigationHeight(width: size.width) : 38
        return VStack(spacing: 12) {
            Group {
                if let selectedMetric { metricNavigationHeader(selectedMetric) }
                else { sectionNavigation(width: size.width) }
            }
            .frame(height: topRowHeight)
            OverlayScrollView(measuredHeight: $navigableContentHeight) {
                Group {
                    if let selectedMetric { MetricDetailView(kind: selectedMetric) }
                    else { section(for: activeSection, collapsible: false) }
                }
                .frame(width: size.width)
                .background(ScrollTopReset(page: selectedMetric.map(AnyHashable.init) ?? AnyHashable(activeSection)))
                .environment(\.notchPresentation, true)
                .environment(\.colorScheme, .dark)
            }
            .frame(width: size.width, height: max(0, size.height - 58 - topRowHeight))
            footer
        }
        .frame(width: size.width, height: size.height, alignment: .top)
    }

    private var navigablePanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            UpdateBanner()
                .reportHeight($updateBannerHeight)
            header
            sectionNavigation(width: PanelMetrics.contentWidth)

            OverlayScrollView(measuredHeight: $navigableContentHeight) {
                VStack(alignment: .leading, spacing: 12) {
                    section(for: activeSection, collapsible: false)
                }
                .frame(width: PanelMetrics.contentWidth)
                .background(ScrollTopReset(page: activeSection))
            }
            .frame(width: PanelMetrics.contentWidth, height: navigableScrollHeight)

            footer
        }
        .padding(12)
        .frame(width: PanelMetrics.panelWidth, height: navigablePanelHeight, alignment: .top)
        .panelGlassSurface()
    }

    private var metricPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            UpdateBanner()
                .reportHeight($updateBannerHeight)
            header

            if let selectedMetric {
                metricNavigationHeader(selectedMetric)
                OverlayScrollView(measuredHeight: $metricContentHeight) {
                    Group { if showsLiveContent { MetricDetailView(kind: selectedMetric) } }
                        .frame(width: PanelMetrics.contentWidth)
                        .background(ScrollTopReset(page: selectedMetric))
                }
                .frame(width: PanelMetrics.contentWidth, height: metricScrollHeight)
            }

            footer
        }
        .padding(12)
        .frame(width: PanelMetrics.panelWidth, height: metricPanelHeight, alignment: .top)
        .panelGlassSurface()
    }

    /// The major sections in the user's saved order. Reading `sectionOrderRaw`
    /// (the @AppStorage backing) establishes the dependency so reordering in
    /// Settings refreshes the live panel; PanelLayout fills in any sections the
    /// saved order omits.
    private var orderedSections: [PanelSectionID] {
        _ = sectionOrderRaw
        return PanelLayout.order
    }

    private var visibleSections: [PanelSectionID] {
        if let navigationFixture { return navigationFixture }
        return orderedSections.filter(isSectionVisible)
    }

    private var activeSection: PanelSectionID {
        visibleSections.contains(selectedSection) ? selectedSection : (visibleSections.first ?? .keepAwake)
    }

    private var navigableScrollHeight: CGFloat {
        let measured = navigableContentHeight == 0 ? estimatedNavigableContentHeight : navigableContentHeight
        return min(measured, max(80, maxHeight - navigableChromeHeight))
    }

    private var navigablePanelHeight: CGFloat {
        min(maxHeight, max(220, navigableScrollHeight + navigableChromeHeight))
    }

    private var metricScrollHeight: CGFloat {
        let measured = metricContentHeight == 0 ? estimatedMetricContentHeight : metricContentHeight
        return min(measured, max(80, maxHeight - metricChromeHeight))
    }

    private var metricPanelHeight: CGFloat {
        min(maxHeight, max(220, metricScrollHeight + metricChromeHeight))
    }

    private var navigableChromeHeight: CGFloat {
        PanelMetrics.chromeHeight + bannerHeight + navigationHeight(width: PanelMetrics.contentWidth)
    }

    /// A metric page has one row with a back button where the tabs would be.
    private var metricChromeHeight: CGFloat {
        PanelMetrics.chromeHeight + bannerHeight + 24
    }

    private var bannerHeight: CGFloat {
        updates.state.showsMenuPanelBanner ? max(updateBannerHeight, 48) + 12 : 0
    }

    private func navigationGrid(width: CGFloat) -> (tabs: [PanelSectionID], columns: Int, rows: Int) {
        let grid = PanelNavigationSupport.grid(visibleSections.map(\.rawValue),
                                               maxColumns: PanelNavigationSupport.columns(width: Double(width - 8)))
        return (grid.tabs.compactMap(PanelSectionID.init(rawValue:)), grid.columns, grid.rows)
    }

    private func navigationHeight(width: CGFloat) -> CGFloat {
        let rows = navigationGrid(width: width).rows
        return CGFloat(rows) * PanelMetrics.tabHeight + CGFloat(max(0, rows - 1)) * 2 + 8
    }

    private var estimatedNavigableContentHeight: CGFloat {
        switch activeSection {
        case .keepAwake: return 250
        case .home: return 200
        case .brightness: return 140
        case .mixer: return 440
        case .wifi: return 365
        case .bluetooth: return 280
        case .system: return 460
        case .network: return 190
        case .disk: return 360
        case .power: return 170
        case .fanControl: return 220
        case .focus: return 310
        case .utilities: return 500
        case .controls: return 360
        case .toggles: return 420
        case .wallpaper: return 480
        // Bento: menubar
        case .today: return 520
        // Bento: refine
        case .overview: return 290
        case .weather: return 440 // Bento: notes
        }
    }

    private var estimatedMetricContentHeight: CGFloat {
        guard let selectedMetric else { return 320 }
        switch selectedMetric {
        case .cpu, .gpu, .memory: return 430
        case .network: return 330
        case .disk: return 360
        case .battery, .power: return 360
        case .fan, .connectedDevices: return 240
        }
    }

    /// Renders the section for an id, honoring its "show in panel" toggle. Each
    /// section self-hides when it has nothing to show, so the order is stable
    /// whether or not a section is currently populated.
    @ViewBuilder
    private func section(for id: PanelSectionID, collapsible: Bool = true) -> some View {
        switch id {
        case .keepAwake: KeepAwakeCard(collapsible: collapsible)
        case .home: HomeSection(collapsible: collapsible)
        case .brightness: if showBrightness { BrightnessSection(collapsible: collapsible) }
        case .wifi:
            if showWiFi, showsLiveContent {
                WiFiSection(collapsible: collapsible)
            }
        case .bluetooth:
            if showBluetooth, showsLiveContent {
                BluetoothSection(collapsible: collapsible)
            }
        case .mixer:
            if showMixer, showsLiveContent {
                mixerOrPrioritySection(collapsible: collapsible)
            }
        case .system:
            if showSystem, showsLiveContent {
                SystemSection(collapsible: collapsible) {
                    focusedSection = nil
                    selectedMetric = .connectedDevices
                }
            }
        case .network: if showNetwork, showsLiveContent { NetworkSection(collapsible: collapsible) }
        case .disk: if showDisk, showsLiveContent { DiskSection(collapsible: collapsible) }
        case .power: if showPower, showsLiveContent { PowerSection(collapsible: collapsible) }
        case .focus: FocusPanel(collapsible: collapsible)
        case .fanControl:
            if showFanControl, showsLiveContent {
                FanControlSection(collapsible: collapsible)
            }
        case .utilities: UtilitiesSection(collapsible: collapsible, startCleaning: startCleaning)
        case .controls: QuickControlsSection(collapsible: collapsible)
        case .toggles: QuickTogglesSection(collapsible: collapsible)
        case .wallpaper: if showWallpaper { WallpaperSection(collapsible: collapsible) }
        // Bento: menubar
        case .today: if showToday { TodaySection(collapsible: collapsible) }
        // Bento: refine
        case .overview:
            if let overviewFixture {
                PanelOverviewSection(collapsible: collapsible, model: PanelOverviewModel(fixedRows: overviewFixture))
            } else if showOverview, showsLiveContent {
                PanelOverviewSection(collapsible: collapsible)
            }
        // Bento: notes
        case .weather: if showWeather { WeatherSection(collapsible: collapsible) }
        }
    }

    /// Shows the full mixer when installed, or the priority lists on their own.
    @ViewBuilder
    private func mixerOrPrioritySection(collapsible: Bool) -> some View {
        if AppFeature.mixer.isAvailable {
            MixerSection(collapsible: collapsible)
        } else {
            AudioPrioritySection(collapsible: collapsible)
        }
    }

    /// The rule lives in PanelLayout; reading the @AppStorage values here is
    /// what keeps the tabs refreshing when Settings flips one of them.
    private func isSectionVisible(_ id: PanelSectionID) -> Bool {
        _ = (showKeepAwake, showBrightness, brightnessEnabled, showMixer, showSystem, showNetwork, showWiFi, showBluetooth,
             showDisk, showPower, showFanControl, showFocus, showUtilities, showControls, showToggles, showWallpaper, showHome,
             showToday, showOverview, showWeather) // Bento: menubar, refine, notes
        return PanelLayout.isVisibleInPanel(id)
    }

    // Bento: refine — labeled navigation: every tab shows its name, in group
    // order (glance · connections · tools · monitor), so nobody has to guess
    // what an icon is. One grid keeps every tab the same size
    // (`PanelNavigationSupport.grid`).
    private func sectionNavigation(width: CGFloat) -> some View {
        let grid = navigationGrid(width: width)
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: grid.columns), spacing: 2) {
            ForEach(grid.tabs) { id in navigationTab(id) }
        }
        .padding(4)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(notchSize != nil ? .black : PanelSurface.cardFill(for: colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(PanelSurface.border(for: colorScheme), lineWidth: 0.7)
        )
    }

    private func navigationTab(_ id: PanelSectionID) -> some View {
        let isActive = activeSection == id
        return Button {
            selectedSection = id
            focusedSection = id
        } label: {
            VStack(spacing: 3) {
                Image(systemName: id.symbolName)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(isActive || notchSize != nil ? AnyShapeStyle(.foreground) : AnyShapeStyle(id.accent))
                    .frame(height: 16)
                Text(id.tabTitle)
                    .font(.system(size: 9.5, weight: isActive ? .semibold : .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .padding(.horizontal, 1)
            .frame(maxWidth: .infinity)
            .frame(height: PanelMetrics.tabHeight)
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .animation(.easeOut(duration: 0.15), value: isActive)
        .buttonStyle(.plain)
        .focused($focusedSection, equals: id)
        // Bento: final — the active tab wears its own area's colour.
        .foregroundStyle(isActive
                         ? (notchSize != nil ? Color.white
                            : PanelVibrance.headerTint(id, colorScheme: colorScheme, island: false))
                         : Color.primary.opacity(0.78))
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(isActive ? navigationActiveFill(id) : Color.clear)
        )
        .help(id.title(l10n.s))
        .accessibilityLabel(id.title(l10n.s))
        .accessibilityAddTraits(isActive ? .isSelected : [])
        // Bento: pin — a tab with a menu bar readout drags onto the bar.
        .menuBarPinSource(MenuBarPinSupport.primaryPin(forSection: id.rawValue, isOffered: menuBarPins.isOffered),
                          extraPins: MenuBarPinSupport.pins(forSection: id.rawValue))
    }

    private func navigationActiveFill(_ id: PanelSectionID) -> Color {
        if notchSize != nil { return .black }
        return colorScheme == .light ? id.accent.opacity(0.15) : id.accent.opacity(0.22)
    }

    private func metricNavigationHeader(_ kind: MetricDetailKind) -> some View {
        HStack(spacing: 8) {
            Button {
                selectedMetric = nil
                selectedSection = kind.panelSection
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 24, height: 24)
                    .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(PanelSurface.cardFill(for: colorScheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(PanelSurface.border(for: colorScheme), lineWidth: 0.7)
            )

            Label(kind.title(l10n.s), systemImage: kind.symbolName)
                .font(.system(size: 12.5, weight: .semibold))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Starts cleaning mode and closes the panel so the lock overlay is the only
    /// thing on screen. The footer button and the right-click menu both call this.
    private func startCleaning() {
        // Close the panel first so, if activate() has to show the Accessibility
        // alert, it isn't stranded on top of the still-open panel.
        appDelegate()?.closePopover()
        CleaningModeManager.shared.activate()
    }

    /// Bento: final — Today, Weather and the Overview lead with the date or
    /// the weather themselves, so the header keeps just the mark there.
    private var header: some View {
        MenuPanelHeader(showsGlance: selectedMetric != nil || ![.today, .weather, .overview].contains(activeSection))
    }

    private var footer: some View {
        HStack(spacing: 8) {
            footerButton(l10n.s.panelSettings,
                         systemImage: "gearshape",
                         horizontalPadding: 7) {
                // Bento: settingslinks — what is on screen, not General.
                openSettings(footerSettingsDestination)
            }
            .help("Open Settings for \(settingsTitle ?? "this tool")")
            .contextMenu {
                Button("\(settingsTitle ?? "Tool") Settings…") { openSettings(footerSettingsDestination) }
                Button("General Settings…") { openSettings(FeatureSettingsDestination(.general)) }
            }

            footerButton(l10n.s.panelQuit,
                         systemImage: "power",
                         horizontalPadding: 7) {
                NSApp.terminate(nil)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 30)
        .padding(.top, 4)
    }

    // Bento: settingslinks — the hosted utility's own page, else the shown
    // tab's (or metric's) settings. A fresh request every time, so a window
    // already on that page still lands on the tab's section.
    private var footerSettingsDestination: FeatureSettingsDestination {
        PanelSectionID.settingsDestination(showing: selectedMetric?.panelSection ?? activeSection,
                                           hosting: PanelInteractionState.shared.hostedSettingsPage,
                                           isAvailable: { $0.isAvailable })
    }

    private func openSettings(_ destination: FeatureSettingsDestination) {
        SettingsRouter.shared.request(destination)
        appDelegate()?.openSettingsWindow()
    }

    /// The tab the footer's Settings button opens, or nil for a hosted tool.
    private var settingsTitle: String? {
        guard PanelInteractionState.shared.hostedSettingsPage == nil else { return nil }
        return (selectedMetric?.panelSection ?? activeSection).navigationTitle
    }

    private func footerButton(_ title: String, systemImage: String,
                              horizontalPadding: CGFloat = 8,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
                .truncationMode(.tail)
                .minimumScaleFactor(0.78)
                .labelStyle(.titleAndIcon)
                .padding(.horizontal, horizontalPadding)
                .frame(maxWidth: .infinity, minHeight: 28)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(notchSize != nil ? .black : PanelSurface.cardFill(for: colorScheme))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(PanelSurface.border(for: colorScheme), lineWidth: 0.8)
                )
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
    }
}

private struct MenuPanelHeader: View {
    var showsGlance = true
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = L10n.shared

    var body: some View {
        ZStack {
            BrandMark(width: 48, tint: markTint)
                .frame(height: 28)
                .accessibilityHidden(true)

            if !AppInfo.isBeta, showsGlance { // Bento: menubar, final
                PanelHeaderGlance().transition(.opacity)
            }

            if AppInfo.isBeta {
                HStack {
                    Text(l10n.s.betaBadgeLabel.uppercased())
                        .font(.system(size: 9, weight: .bold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.orange.opacity(0.18))
                        .foregroundStyle(.orange)
                        .clipShape(Capsule())

                    Spacer()

                    let feedback = FeatureStrings.feedback(l10n.language)
                    Menu {
                        IssueFormMenuItems(strings: feedback)
                    } label: {
                        Image(systemName: "bubble.left.and.text.bubble.right")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(4)
                            .contentShape(Rectangle())
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help(feedback.publicNote)
                    .accessibilityLabel(feedback.sectionTitle)
                    .accessibilityHint(feedback.publicNote)
                }
            }
        }
        .frame(height: 28)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity)
        .animation(.easeOut(duration: 0.2), value: showsGlance)
    }

    private var markTint: Color {
        colorScheme == .light ? Color(white: 0.03) : .white
    }
}

// MARK: - Overlay scroll container

/// A vertical scroll container that always uses an overlay scroller, so it never
/// reserves a legacy gutter on the right (which, when the system is set to always
/// show scroll bars, would push the fixed-width panel content off-center). The
/// content is pinned to the full width and reports its natural height back after
/// every layout pass, so the popover sizes itself to fit and only scrolls once the
/// content is taller than the screen.
private struct OverlayScrollView<Content: View>: NSViewRepresentable {
    @Binding var measuredHeight: CGFloat
    let content: Content

    init(measuredHeight: Binding<CGFloat>, @ViewBuilder content: () -> Content) {
        _measuredHeight = measuredHeight
        self.content = content()
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder

        let host = HeightReportingHostingView(rootView: content)
        host.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = host
        let clip = scroll.contentView
        NSLayoutConstraint.activate([
            host.topAnchor.constraint(equalTo: clip.topAnchor),
            host.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
            host.trailingAnchor.constraint(equalTo: clip.trailingAnchor),
            host.widthAnchor.constraint(equalTo: clip.widthAnchor),
        ])
        context.coordinator.host = host
        installReporter(on: host)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        scroll.scrollerStyle = .overlay
        guard let host = context.coordinator.host else { return }
        host.rootView = content
        installReporter(on: host)               // re-bind to the latest measuredHeight
        let h = host.fittingSize.height          // catch content changes with no new layout pass
        if h > 1, abs(h - measuredHeight) > 0.5 {
            DispatchQueue.main.async { measuredHeight = h }
        }
    }

    /// Wire the hosting view to report its natural height into `measuredHeight`
    /// after every AppKit layout pass — including the frames of a collapse/expand
    /// animation — so the popover tracks the real content height instead of a
    /// single stale reading taken when SwiftUI happened to re-run updateNSView.
    /// The 0.5pt guard also breaks the measure → resize → measure feedback loop.
    private func installReporter(on host: HeightReportingHostingView<Content>) {
        let binding = $measuredHeight
        host.onLayout = { [weak host] in
            guard let host else { return }
            let h = host.fittingSize.height
            guard h > 1, abs(h - binding.wrappedValue) > 0.5 else { return }
            DispatchQueue.main.async { binding.wrappedValue = h }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    final class Coordinator { var host: HeightReportingHostingView<Content>? }
}

/// Behind the content of a scroll view that outlives it: a different page starts at its top.
struct ScrollTopReset: NSViewRepresentable {
    let page: AnyHashable

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        guard context.coordinator.page != page else { return }
        context.coordinator.page = page
        guard let scroll = view.enclosingScrollView else { return }
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    final class Coordinator { var page: AnyHashable? }
}

/// An `NSHostingView` that fires `onLayout` after each AppKit layout pass. The
/// menu panel uses it because collapsing or expanding a section flips state inside
/// this view's own SwiftUI graph and never re-runs the surrounding `updateNSView`
/// — so the height has to be read from here, where the change actually lands.
private final class HeightReportingHostingView<Content: View>: NSHostingView<Content> {
    var onLayout: (() -> Void)?

    required init(rootView: Content) {
        super.init(rootView: rootView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        onLayout?()
    }
}

private struct MenuPanelHeightPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

private extension View {
    func reportHeight(_ height: Binding<CGFloat>) -> some View {
        background(
            GeometryReader { proxy in
                Color.clear.preference(key: MenuPanelHeightPreferenceKey.self,
                                       value: proxy.size.height)
            }
        )
        .onPreferenceChange(MenuPanelHeightPreferenceKey.self) { value in
            guard abs(value - height.wrappedValue) > 0.5 else { return }
            DispatchQueue.main.async {
                height.wrappedValue = value
            }
        }
    }
}

private extension UpdateService.State {
    var showsMenuPanelBanner: Bool {
        switch self {
        case .available, .downloading, .installing:
            return true
        default:
            return false
        }
    }
}

// MARK: - Update banner

/// Discreet "update available" row shown above everything when a newer release
/// is found. Tapping it installs the update (which quits and relaunches).
struct UpdateBanner: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var updates = UpdateService.shared

    var body: some View {
        switch updates.state {
        case let .available(version):
            let isBeta = UpdateServiceSupport.SemanticVersion(raw: version)?.isPrerelease ?? false
            let tintColor: Color = isBeta ? .orange : .accentColor

            Button {
                appDelegate()?.showUpdatePreview()
            } label: {
                HStack(spacing: 9) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(.white)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(l10n.s.updateBannerTitle)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white)
                        // The title above already says an update is waiting,
                        // so this line carries the version instead of saying
                        // the same words a second time.
                        Text("\(l10n.s.versionPrefix) \(version)")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.white.opacity(0.85))
                    }
                    Spacer()
                    Text(l10n.s.updateBannerAction)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(tintColor)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(.white))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(tintColor)
                )
            }
            .buttonStyle(.plain)
        case let .downloading(progress):
            progressRow(l10n.s.updateDownloading, fraction: progress)
        case .installing:
            progressRow(l10n.s.updateInstalling)
        default:
            EmptyView()
        }
    }

    /// With a known fraction the row shows a real bar and percentage; while
    /// the size is unknown (or for the install step) it keeps the spinner.
    private func progressRow(_ text: String, fraction: Double? = nil) -> some View {
        HStack(spacing: 8) {
            if fraction == nil {
                ProgressView().controlSize(.small)
            }
            Text(text).font(.system(size: 11.5, weight: .medium))
            if let fraction {
                ProgressView(value: fraction)
                    .controlSize(.small)
                    .frame(maxWidth: .infinity)
                Text("\(Int(fraction * 100))%")
                    .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(.secondary)
            } else {
                Spacer()
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.06))
        )
    }
}

// MARK: - Keep awake

struct KeepAwakeCard: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var awake = KeepAwakeManager.shared
    @ObservedObject private var permissions = Permissions.shared
    @AppStorage(DefaultsKey.defaultDuration) private var defaultDuration: Int = 0
    @AppStorage(DefaultsKey.keepAwakeAutoStart) private var keepAwakeAutoStart = false
    @AppStorage(DefaultsKey.keepAwakeAllowDisplaySleep) private var keepAwakeAllowDisplaySleep = false
    @AppStorage(DefaultsKey.keepAwakeExternalDisplay) private var keepAwakeExternalDisplay = false
    @AppStorage(DefaultsKey.keepAwakeConnectedToPower) private var keepAwakeConnectedToPower = false
    @AppStorage(DefaultsKey.keepAwakeRunningApps) private var keepAwakeRunningApps = false
    @AppStorage(DefaultsKey.keepAwakeAgents) private var keepAwakeAgents = false
    @AppStorage(DefaultsKey.keepAwakePauseWhenLocked) private var keepAwakePauseWhenLocked = false
    @AppStorage(DefaultsKey.keepAwakeIconTint) private var keepAwakeIconTint = KeepAwakeIconTint.orange.rawValue
    @AppStorage(DefaultsKey.keepAwakeActiveIcon) private var keepAwakeActiveIcon = KeepAwakeActiveIcon.bento.rawValue
    @AppStorage(DefaultsKey.keepAwakeMouseJiggleEnabled) private var keepAwakeMouseJiggle = false
    @AppStorage(DefaultsKey.keepAwakeMouseJiggleInterval) private var keepAwakeMouseJiggleInterval = 5
    @State private var automationExpanded = false
    /// The last started end time, which the popover opens on.
    @AppStorage(DefaultsKey.keepAwakeUntilTime) private var savedUntilTime = 0.0
    /// An edit not started yet; only starting saves it, so the switch keeps
    /// restarting the session that actually ran.
    @State private var untilDraft: Date?

    /// Only the hour and minute matter; `resolvedUntilDate` picks the next one.
    private var untilTime: Binding<Date> {
        Binding(
            get: {
                untilDraft ?? (savedUntilTime > 0 ? Date(timeIntervalSinceReferenceDate: savedUntilTime)
                    : Date().addingTimeInterval(3600))
            },
            set: { untilDraft = $0 }
        )
    }
    var collapsible = true

    var body: some View {
        // The collapsible header supplies the "Keep awake" title, so the card's
        // first row is just the live status and the on/off switch.
        PanelSection(.keepAwake, title: l10n.s.keepAwakeTitle, collapsible: collapsible) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    if awake.isActive, awake.endDate != nil {
                        // Beside the extend chips a narrow panel has no room for the
                        // status; the highlighted chip already shows the countdown
                        // or the end time.
                        ViewThatFits(in: .horizontal) {
                            statusLine.fixedSize()
                            Color.clear.frame(width: 0, height: 0)
                        }
                        Spacer(minLength: 4)
                        HStack(spacing: 4) {
                            ForEach([15, 30, 60], id: \.self) { minutes in
                                Button("+" + DurationPicker.shortTitle(for: minutes, l10n.s, l10n.language)) {
                                    awake.extend(minutes: minutes)
                                }
                                .buttonStyle(KeepAwakeChipStyle())
                                .fixedSize()
                            }
                        }
                    } else {
                        // Without the extend chips a long status, such as the
                        // conditions of an automatic session, wraps instead.
                        statusLine
                        Spacer(minLength: 4)
                    }
                    Toggle(l10n.s.keepAwakeTitle, isOn: activeBinding)
                        .toggleStyle(.switch)
                        .labelsHidden()
                }

                // One click starts (or switches) a session; clicking the
                // highlighted chip stops it. The switch reuses the last pick.
                // The menu bar panel is narrower than the island, so the row
                // folds into two rows of four when a single row would truncate.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 4) {
                        ForEach(DurationPicker.choices, id: \.self, content: durationChip)
                        untilChip
                    }
                    VStack(spacing: 4) {
                        HStack(spacing: 4) {
                            ForEach(DurationPicker.choices.prefix(4), id: \.self, content: durationChip)
                        }
                        HStack(spacing: 4) {
                            ForEach(DurationPicker.choices.dropFirst(4), id: \.self, content: durationChip)
                            untilChip
                        }
                    }
                }

                // Shown in both states so starting or stopping never changes
                // the card's height (the panel would jump). Battery protection
                // ends a session the moment it starts, so say why a chip
                // seems to do nothing.
                TimelineView(.periodic(from: .now, by: 30)) { _ in
                    if let percent = awake.batteryProtectionPercent() {
                        Label(batteryNote(percent), systemImage: "battery.25percent")
                            .font(.system(size: 10))
                            .foregroundStyle(.orange)
                    } else {
                        Text(chipHint)
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                    }
                }

                optionsDisclosure

                Divider()

                optionRow(title: l10n.s.clamshellTitle,
                          caption: clamshellCaption,
                          isOn: $awake.clamshellPreferred,
                          disabled: awake.clamshellSetupInProgress,
                          captionIsError: awake.clamshellSetupFailed)
            }
            .panelCard()
        }
        .onAppear {
            defaultDuration = Defaults.sanitizedDefaultDuration(defaultDuration)
            keepAwakeIconTint = Defaults.sanitizedKeepAwakeIconTint(keepAwakeIconTint).rawValue
            keepAwakeActiveIcon = Defaults.sanitizedKeepAwakeActiveIcon(keepAwakeActiveIcon).rawValue
            keepAwakeMouseJiggleInterval = Defaults.sanitizedKeepAwakeMouseJiggleInterval(keepAwakeMouseJiggleInterval)
        }
    }

    private var optionsDisclosure: some View {
        PanelOptionsDisclosure {
            KeepAwakeIconPicker(iconValue: $keepAwakeActiveIcon,
                                tintValue: $keepAwakeIconTint,
                                compact: true)
            compactOptionToggle(
                icon: "display",
                title: displaySleepStrings.allowDisplaySleep,
                isOn: $keepAwakeAllowDisplaySleep
            )
            compactOptionToggle(
                icon: "play.circle",
                title: l10n.s.keepAwakeAutoStart,
                isOn: $keepAwakeAutoStart
            )
            automationDisclosure
            compactOptionToggle(
                icon: "cursorarrow.motionlines",
                title: l10n.s.keepAwakeMouseJiggle,
                isOn: $keepAwakeMouseJiggle,
                errorText: mouseJiggleNeedsAccessibility ? mouseJiggleCaption : nil
            )
            if keepAwakeMouseJiggle {
                mouseJiggleIntervalRow
                if mouseJiggleNeedsAccessibility {
                    Button(l10n.s.permissionRequest) {
                        grantAccessibility()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
    }

    private var automationDisclosure: some View {
        VStack(alignment: .leading, spacing: 7) {
            Button {
                automationExpanded.toggle()
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 15)
                    Text(automationStrings.automationSection)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    automationSummaryBadges
                    Image(systemName: automationExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if automationExpanded {
                VStack(alignment: .leading, spacing: 8) {
                    KeepAwakeAutomationEditor(compact: true)
                    compactOptionToggle(
                        icon: "lock.fill",
                        title: automationStrings.pauseWhenLockedToggle,
                        isOn: $keepAwakePauseWhenLocked
                    )
                }
                .padding(.leading, 22)
            }
        }
    }

    @ViewBuilder
    private var automationSummaryBadges: some View {
        if !keepAwakeExternalDisplay,
           !keepAwakeConnectedToPower,
           !keepAwakeRunningApps,
           !keepAwakeAgents,
           !keepAwakePauseWhenLocked {
            Text(automationStrings.automationOff)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(.tertiary)
        } else {
            HStack(spacing: 4) {
                if keepAwakeExternalDisplay {
                    automationSystemBadge("display")
                }
                if keepAwakeConnectedToPower {
                    automationSystemBadge("powerplug.fill")
                }
                if keepAwakeRunningApps {
                    automationSystemBadge("app.fill")
                }
                if keepAwakeAgents {
                    automationSystemBadge(KeepAwakeAgents.symbol)
                }
                if keepAwakePauseWhenLocked {
                    automationSystemBadge("lock.fill")
                }
            }
        }
    }

    private func automationSystemBadge(_ icon: String) -> some View {
        Image(systemName: icon)
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(Color.accentColor)
            .frame(width: 17, height: 17)
            .background(Circle().fill(Color.accentColor.opacity(0.12)))
    }

    private func compactOptionToggle(icon: String,
                                     title: String,
                                     isOn: Binding<Bool>,
                                     errorText: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 15)
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Toggle(title, isOn: isOn)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .labelsHidden()
            }
            if let errorText {
                Text(errorText)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.red)
                    .padding(.leading, 22)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var mouseJiggleIntervalRow: some View {
        HStack(spacing: 8) {
            Text(l10n.s.keepAwakeMouseJiggleInterval)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            KeepAwakeMouseJiggleIntervalPicker(selection: $keepAwakeMouseJiggleInterval)
        }
    }

    private var mouseJiggleNeedsAccessibility: Bool {
        keepAwakeMouseJiggle && !permissions.accessibility
    }

    private var mouseJiggleCaption: String {
        mouseJiggleNeedsAccessibility
            ? "\(l10n.s.permissionRequired): \(l10n.s.permissionAccessibility)"
            : l10n.s.keepAwakeMouseJiggleCaption
    }

    private var statusLine: some View {
        Group {
            if awake.isActive {
                if awake.sessionTrigger == .automation {
                    Text(awake.automationStatus)
                } else if let end = awake.endDate {
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        Text("\(l10n.s.keepAwakeEndsIn) \(Self.remainingText(until: end))")
                    }
                } else {
                    Text(l10n.s.keepAwakeUntilDisabled)
                }
            } else {
                Text(l10n.s.keepAwakeNormalRules)
            }
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
    }

    private func durationChip(_ minutes: Int) -> some View {
        let selected = showsSessionPick && awake.sessionMinutes == minutes
        return Button {
            if selected {
                awake.toggle()
            } else {
                awake.activate(minutes: minutes)
            }
        } label: {
            // Every timed chip reserves "0:00:00", so ViewThatFits measures the
            // countdown and neither a start nor an extend can overflow the row.
            ZStack {
                Text(DurationPicker.shortTitle(for: minutes, l10n.s, l10n.language))
                if minutes > 0 {
                    Text("0:00:00").hidden()
                }
            }
                .opacity(selected && awake.endDate != nil ? 0 : 1)
                .overlay {
                    if selected, let end = awake.endDate {
                        TimelineView(.periodic(from: .now, by: 1)) { _ in
                            Text(Self.countdownText(until: end))
                                .fixedSize()
                        }
                    }
                }
        }
        .buttonStyle(KeepAwakeChipStyle(isSelected: selected))
        .accessibilityLabel(DurationPicker.title(for: minutes, l10n.s))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var untilChip: some View {
        KeepAwakeEndTimePicker(selection: untilTime,
                               activeEnd: showsSessionPick && awake.sessionMinutes == nil ? awake.endDate : nil,
                               onStop: { awake.toggle() }) {
            awake.activate(until: KeepAwakeAutomationSupport.resolvedUntilDate(picked: untilTime.wrappedValue, now: Date()))
            untilDraft = nil
        }
    }

    private var showsSessionPick: Bool {
        awake.isActive && awake.sessionTrigger != .automation
    }

    /// "58:12" or "1:05:12" for the highlighted chip.
    static func countdownText(until end: Date) -> String {
        let total = max(0, Int(end.timeIntervalSinceNow))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, seconds)
            : String(format: "%d:%02d", minutes, seconds)
    }

    private func batteryNote(_ percent: Int) -> String {
        switch l10n.language {
        case .enUS: return "Battery at \(percent)%. Plug in or lower the battery limit to start"
        }
    }

    private var chipHint: String {
        switch l10n.language {
        case .enUS: return "Click a chip to start. Click it again to stop"
        }
    }

    private var automationStrings: KeepAwakeAutomationStrings {
        FeatureStrings.keepAwakeAutomation(l10n.language)
    }

    private var displaySleepStrings: KeepAwakeDisplaySleepStrings {
        FeatureStrings.keepAwakeDisplaySleep(l10n.language)
    }

    private var clamshellCaption: String {
        if awake.clamshellSetupInProgress {
            return l10n.s.configuring
        }
        if awake.clamshellSetupFailed {
            return l10n.s.sudoersFailed
        }
        if awake.clamshellActive {
            return l10n.s.clamshellOnCaption
        }
        if awake.clamshellPreferred {
            return l10n.s.clamshellNeedsSession
        }
        return awake.passwordlessClamshell ? l10n.s.clamshellReady : l10n.s.clamshellNeedsPassword
    }

    private var activeBinding: Binding<Bool> {
        Binding(
            get: { awake.isActive },
            set: { on in
                if on {
                    awake.startLastPick()
                } else if awake.isActive {
                    awake.toggle()
                }
            }
        )
    }

    private func grantAccessibility() {
        Permissions.shared.requestAccessibility()
        Permissions.shared.openAccessibilitySettings()
    }

    private func optionRow(title: String,
                           caption: String?,
                           isOn: Binding<Bool>,
                           disabled: Bool,
                           captionIsError: Bool = false) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 12))
                if let caption {
                    Text(caption)
                        .font(.system(size: 10))
                        .foregroundStyle(captionIsError ? Color.red : Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Spacer(minLength: 8)
            Toggle(title, isOn: isOn)
                .toggleStyle(.switch)
                .controlSize(.mini)
                .labelsHidden()
                .disabled(disabled)
        }
    }

    /// "1 h 05 min" style countdown, shared with the Energy page's status line.
    static func remainingText(until end: Date) -> String {
        let total = max(0, Int(end.timeIntervalSinceNow))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        if hours > 0 { return String(format: "%d h %02d min", hours, minutes) }
        if minutes > 0 { return String(format: "%d min %02d s", minutes, seconds) }
        return "\(seconds) s"
    }
}

/// Session durations shared by the panel chips and Settings.
enum DurationPicker {
    /// The offered durations in minutes; 0 keeps the session open until it
    /// is switched off.
    static let choices = [15, 30, 60, 120, 240, 480, 0]

    static func title(for minutes: Int, _ s: Strings) -> String {
        switch minutes {
        case 15: return s.minutes15
        case 30: return s.minutes30
        case 60: return s.hour1
        case 120: return s.hours2
        case 240: return s.hours4
        case 480: return s.hours8
        default: return s.indefinite
        }
    }

    /// Chip-sized label ("15m", "1h" in English), localized by Foundation.
    static func shortTitle(for minutes: Int, _ s: Strings, _ language: AppLanguage) -> String {
        guard minutes > 0 else { return "∞" }
        let formatter = DateComponentsFormatter()
        var calendar = Calendar.current
        calendar.locale = Locale(identifier: language.rawValue)
        formatter.calendar = calendar
        formatter.unitsStyle = .abbreviated
        formatter.allowedUnits = [.hour, .minute]
        return formatter.string(from: TimeInterval(minutes * 60)) ?? title(for: minutes, s)
    }
}

/// Capsule chip used for the Keep awake presets and extensions.
struct KeepAwakeChipStyle: ButtonStyle {
    var isSelected = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11, weight: .medium))
            .monospacedDigit()
            .lineLimit(1)
            .foregroundStyle(isSelected ? Color.white : Color.primary)
            .padding(.horizontal, 8)
            .frame(minHeight: 22)
            .frame(maxWidth: .infinity)
            .background(Capsule().fill(isSelected
                ? Color.accentColor.opacity(configuration.isPressed ? 0.8 : 1)
                : Color.primary.opacity(configuration.isPressed ? 0.16 : 0.07)))
            .contentShape(Capsule())
    }
}

struct KeepAwakeMouseJiggleIntervalPicker: View {
    @Binding var selection: Int

    var body: some View {
        Picker("", selection: $selection) {
            ForEach(Defaults.allowedKeepAwakeMouseJiggleIntervals, id: \.self) { minutes in
                Text(Self.label(for: minutes)).tag(minutes)
            }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .controlSize(.small)
        .fixedSize()
    }

    static func label(for minutes: Int) -> String {
        "\(minutes) min"
    }
}
