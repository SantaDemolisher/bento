// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import SwiftUI

/// One part of a metric card, such as the network speed. Settings lists the same parts under the same
/// keys, so a part's name and what it needs come from there.
protocol PanelBlock: PanelHideable {
    static var section: PanelSectionID { get }
    /// Shown beside the name while the part is hidden.
    var symbol: String { get }
    var isAvailable: Bool { get }
    func isShown(editing: Bool) -> Bool
}

extension PanelBlock {
    var config: PanelConfigItem? { PanelConfigItem.all(in: Self.section).first { $0.key == visibleKey } }
    var isAvailable: Bool { config?.isAvailable ?? false }
    func isShown(editing: Bool) -> Bool { visibility.wrappedValue }

    /// The parts of the card in order. One that is on but has nothing to say leaves it; one that is
    /// hidden stays while the card is edited, to be brought back.
    static func listed(editing: Bool, hasContent: (Self) -> Bool = { _ in true }) -> [Self] {
        PanelLayout.itemOrder(Self.self, key: orderKey).filter {
            $0.isAvailable && ($0.isShown(editing: editing) ? hasContent($0) : editing)
        }
    }
}

private struct PanelBlockHideKey: EnvironmentKey {
    static let defaultValue: Binding<Bool>? = nil
}

extension EnvironmentValues {
    /// Hides the part of a card around the view. Nil unless the card is being edited.
    var panelBlockHide: Binding<Bool>? {
        get { self[PanelBlockHideKey.self] }
        set { self[PanelBlockHideKey.self] = newValue }
    }
}

/// The parts of a card with a line between them, each with a handle to drag it into another place while
/// the card is being edited.
struct PanelBlockList<Block: PanelBlock, Content: View>: View {
    let editing: Bool
    /// These parts, whatever people hid or moved.
    var fixed: [Block]?
    /// Whether the first part follows other content in the card.
    var dividesFirst = false
    /// Said when no part has anything to show.
    var emptyText: String?
    var hasContent: (Block) -> Bool = { _ in true }
    @ViewBuilder let content: (Block) -> Content
    @StateObject private var saved = SettingsWatch(Block.settingKeys)
    @State private var dragging: Block?

    var body: some View {
        let blocks = fixed?.filter { $0.isAvailable && hasContent($0) }
            ?? Block.listed(editing: editing, hasContent: hasContent)
        if blocks.isEmpty, let emptyText {
            Text(emptyText)
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
        }
        ForEach(Array(blocks.enumerated()), id: \.element) { index, block in
            if dividesFirst || index > 0 { Divider() }
            PanelReorderableItem(item: block, isEnabled: editing,
                                 order: PanelLayout.orderBinding(PanelLayout.itemOrder(Block.self, key: Block.orderKey),
                                                                 key: Block.orderKey),
                                 dragging: $dragging) {
                HStack(alignment: .top, spacing: 8) {
                    if editing { PanelDragHandle() }
                    Group {
                        if fixed != nil || block.isShown(editing: editing) {
                            content(block)
                                .environment(\.panelBlockHide, editing ? block.visibility : nil)
                        } else {
                            PanelHiddenItemRow(title: block.config?.title ?? "", systemImage: block.symbol,
                                               isVisible: block.visibility)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}

/// Hides the part of a card around it, and is there only while the card is being edited.
struct PanelBlockHideButton: View {
    @Environment(\.panelBlockHide) private var hide

    var body: some View {
        if let hide { PanelInlineHideButton(isVisible: hide) }
    }
}

/// A row that opens something, except while its card is edited, so a drag cannot set it off.
struct PanelBlockButton<Label: View>: View {
    let action: () -> Void
    @ViewBuilder let label: () -> Label
    @Environment(\.panelBlockHide) private var hide

    var body: some View {
        if hide == nil {
            Button(action: action) { label().contentShape(Rectangle()) }
                .buttonStyle(.plain)
        } else {
            label()
        }
    }
}

/// The arrow of a row that opens, dimmed while editing keeps the row shut.
struct PanelChevron: View {
    var isOpen = false
    @Environment(\.panelBlockHide) private var hide

    var body: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 8, weight: .semibold))
            .foregroundStyle(.secondary)
            .rotationEffect(.degrees(isOpen ? 90 : 0))
            .opacity(hide == nil ? 1 : 0.35)
            .accessibilityHidden(true)
    }
}

struct PanelBlockTitle: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(.secondary)
    }
}

/// The first line of a part: its name, and its hide button while the card is edited.
struct PanelBlockHeader: View {
    let title: String
    /// Small and grey, where the numbers below it speak for themselves.
    var isQuiet = false

    var body: some View {
        HStack(spacing: 6) {
            if isQuiet {
                Text(title)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.tertiary)
            } else {
                PanelBlockTitle(text: title)
            }
            Spacer(minLength: 0)
            PanelBlockHideButton()
        }
    }
}

/// A speed with what it measures under it, half as wide as its card.
struct PanelRate: View {
    let icon: String
    let label: String
    /// Nil until it has been measured.
    let value: String?
    let color: Color

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(color)
            VStack(alignment: .leading, spacing: 1) {
                Text(value ?? L10n.shared.s.networkMeasuring)
                    .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                Text(label)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The last few minutes of a reading, or of two that share a scale so they compare fairly.
struct PanelHistoryGraph: View {
    let values: [Double]
    let color: Color
    var second: (values: [Double], color: Color)?
    var ceiling = 1.0
    var ceilingText = MetricFormat.percent(1)
    var height: CGFloat = 30

    var body: some View {
        if max(values.count, second?.values.count ?? 0) >= 2 {
            ZStack {
                Sparkline(values: values, color: color, maxValue: ceiling, showsZeroBaseline: true)
                if let second {
                    Sparkline(values: second.values, color: second.color, maxValue: ceiling, fillOpacity: 0.08)
                }
            }
            .frame(height: height)
            .graphCeilingLabel(ceilingText)
        }
    }

    /// Download filled, upload as a line.
    static func network(_ snapshot: SystemSnapshot, upload: Color, inBits: Bool, height: CGFloat = 30) -> Self {
        let down = snapshot.netDownHistory, up = snapshot.netUpHistory
        let peak = MetricFormat.networkGraphCeiling(max(down.max() ?? 0, up.max() ?? 0, 1), inBits: inBits)
        return Self(values: down, color: .accentColor, second: (up, upload), ceiling: peak,
                    ceilingText: MetricFormat.networkRate(peak, inBits: inBits), height: height)
    }

    /// Reads filled, writes as a line.
    static func disk(_ snapshot: SystemSnapshot, read color: Color = .accentColor, write: Color,
                     height: CGFloat = 30) -> Self {
        let read = snapshot.diskReadHistory, written = snapshot.diskWriteHistory
        let peak = MetricFormat.graphCeiling(max(read.max() ?? 0, written.max() ?? 0, 1), unitStep: 1024)
        return Self(values: read, color: color, second: (written, write), ceiling: peak,
                    ceilingText: MetricFormat.bytesPerSec(peak), height: height)
    }

    static func power(_ snapshot: SystemSnapshot, color: Color, height: CGFloat = 30) -> Self {
        let peak = MetricFormat.graphCeiling(snapshot.systemPowerHistory.max() ?? 0, unitStep: 1000)
        return Self(values: snapshot.systemPowerHistory, color: color, ceiling: peak,
                    ceilingText: MetricFormat.watts(peak), height: height)
    }
}
