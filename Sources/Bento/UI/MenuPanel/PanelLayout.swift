// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI
import UniformTypeIdentifiers

protocol PanelOrderItem: RawRepresentable, CaseIterable, Hashable where RawValue == String {}

/// The menu panel's sections. Raw values are persisted in the saved order and collapsed set.
enum PanelSectionID: String, CaseIterable, Identifiable, Hashable {
    case keepAwake, focus, brightness, mixer, wifi, bluetooth, system, network, disk, power, fanControl, utilities, controls,
         toggles, wallpaper, home
    // Bento: menubar
    case today
    // Bento: refine
    case overview
    // Bento: notes
    case weather

    var id: String { rawValue }

    /// Localized display name, reused from the existing section titles.
    func title(_ s: Strings) -> String {
        switch self {
        case .keepAwake: return s.keepAwakeTitle
        case .home: return "Home & Routines"
        case .brightness: return FeatureStrings.brightness(L10n.shared.language).pageTitle
        case .mixer: return FeatureStrings.connectionPanels(L10n.shared.language).sound
        case .wifi: return FeatureStrings.connectionPanels(L10n.shared.language).wifi
        case .bluetooth: return FeatureStrings.connectionPanels(L10n.shared.language).bluetooth
        case .system: return s.systemSection
        case .network: return s.networkSection
        case .disk: return s.diskSection
        case .power: return s.powerSection
        case .focus: return "Focus"
        case .fanControl: return FeatureStrings.fanControl(L10n.shared.language).title
        case .utilities: return s.utilitiesSection
        case .controls: return s.quickControlsSection
        case .toggles: return FeatureStrings.quickToggles(L10n.shared.language).pageTitle
        case .wallpaper: return FeatureStrings.wallpaper(L10n.shared.language).pageTitle
        // Bento: menubar
        case .today: return FeatureStrings.menuBar(L10n.shared.language).todayTitle
        // Bento: refine
        case .overview: return "Overview"
        // Bento: notes
        case .weather: return FeatureStrings.menuBar(L10n.shared.language).weatherTitle
        }
    }

    /// Bento: refine — the short name the labeled navigation shows under
    /// the panel header; the full title stays for headers and Settings.
    var navigationTitle: String {
        switch self {
        case .keepAwake: return "Keep Awake"
        case .home: return "Home"
        case .brightness: return "Displays"
        case .mixer: return "Sound"
        case .wifi: return "Wi-Fi"
        case .bluetooth: return "Bluetooth"
        case .system: return "System"
        case .network: return "Network"
        case .disk: return "Disk"
        case .power: return "Battery"
        case .focus: return "Focus"
        case .fanControl: return "Fans"
        case .utilities: return "Utilities"
        case .controls: return "Controls"
        case .toggles: return "Toggles"
        case .wallpaper: return "Wallpaper"
        case .today: return "Today"
        case .overview: return "Overview"
        case .weather: return "Weather"
        }
    }

    /// The one name too long for seven tabs across the panel; shrunk to fit,
    /// it was the odd one out.
    var tabTitle: String { self == .keepAwake ? "Awake" : navigationTitle }

    var symbolName: String {
        switch self {
        case .keepAwake: return "moon.zzz.fill"
        case .home: return "house.and.flag"
        case .brightness: return "display.2"
        case .mixer: return "speaker.wave.2"
        case .wifi: return "wifi"
        case .bluetooth: return "wave.3.right"
        case .system: return "cpu"
        case .network: return "network"
        case .disk: return "internaldrive"
        case .power: return "bolt.fill"
        case .focus: return AppFeature.focus.symbolName
        case .fanControl: return "fanblades.fill"
        case .utilities: return "wrench.and.screwdriver.fill"
        case .controls: return "switch.2"
        case .toggles: return "togglepower"
        case .wallpaper: return "photo.on.rectangle"
        // Bento: menubar
        case .today: return "calendar"
        // Bento: refine
        case .overview: return "square.grid.2x2"
        // Bento: notes
        case .weather: return "cloud.sun.fill"
        }
    }

    /// The UserDefaults key that controls whether this section shows in the panel.
    var visibilityKey: String {
        switch self {
        case .keepAwake: return DefaultsKey.panelShowKeepAwake
        case .home: return DefaultsKey.panelShowHome
        case .brightness: return DefaultsKey.panelShowBrightness
        case .mixer: return DefaultsKey.monitorShowMixer
        case .wifi: return DefaultsKey.panelShowWiFi
        case .bluetooth: return DefaultsKey.panelShowBluetooth
        case .system: return DefaultsKey.monitorShowSystem
        case .network: return DefaultsKey.monitorShowNetwork
        case .disk: return DefaultsKey.monitorShowDisk
        case .power: return DefaultsKey.monitorShowPower
        case .focus: return DefaultsKey.panelShowFocus
        case .fanControl: return DefaultsKey.panelShowFanControl
        case .utilities: return DefaultsKey.panelShowUtilities
        case .controls: return DefaultsKey.panelShowControls
        case .toggles: return DefaultsKey.panelShowToggles
        case .wallpaper: return DefaultsKey.panelShowWallpaper
        // Bento: menubar
        case .today: return DefaultsKey.panelShowToday
        // Bento: refine
        case .overview: return DefaultsKey.panelShowOverview
        // Bento: notes
        case .weather: return DefaultsKey.panelShowWeather
        }
    }

    /// Installed sections show by default and remain individually hideable.
    var shownByDefault: Bool { true }

    /// Hub features that keep this section alive; with all off it leaves the panel (its key is kept).
    var featureGate: [AppFeature] {
        switch self {
        case .keepAwake: return [.keepAwake]
        case .home: return [.homeRoutines, .autoClicker]
        case .brightness: return [.brightness]
        case .mixer: return [.mixer, .audioPriority]
        case .wifi: return [.wifiPanel]
        case .bluetooth: return [.bluetoothPanel]
        case .system: return [.monitorCPU, .monitorGPU, .monitorMemory, .connectedDevices]
        case .network: return [.monitorNetwork]
        case .disk: return [.monitorDisk]
        case .power: return [.monitorPower]
        case .focus: return [.focus]
        case .fanControl: return [.fanControl]
        case .utilities: return [.quickLauncher, .cleaner, .homebrew, .appUpdates, .mediaTools,
                                 .clipboardHistory,
                                 .windowLayout, .uninstaller, .urlCleaner, .cleaningMode, .screenOCR,
                                 .colorPicker, .screenshot, .screenRecorder,
                                 .cameraPreview, .scratchpad, .commandBar, .portManager, .fileTools, .recall, .agentUsage]
        case .controls: return [.scrollInverter, .smoothScroll, .linearScroll, .focusFollowsMouse, .mouseAcceleration, .mouseNavigation, .mouseButtonShortcuts, .switcher,
                                .finderCutPaste, .autoQuit,
                                .shelf, .windowMaximizer, .dockPreview, .keyboardDebounce, .dockClick, .spacesOrder,
                                .middleClick, .textSnippets, .superKey, .radialMenu, .mouseClickDebounce, .notch]
        case .toggles: return [.quickToggles, .micMute, .quitApps]
        case .wallpaper: return [.wallpaper]
        // Bento: menubar
        case .today: return [.menuBarClock]
        // Bento: refine — the Overview summarizes the other tabs; it is not
        // a feature of its own and is always installed.
        case .overview: return []
        // Bento: notes — the clock feature's third part, as in Settings.
        case .weather: return [.menuBarClock]
        }
    }

    var isAvailable: Bool { self == .overview || featureGate.contains(where: \.isAvailable) }

    /// Bento: settingslinks — where the panel's Settings button goes while
    /// this tab is showing: the tab's own feature settings, never General.
    var settingsDestination: FeatureSettingsDestination {
        settingsDestination(isAvailable: { _ in true })
    }

    /// The settings of the tab's first installed feature, in `featureGate` order.
    func settingsDestination(isAvailable: (AppFeature) -> Bool) -> FeatureSettingsDestination {
        switch self {
        case .keepAwake, .focus, .brightness, .mixer, .wifi, .bluetooth, .system, .network, .disk, .power,
             .fanControl, .home, .toggles, .wallpaper:
            let gate = featureGate
            return (gate.first(where: isAvailable) ?? gate.first)?.settingsDestination
                ?? FeatureSettingsDestination(.features)
        // Utilities and Controls hold many tools; the Features page lists
        // each one with its switch and a link to its own settings.
        case .utilities, .controls: return FeatureSettingsDestination(.features)
        case .today: return FeatureSettingsDestination(.menuBar, sectionAnchor: .menuBarToday)
        // The Overview summarizes the panel itself, which is arranged here.
        case .overview: return FeatureSettingsDestination(.general, sectionAnchor: .panelConfiguration)
        // Bento: notes
        case .weather: return FeatureSettingsDestination(.menuBar, sectionAnchor: .menuBarWeather)
        }
    }

    /// Bento: settingslinks — the tab's settings, or the page of the tool
    /// it is hosting in its place (a hosted Cleaner, Uninstaller and so on).
    static func settingsDestination(showing section: PanelSectionID,
                                    hosting hosted: FeatureSettingsDestination? = nil,
                                    isAvailable: (AppFeature) -> Bool = { _ in true })
        -> FeatureSettingsDestination {
        hosted ?? section.settingsDestination(isAvailable: isAvailable)
    }
}

/// Persisted panel layout: comma-joined section order and collapsed set. Sections missing from
/// a saved order are slotted back in, so one can never disappear.
enum PanelLayout {
    private static var defaults: UserDefaults { .standard }

    /// The sections in display order: the user's saved order first, then any not
    /// yet listed, in their canonical order.
    static var order: [PanelSectionID] {
        let saved = (defaults.string(forKey: DefaultsKey.panelSectionOrder) ?? "")
            .split(separator: ",")
            .compactMap { PanelSectionID(rawValue: String($0)) }
        var seen = Set<PanelSectionID>()
        var result: [PanelSectionID] = []
        for id in saved where seen.insert(id).inserted { result.append(id) }
        // Bento: menubar — a missing section slots in after its nearest canonical predecessor.
        for id in canonicalSections where seen.insert(id).inserted {
            result.insert(id, at: insertionIndex(for: id, in: result))
        }
        return result
    }

    // Bento: menubar — canonical tab order for a fresh install (docs/PANEL.md), as raw values so
    // unmerged tabs can be named; unknown ones are skipped.
    static let canonicalOrder: [String] = [
        "overview", // Bento: refine
        "today", "weather", "focus", "keepAwake", "mixer", "wifi", "bluetooth", "power", "brightness",
        "home", "system", "network", "disk", "fanControl", "utilities", "controls", "toggles",
        "wallpaper",
    ]

    static var canonicalSections: [PanelSectionID] {
        let listed = canonicalOrder.compactMap(PanelSectionID.init(rawValue:))
        return listed + PanelSectionID.allCases.filter { !listed.contains($0) }
    }

    /// Right after the closest canonically preceding section present in `order`, or first.
    static func insertionIndex(for id: PanelSectionID, in order: [PanelSectionID]) -> Int {
        let canonical = canonicalSections
        guard let position = canonical.firstIndex(of: id) else { return order.count }
        for predecessor in canonical[..<position].reversed() {
            if let index = order.firstIndex(of: predecessor) { return index + 1 }
        }
        return 0
    }

    /// Bento: menubar — tabs per strip row: one row up to 10, then rows
    /// split evenly (17 tabs → 9 + 8) so no icon gets narrower than ~30 pt.
    static func tabsPerRow(_ count: Int) -> Int {
        PanelTabStripSupport.tabsPerRow(count)
    }

    static func setOrder(_ ids: [PanelSectionID]) {
        defaults.set(ids.map(\.rawValue).joined(separator: ","), forKey: DefaultsKey.panelSectionOrder)
    }

    static func itemOrder<Item: PanelOrderItem>(_ type: Item.Type, key: String) -> [Item] {
        let defaultOrder = type.allCases.map(\.rawValue)
        let raw = defaults.string(forKey: key) ?? ""
        return Defaults.sanitizedPanelItemOrder(raw, defaultOrder: defaultOrder).compactMap(Item.init(rawValue:))
    }

    static func setItemOrder<Item: PanelOrderItem>(_ ids: [Item], key: String) {
        defaults.set(ids.map(\.rawValue).joined(separator: ","), forKey: key)
    }

    /// An order people change by dragging: `items` as shown now, saved under `key`.
    static func orderBinding<Item: PanelOrderItem>(_ items: @autoclosure @escaping () -> [Item],
                                                   key: String) -> Binding<[Item]> {
        Binding(get: items) { setItemOrder($0, key: key) }
    }

    static func resetItemOrder(key: String) {
        defaults.removeObject(forKey: key)
    }

    static func isShown(_ id: PanelSectionID) -> Bool {
        defaults.object(forKey: id.visibilityKey) as? Bool ?? id.shownByDefault
    }

    /// Whether the section earns a tab right now (brightness must also be on); shared with the
    /// Settings preview.
    static func isVisibleInPanel(_ id: PanelSectionID) -> Bool {
        guard id.isAvailable, isShown(id) else { return false }
        return id != .brightness || defaults.bool(forKey: DefaultsKey.brightnessControlEnabled)
    }

    static func isCollapsed(_ id: PanelSectionID) -> Bool {
        collapsedSet().contains(id.rawValue)
    }

    static func setCollapsed(_ collapsed: Bool, for id: PanelSectionID) {
        var set = collapsedSet()
        if collapsed { set.insert(id.rawValue) } else { set.remove(id.rawValue) }
        defaults.set(set.sorted().joined(separator: ","), forKey: DefaultsKey.panelCollapsedSections)
    }

    private static func collapsedSet() -> Set<String> {
        Set((defaults.string(forKey: DefaultsKey.panelCollapsedSections) ?? "")
            .split(separator: ",").map(String.init))
    }
}

/// A major panel section whose header toggles a persisted collapsed state.
struct PanelSection<Content: View>: View {
    @ObservedObject private var l10n = L10n.shared
    private let id: PanelSectionID
    private let title: String
    private let collapsible: Bool
    private let supportsEditing: Bool
    private let editButtonVisible: Bool
    private let resetAction: (() -> Void)?
    private let content: (Bool) -> Content
    @State private var collapsed: Bool
    @State private var editing = false

    init(_ id: PanelSectionID, title: String, collapsible: Bool = true,
         @ViewBuilder content: @escaping () -> Content) {
        self.id = id
        self.title = title
        self.collapsible = collapsible
        self.supportsEditing = false
        self.editButtonVisible = false
        self.resetAction = nil
        self.content = { _ in content() }
        _collapsed = State(initialValue: PanelLayout.isCollapsed(id))
    }

    init(_ id: PanelSectionID, title: String, collapsible: Bool = true,
         supportsEditing: Bool,
         editButtonVisible: Bool = true,
         resetAction: (() -> Void)? = nil,
         @ViewBuilder content: @escaping (Bool) -> Content) {
        self.id = id
        self.title = title
        self.collapsible = collapsible
        self.supportsEditing = supportsEditing
        self.editButtonVisible = editButtonVisible
        self.resetAction = resetAction
        self.content = content
        _collapsed = State(initialValue: PanelLayout.isCollapsed(id))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header

            if !collapsible || !collapsed {
                content(isEditing)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            if collapsible {
                Button(action: toggle) {
                    HStack(spacing: 6) {
                        PanelSectionHeaderTitle(id: id, title: title) // Bento: pin
                        Spacer(minLength: 0)
                        collapseIcon
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                PanelSectionHeaderTitle(id: id, title: title) // Bento: pin
                Spacer(minLength: 0)
            }
            if supportsEditing {
                if isEditing, let resetAction {
                    resetButton(resetAction)
                        .opacity(editButtonVisible ? 1 : 0)
                        .disabled(!editButtonVisible)
                        .accessibilityHidden(!editButtonVisible)
                }
                editButton
                    .opacity(editButtonVisible ? 1 : 0)
                    .disabled(!editButtonVisible)
                    .accessibilityHidden(!editButtonVisible)
            }
        }
    }

    private var collapseIcon: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(.tertiary)
            .rotationEffect(.degrees(collapsed ? 0 : 90))
    }

    private var editButton: some View {
        Button(action: toggleEditing) {
            if isEditing {
                Label("OK", systemImage: "checkmark")
                    .font(.system(size: 10.5, weight: .bold))
                    .labelStyle(.titleAndIcon)
                    .padding(.horizontal, 8)
                    .frame(height: 24)
                    .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            } else {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 22, height: 18)
                    .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(isEditing ? Color.white : Color.secondary)
        .background(
            RoundedRectangle(cornerRadius: isEditing ? 8 : 6, style: .continuous)
                .fill(isEditing ? Color.accentColor : Color.clear)
        )
        .help(isEditing ? l10n.s.uninstallerDoneTitle : l10n.s.menuEdit)
    }

    private func resetButton(_ action: @escaping () -> Void) -> some View {
        Button {
            action()
        } label: {
            Image(systemName: "arrow.counterclockwise")
                .font(.system(size: 10.5, weight: .semibold))
                .frame(width: 22, height: 22)
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.primary.opacity(0.07))
        )
        .help(l10n.s.mixerOutputDefault)
    }

    private var isEditing: Bool { supportsEditing && editButtonVisible && editing }

    private func toggleEditing() {
        if collapsed {
            collapsed = false
            PanelLayout.setCollapsed(false, for: id)
        }
        editing.toggle()
    }

    private func toggle() {
        collapsed.toggle()
        PanelLayout.setCollapsed(collapsed, for: id)
    }
}

struct PanelDragHandle: View {
    var body: some View {
        Image(systemName: "line.3.horizontal")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.tertiary)
            .frame(width: PanelRowMetrics.dragHandleWidth, height: 22)
            .contentShape(Rectangle())
            .help(L10n.shared.s.monitorOrderHint)
    }
}

/// The blocks of a panel card with a line between them, each with a handle to
/// drag it into another place while the card is being edited.
struct PanelBlockList<Block: PanelOrderItem, Content: View>: View {
    let blocks: [Block]
    let editing: Bool
    /// Whether the first block follows other content in the card.
    var dividesFirst = false
    @Binding var order: [Block]
    @ViewBuilder let content: (Block) -> Content
    @State private var dragging: Block?

    var body: some View {
        ForEach(Array(blocks.enumerated()), id: \.element) { index, block in
            if dividesFirst || index > 0 { Divider() }
            PanelReorderableItem(item: block, isEnabled: editing, order: $order, dragging: $dragging) {
                HStack(alignment: .top, spacing: 8) {
                    if editing { PanelDragHandle() }
                    content(block)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}

/// The fold-out at the end of a panel card, for the options needed less often.
struct PanelOptionsDisclosure<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @ObservedObject private var l10n = L10n.shared
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                expanded.toggle()
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 12)
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                    Text(l10n.s.keepAwakeOptions)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded {
                VStack(alignment: .leading, spacing: 8, content: content)
                    .padding(.leading, 19)
            }
        }
    }
}

struct PanelReorderableItem<Item: PanelOrderItem, Content: View>: View {
    let item: Item
    var isEnabled = true
    /// A dragged row inside a `PanelRowGroup` gets a card for its preview.
    var previewsAsCard = false
    @Binding var order: [Item]
    @Binding var dragging: Item?
    let content: () -> Content

    var body: some View {
        if isEnabled {
            draggableContent
                .onDrop(of: [UTType.text], delegate: PanelItemDropDelegate(item: item,
                                                                           order: $order,
                                                                           dragging: $dragging))
        } else {
            content()
        }
    }

    @ViewBuilder
    private var draggableContent: some View {
        if previewsAsCard {
            content()
                .onDrag(itemProvider) {
                    content()
                        .frame(minWidth: 220, alignment: .leading)
                        .panelCard(interactive: false, padded: false)
                }
        } else {
            content()
                .onDrag(itemProvider)
        }
    }

    private func itemProvider() -> NSItemProvider {
        dragging = item
        return NSItemProvider(object: item.rawValue as NSString)
    }
}

private struct PanelItemDropDelegate<Item: PanelOrderItem>: DropDelegate {
    let item: Item
    @Binding var order: [Item]
    @Binding var dragging: Item?

    func dropEntered(info: DropInfo) {
        guard let dragging, dragging != item,
              let from = order.firstIndex(of: dragging),
              let to = order.firstIndex(of: item) else { return }
        order.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
    }

    func performDrop(info: DropInfo) -> Bool {
        dragging = nil
        return true
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }
}

struct PanelInlineHideButton: View {
    @ObservedObject private var l10n = L10n.shared
    @Binding var isVisible: Bool

    var body: some View {
        Button {
            isVisible.toggle()
        } label: {
            Image(systemName: isVisible ? "eye.slash.fill" : "eye.fill")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(isVisible ? Color.secondary : Color.accentColor)
                .frame(width: 24, height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill((isVisible ? Color.primary : Color.accentColor).opacity(0.10))
                )
        }
        .buttonStyle(.plain)
        .help(isVisible ? l10n.s.panelHideItem : l10n.s.panelShowItem)
        .accessibilityLabel(isVisible ? l10n.s.panelHideItem : l10n.s.panelShowItem)
    }
}

struct PanelHiddenBadge: View {
    @ObservedObject private var l10n = L10n.shared

    var body: some View {
        Label(l10n.s.panelHiddenItem, systemImage: "eye.slash.fill")
            .font(.system(size: 9.5, weight: .bold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(
                Capsule()
                    .fill(Color.primary.opacity(0.08))
            )
    }
}

struct PanelHiddenItemRow: View {
    let title: String
    let systemImage: String
    @Binding var isVisible: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.tertiary)
                .frame(width: 16)
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 0)
            PanelHiddenBadge()
            PanelInlineHideButton(isVisible: $isVisible)
        }
        .padding(.vertical, 3)
        .padding(.horizontal, 6)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.primary.opacity(0.035))
        )
    }
}
