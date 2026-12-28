// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI
import UniformTypeIdentifiers

/// Arranges the menu bar panel against a miniature of it: one row per
/// section with its icon, what it shows and a switch, dragged into the order
/// the panel's tabs follow. The miniature redraws from the same saved order
/// and visibility keys the live panel observes, so what it shows is what
/// the next click on the menu bar icon opens. Pointing at a row lights its
/// tab in the miniature, which is how an icon gets its name.
struct PanelLayoutEditor: View {
    @ObservedObject private var features = FeatureRuntime.shared
    @AppStorage(DefaultsKey.panelShowFanControl) private var showFanControl = true
    @AppStorage(DefaultsKey.brightnessControlEnabled) private var brightnessEnabled = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var order: [PanelSectionID] = PanelLayout.order
    @State private var dragging: PanelSectionID?
    @State private var selected: PanelSectionID?
    @State private var hovered: PanelSectionID?
    /// Bumped whenever a section is shown or hidden so the miniature and the
    /// "can't hide the last one" guard recompute.
    @State private var visibilityChanges = 0

    var body: some View {
        let sections = order.filter {
            $0.isAvailable && ($0 != .fanControl || showFanControl) && ($0 != .brightness || brightnessEnabled)
        }
        // The tabs the panel would show right now, in order, and the one the
        // miniature opens: the row under the pointer, else the one last
        // clicked, else the panel's own first tab. A hidden section has no tab
        // to open, so it falls through.
        let tabs = sections.filter(PanelLayout.isVisibleInPanel)
        let open = [hovered, selected].compactMap { $0 }.first(where: tabs.contains) ?? tabs.first
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 20) {
                miniature(tabs, open)
                rows(sections, tabs, open).frame(minWidth: 300, idealWidth: 320, maxWidth: .infinity)
            }
            VStack(alignment: .leading, spacing: 16) {
                miniature(tabs, open)
                rows(sections, tabs, open)
            }
        }
        .onAppear { order = PanelLayout.order }
        .onChange(of: showFanControl) { _, _ in order = PanelLayout.order }
    }

    /// The picture with its one-line caption under it.
    private func miniature(_ tabs: [PanelSectionID], _ open: PanelSectionID?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            MenuBarPanelMiniature(sections: tabs, active: open) { selected = $0 }
                .animation(reduceMotion ? nil : .smooth(duration: 0.2), value: tabs)
            Caption(FeatureStrings.generalSettings(L10n.shared.language).panelReorderHint)
        }
        .frame(width: MenuBarPanelMiniature.width)
    }

    private func rows(_ sections: [PanelSectionID], _ tabs: [PanelSectionID], _ open: PanelSectionID?) -> some View {
        VStack(spacing: 0) {
            ForEach(sections) { id in
                // Keep at least one section visible.
                PanelSectionRow(id: id, isOpen: open == id, canHide: tabs.count > 1, dragging: $dragging,
                                selected: $selected, hovered: $hovered) {
                    // Its own tab takes the weather out of Today for good.
                    if id == .weather, PanelLayout.isShown(id) { WeatherPlacement.setPanel(.ownTab) }
                    visibilityChanges += 1
                }
                .onDrop(of: [UTType.text],
                        delegate: PanelOrderDropDelegate(target: id, order: $order, dragging: $dragging))
                if id != sections.last { Divider().padding(.leading, 68) }
            }
        }
    }
}

private extension PanelSectionID {
    func description(_ text: GeneralSettingsStrings) -> String {
        switch self {
        case .keepAwake: return text.sectionKeepAwake
        case .home: return "Lights, routines and auto clicker controls."
        case .brightness: return text.sectionDisplays
        case .mixer: return text.sectionMixer
        case .wifi: return "Wireless signal, nearby networks and connection diagnostics."
        case .bluetooth: return "Paired devices, battery levels and connection shortcuts."
        case .system: return text.sectionSystem
        case .network: return text.sectionNetwork
        case .disk: return text.sectionDisks
        case .power: return text.sectionPower
        case .focus: return "Focus sessions, one thing, and today’s agenda."
        case .fanControl: return text.sectionFanControl
        case .utilities: return text.sectionUtilities
        case .controls: return text.sectionControls
        case .toggles: return text.sectionToggles
        case .wallpaper: return FeatureStrings.wallpaper(L10n.shared.language).panelDescription
        // Bento: menubar
        case .today: return FeatureStrings.menuBar(L10n.shared.language).todayPanelDescription
        // Bento: refine
        case .overview: return "Everything at a glance: next event, weather, battery, Wi-Fi, Bluetooth, sound, Focus and Keep Awake."
        // Bento: notes
        case .weather: return FeatureStrings.menuBar(L10n.shared.language).weatherPanelDescription
        }
    }
}

/// One section of the panel: drag handle, icon, name, what it shows, and the
/// switch backed by that section's own visibility key so the live panel
/// updates immediately.
private struct PanelSectionRow: View {
    let id: PanelSectionID
    let isOpen: Bool
    let canHide: Bool
    @Binding var dragging: PanelSectionID?
    @Binding var selected: PanelSectionID?
    @Binding var hovered: PanelSectionID?
    let visibilityChanged: () -> Void
    @AppStorage private var shown: Bool

    init(id: PanelSectionID, isOpen: Bool, canHide: Bool, dragging: Binding<PanelSectionID?>,
         selected: Binding<PanelSectionID?>, hovered: Binding<PanelSectionID?>,
         visibilityChanged: @escaping () -> Void) {
        self.id = id
        self.isOpen = isOpen
        self.canHide = canHide
        _dragging = dragging
        _selected = selected
        _hovered = hovered
        self.visibilityChanged = visibilityChanged
        _shown = AppStorage(wrappedValue: id.shownByDefault, id.visibilityKey)
    }

    var body: some View {
        let title = id.title(L10n.shared.s)
        let tint = shown ? Color.accentColor : .secondary
        HStack(spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .frame(width: 14)
                Image(systemName: id.symbolName)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 26, height: 26)
                    .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.callout.weight(.medium)).foregroundStyle(shown ? .primary : .secondary)
                    Caption(id.description(FeatureStrings.generalSettings(L10n.shared.language)))
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
            .onDrag {
                dragging = id
                return NSItemProvider(object: id.rawValue as NSString)
            }
            // Fan Control is governed by its own toggle on Monitor, so it has
            // no separate show/hide here.
            if id != .fanControl {
                Toggle(title, isOn: $shown)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .disabled(shown && !canHide)
                    .onChange(of: shown) { _, _ in visibilityChanged() }
            }
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 8)
        .background(isOpen ? Color.accentColor.opacity(0.10) : hovered == id ? .primary.opacity(0.04) : .clear,
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .contentShape(Rectangle())
        .opacity(dragging == id ? 0.45 : 1)
        .onHover { inside in
            if inside { hovered = id } else if hovered == id { hovered = nil }
        }
        .onTapGesture { selected = id }
    }
}

/// A small, faithful picture of the corner of the screen: the menu bar with
/// the app's icon, and the panel hanging from it with its tab strip in the
/// current order. Nothing in it is fake data; the open tab is a title over
/// placeholder lines.
private struct MenuBarPanelMiniature: View {
    let sections: [PanelSectionID]
    let active: PanelSectionID?
    let onSelect: (PanelSectionID) -> Void
    @Environment(\.colorScheme) private var colorScheme

    static let width: CGFloat = 232

    var body: some View {
        VStack(spacing: 2) {
            menuBar
            panel
        }
        .frame(width: Self.width)
        .accessibilityElement(children: .contain)
    }

    private var menuBar: some View {
        HStack(spacing: 10) {
            Spacer(minLength: 0)
            Image(systemName: "wifi").font(.system(size: 9.5)).foregroundStyle(.white.opacity(0.5))
            if PowerSampler.hasInternalBattery {
                Image(systemName: "battery.75").font(.system(size: 10)).foregroundStyle(.white.opacity(0.5))
            }
            MenuBarGlyph()
                .frame(width: 20, height: 15)
                .padding(.horizontal, 3)
                .padding(.vertical, 2)
                // The item stays highlighted while its panel is open.
                .background(Color.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                .padding(.horizontal, -3)
        }
        .padding(.horizontal, 12)
        .frame(height: 22)
        .frame(maxWidth: .infinity)
        .background(Color.black.opacity(0.82), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .accessibilityHidden(true)
    }

    private var panel: some View {
        VStack(spacing: 8) {
            BrandMark(width: 32, tint: colorScheme == .light ? Color(white: 0.03) : .white)
                .frame(height: 18)
                .accessibilityHidden(true)
            tabStrip
            openTab
            HStack(spacing: 6) {
                ForEach(["gearshape", "power"], id: \.self) { symbol in
                    plate(radius: 5) {
                        Image(systemName: symbol)
                            .font(.system(size: 8, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 18)
                    }
                }
            }
            .accessibilityHidden(true)
        }
        .padding(8)
        .padding(.top, PopoverBubble.arrow.height)
        .background {
            let bubble = PopoverBubble()
            // An opaque plate carries the shadow; the material above it is
            // what the real panel is made of.
            bubble.fill(Color(nsColor: .windowBackgroundColor))
                .shadow(color: Color.black.opacity(colorScheme == .light ? 0.16 : 0.5), radius: 10, y: 5)
            bubble.fill(.regularMaterial)
            bubble.fill(PanelSurface.baseFill(for: colorScheme))
            bubble.stroke(PanelSurface.border(for: colorScheme), lineWidth: 0.7)
        }
    }

    private var tabStrip: some View {
        plate(radius: 8) {
            HStack(spacing: 1) {
                ForEach(sections) { id in
                    let isActive = active == id
                    let tab = RoundedRectangle(cornerRadius: 5, style: .continuous)
                    Button { onSelect(id) } label: {
                        Image(systemName: id.symbolName)
                            .font(.system(size: 9, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .frame(height: 20)
                            .contentShape(tab)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(isActive ? Color.accentColor : .secondary.opacity(0.86))
                    .background(isActive ? Color.accentColor.opacity(colorScheme == .light ? 0.13 : 0.20) : .clear,
                                in: tab)
                    .help(id.title(L10n.shared.s))
                    .accessibilityLabel(id.title(L10n.shared.s))
                    .accessibilityAddTraits(isActive ? .isSelected : [])
                }
            }
            .padding(3)
        }
    }

    private var openTab: some View {
        plate(radius: 8) {
            VStack(alignment: .leading, spacing: 7) {
                if let active {
                    Text(active.title(L10n.shared.s).uppercased())
                        .font(.system(size: 8, weight: .semibold))
                        .kerning(0.4)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                ForEach([1, 0.62, 0.8], id: \.self) { share in
                    Capsule()
                        .fill(PanelSurface.controlFill(for: colorScheme))
                        .frame(width: (Self.width - 32) * share, height: 5)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
        }
        .accessibilityHidden(true)
    }

    private func plate(radius: CGFloat, @ViewBuilder content: () -> some View) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return content()
            .background(PanelSurface.cardFill(for: colorScheme), in: shape)
            .overlay { shape.strokeBorder(PanelSurface.border(for: colorScheme), lineWidth: 0.7) }
    }
}

/// A popover balloon: rounded body with an arrow on the top edge, pointing at
/// the menu bar glyph.
private struct PopoverBubble: Shape {
    static let arrow = CGSize(width: 14, height: 7)

    func path(in rect: CGRect) -> Path {
        let (width, height) = (Self.arrow.width, Self.arrow.height)
        let tip = CGPoint(x: rect.maxX - 22, y: rect.minY)
        var body = rect
        body.origin.y += height
        body.size.height -= height
        let arrow = Path { path in
            path.addLines([CGPoint(x: tip.x - width / 2, y: body.minY + 1), CGPoint(x: tip.x - width / 2, y: body.minY),
                           tip, CGPoint(x: tip.x + width / 2, y: body.minY),
                           CGPoint(x: tip.x + width / 2, y: body.minY + 1)])
            path.closeSubpath()
        }
        return Path(roundedRect: body, cornerRadius: 12, style: .circular).union(arrow)
    }
}

private struct PanelOrderDropDelegate: DropDelegate {
    let target: PanelSectionID
    @Binding var order: [PanelSectionID]
    @Binding var dragging: PanelSectionID?

    func dropEntered(info: DropInfo) {
        guard let dragging,
              dragging != target,
              let from = order.firstIndex(of: dragging),
              let to = order.firstIndex(of: target) else { return }

        withAnimation(.easeInOut(duration: 0.12)) {
            order.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
        }
        PanelLayout.setOrder(order)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        dragging = nil
        PanelLayout.setOrder(order)
        return true
    }
}
