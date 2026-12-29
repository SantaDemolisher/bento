// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import SwiftUI

/// Something in a panel list people can hide or drag to another place. Its settings go by name, so a
/// list keeps nothing for each.
protocol PanelHideable: PanelOrderItem, Identifiable {
    static var orderKey: String { get }
    var visibleKey: String { get }
    /// Other settings the same list shows and resets.
    static var extraKeys: [String] { get }
}

extension PanelHideable {
    static var extraKeys: [String] { [] }

    var id: String { rawValue }

    var visibility: Binding<Bool> { .saved(visibleKey, default: true) }

    static var settingKeys: [String] { [orderKey] + allCases.map(\.visibleKey) + extraKeys }

    static func resetPanelDefaults() {
        PanelLayout.resetItemOrder(key: orderKey)
        for key in settingKeys.dropFirst() {
            UserDefaults.standard.set(Defaults.registeredDefaults[key] ?? true, forKey: key)
        }
    }
}

/// A row with the feature behind it; off in the hub removes it everywhere, including edit mode.
protocol PanelRowItem: PanelHideable {
    var feature: AppFeature { get }
}

extension PanelRowItem {
    /// Every row that can be used while the list is edited, otherwise the ones that aren't hidden.
    static func rows(editing: Bool) -> [Self] {
        PanelLayout.itemOrder(Self.self, key: orderKey).filter {
            $0.feature.isAvailable && (editing || $0.visibility.wrappedValue)
        }
    }
}

extension Binding where Value == Bool {
    /// A saved switch found by name. A `SettingsWatch` redraws what shows it.
    static func saved(_ key: String, default initial: Bool = false) -> Binding<Bool> {
        Binding { UserDefaults.standard.object(forKey: key) as? Bool ?? initial }
            set: { UserDefaults.standard.set($0, forKey: key) }
    }
}

/// Redraws a view when one of these settings changes. `@AppStorage` does that for a name written in
/// the view; this is for names that come from a table. Changes another app makes aren't announced, so
/// they show at the next redraw.
final class SettingsWatch: ObservableObject {
    private let keys: [String]
    private var last: [NSObject?] = []
    private var observer: NSObjectProtocol?

    init(_ keys: [String]) {
        self.keys = keys
        last = values
        observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil,
                                                          queue: nil) { [weak self] _ in
            // At once on the main thread, so a change made in an animation is drawn in it.
            if Thread.isMainThread { self?.check() } else { DispatchQueue.main.async { self?.check() } }
        }
    }

    deinit { observer.map(NotificationCenter.default.removeObserver) }

    private func check() {
        let now = values
        guard now != last else { return }
        last = now
        objectWillChange.send()
    }

    private var values: [NSObject?] { keys.map { UserDefaults.standard.object(forKey: $0) as? NSObject } }
}

/// The rows of one list in one card, in the order people gave them.
struct PanelRowList<Item: PanelRowItem, Row: View>: View {
    let editing: Bool
    var includes: (Item) -> Bool = { _ in true }
    /// The row being dragged, shared by cards that split one list so a new drag replaces the last.
    @Binding var dragging: Item?
    @ViewBuilder let row: (Item) -> Row
    @StateObject private var saved = SettingsWatch(Item.settingKeys)

    var body: some View {
        PanelRowGroup(items: Item.rows(editing: editing).filter(includes), showsDragHandles: editing) { item in
            PanelReorderableItem(item: item, isEnabled: editing, previewsAsCard: true,
                                 order: PanelLayout.orderBinding(PanelLayout.itemOrder(Item.self, key: Item.orderKey),
                                                                 key: Item.orderKey),
                                 dragging: ownDragging) {
                row(item)
            }
        }
    }

    /// A row of another card can't be moved over this one.
    private var ownDragging: Binding<Item?> {
        Binding { dragging.flatMap { includes($0) ? $0 : nil } } set: { dragging = $0 }
    }
}

/// A permission a row can't work without and Bento doesn't have yet.
struct PanelNeed {
    let name: String
    var button = L10n.shared.s.permissionRequest
    let fix: () -> Void

    var caption: String { "\(L10n.shared.s.permissionRequired): \(name)" }

    static var accessibility: PanelNeed? {
        let permissions = Permissions.shared
        return permissions.accessibility ? nil
            : PanelNeed(name: L10n.shared.s.permissionAccessibility, fix: permissions.guideToAccessibility)
    }

    static func screenRecording(opensSettings: Bool = false) -> PanelNeed? {
        let permissions = Permissions.shared
        return permissions.screenRecording ? nil : PanelNeed(name: L10n.shared.s.permissionScreenRecording) {
            permissions.requestScreenRecording()
            if opensSettings { permissions.openScreenRecordingSettings() }
        }
    }
}

extension GlobalShortcutRole {
    /// The role's keys for a row to show, only while they really work: their feature is on, and so is
    /// every switch the shortcut depends on.
    var panelHint: String? {
        guard isAvailable(using: { $0.isAvailable }),
              requiredEnableKeys.allSatisfy({ UserDefaults.standard.bool(forKey: $0) }) else { return nil }
        return assignedShortcut()?.displayString
    }
}

/// A row's extra button under its title, such as "Open the shelf (3)".
struct PanelRowLink {
    let title: String
    var systemImage = "arrow.up.forward.square"
    let action: () -> Void
}

private struct PanelRowButton: View {
    let title: String
    let systemImage: String
    var size: CGFloat = 9.5
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage).font(.system(size: size, weight: .semibold))
        }
        .buttonStyle(.bordered)
        .controlSize(.mini)
    }
}

/// What every row has: its icon, title and caption, and at its end a control or, while the list is
/// edited, the button that hides it.
private struct PanelRowLabel<Below: View, Trailing: View>: View {
    let title: String
    /// Nil when the row shows its caption as a tooltip.
    let caption: String?
    let systemImage: String
    let tint: Color
    let needsAttention: Bool
    let visibility: Binding<Bool>?
    let spacing: CGFloat
    @ViewBuilder let below: () -> Below
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        let isHidden = visibility?.wrappedValue == false
        HStack(spacing: PanelRowMetrics.iconSpacing) {
            if visibility != nil { PanelDragHandle() }
            Image(systemName: systemImage)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(isHidden ? Color.secondary : needsAttention ? Color.orange : tint)
                .frame(width: PanelRowMetrics.iconWidth)
            VStack(alignment: .leading, spacing: spacing) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(isHidden ? Color.secondary : Color.primary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                if let caption {
                    Text(caption)
                        .font(.system(size: 10))
                        .foregroundStyle(needsAttention && !isHidden ? Color.orange
                            : Color.secondary.opacity(isHidden ? 0.55 : 1))
                        .fixedSize(horizontal: false, vertical: true)
                }
                below()
            }
            Spacer(minLength: 0)
            if let visibility {
                if isHidden { PanelHiddenBadge() }
                PanelInlineHideButton(isVisible: visibility)
            } else {
                trailing()
            }
        }
    }
}

/// A row that opens or does something.
struct UtilityActionButton: View {
    let title: String
    let caption: String
    let systemImage: String
    /// Set while the list is being edited.
    var visibility: Binding<Bool>?
    var need: PanelNeed?
    var needsAttention = false
    /// The caption reports something happening now or warns about a side effect (a recording's time, a
    /// failed action, the Finder restarting), so it stays on the row the way a permission note does. Any
    /// other caption only describes the tool.
    var captionStaysVisible = false
    /// The feature's enabled global shortcut, shown as a quiet key hint so the panel row doubles as a
    /// reminder that the keyboard path exists.
    var shortcut: GlobalShortcutRole?
    var link: PanelRowLink?
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Group {
            if visibility != nil {
                label(showsChevron: false)
                    .panelRowInsets()
            } else if need != nil || link != nil {
                VStack(alignment: .leading, spacing: 7) {
                    if let need {
                        label(showsChevron: false)
                        PanelRowButton(title: need.button, systemImage: "hand.raised.fill", size: 10, action: need.fix)
                            .padding(.leading, 31)
                    } else {
                        Button(action: action) {
                            label(showsChevron: true).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    if let link {
                        PanelRowButton(title: link.title, systemImage: link.systemImage, action: link.action)
                            .padding(.leading, 31)
                    }
                }
                .panelRowInsets()
            } else {
                Button(action: action) {
                    label(showsChevron: true)
                        .panelRowInsets()
                        .background(PanelRowHighlight(isVisible: hovering))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hovering = $0 }
            }
        }
        .panelRowDescription(showsCaption ? nil : shownCaption)
    }

    var shownCaption: String { need?.caption ?? caption }

    /// The panel is where tools are used, and the Features page and Settings explain them. A plain
    /// description waits in the tooltip and the VoiceOver help, so the list stays one line per tool. It
    /// comes back in edit mode, where deciding what to keep is the whole point.
    var showsCaption: Bool {
        need != nil || needsAttention || captionStaysVisible || visibility != nil
    }

    private func label(showsChevron: Bool) -> some View {
        PanelRowLabel(title: title, caption: showsCaption ? shownCaption : nil, systemImage: systemImage,
                      tint: .accentColor, needsAttention: need != nil || needsAttention, visibility: visibility,
                      spacing: 1) {
        } trailing: {
            if let hint = shortcut?.panelHint {
                Text(hint)
                    .font(.system(size: 9, weight: .semibold, design: .rounded))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(Color.primary.opacity(0.06))
                    )
            }
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
        }
    }
}

/// A row with a switch.
struct PanelToggleRow: View {
    let title: String
    let caption: String
    let systemImage: String
    @Binding var isOn: Bool
    /// Set while the list is being edited.
    var visibility: Binding<Bool>?
    var need: PanelNeed?
    var needsAttention = false
    /// Shown only outside edit mode.
    var link: PanelRowLink?

    var body: some View {
        PanelRowLabel(title: title, caption: showsCaption ? shownCaption : nil, systemImage: systemImage,
                      tint: isOn ? .accentColor : .secondary, needsAttention: need != nil || needsAttention,
                      visibility: visibility, spacing: 2) {
            if let need {
                PanelRowButton(title: need.button, systemImage: "hand.raised.fill", action: need.fix)
            }
            if visibility == nil, let link {
                PanelRowButton(title: link.title, systemImage: link.systemImage, action: link.action)
            }
        } trailing: {
            Toggle(title, isOn: $isOn)
                .labelsHidden()
                .controlSize(.small)
                .toggleStyle(.switch)
                .accessibilityHint(showsCaption ? "" : caption)
        }
        .panelRowInsets()
        .panelRowDescription(showsCaption ? nil : shownCaption)
    }

    var shownCaption: String { need?.caption ?? caption }

    /// Only a problem to fix is spelled out on the row, and every description in edit mode. Otherwise
    /// what the switch does is the tooltip, like on every other panel row.
    var showsCaption: Bool { need != nil || needsAttention || visibility != nil }
}

// MARK: - Grouped rows

/// Spacing shared by the rows inside a `PanelRowGroup`. The insets match
/// the padding of the other panel cards, so a row's text lines up with
/// them, and separators start under the titles rather than the icons.
enum PanelRowMetrics {
    static let iconWidth: CGFloat = 22
    static let iconSpacing: CGFloat = 9
    static let dragHandleWidth: CGFloat = 16

    static func horizontalInset(island: Bool) -> CGFloat { island ? 12 : 10 }

    static func verticalInset(island: Bool) -> CGFloat { island ? 10 : 8 }

    static func separatorInset(island: Bool) -> CGFloat {
        horizontalInset(island: island) + iconWidth + iconSpacing
    }
}

/// One card for a list of panel rows, split by hairlines the way the mixer
/// lists its apps: a long list reads as one block instead of a stack of
/// separate boxes, and every row stays its own target.
struct PanelRowGroup<Item: Hashable, Row: View>: View {
    let items: [Item]
    /// Edit mode puts a drag handle before every icon, so the separators
    /// move over with the titles.
    var showsDragHandles = false
    @ViewBuilder let row: (Item) -> Row
    @Environment(\.notchPresentation) private var notchPresentation

    var body: some View {
        if !items.isEmpty {
            rows
        }
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element) { index, item in
                if index > 0 {
                    Divider()
                        .padding(.leading, PanelRowMetrics.separatorInset(island: notchPresentation)
                                    + (showsDragHandles ? PanelRowMetrics.dragHandleWidth + PanelRowMetrics.iconSpacing : 0))
                        .padding(.trailing, PanelRowMetrics.horizontalInset(island: notchPresentation))
                        .accessibilityHidden(true)
                }
                row(item)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .panelCard(interactive: false, padded: false)
    }
}

/// The hover fill of a tappable row, inset from the group's edges so it
/// never crosses the rounded corners of the card around it.
struct PanelRowHighlight: View {
    let isVisible: Bool
    @Environment(\.notchPresentation) private var notchPresentation

    var body: some View {
        RoundedRectangle(cornerRadius: notchPresentation ? 14 : 7, style: .continuous)
            .fill((notchPresentation ? Color.white : Color.primary)
                .opacity(isVisible ? (notchPresentation ? 0.08 : 0.06) : 0))
            .padding(notchPresentation ? 4 : 3)
    }
}

private struct PanelRowInsets: ViewModifier {
    @Environment(\.notchPresentation) private var notchPresentation

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, PanelRowMetrics.horizontalInset(island: notchPresentation))
            .padding(.vertical, PanelRowMetrics.verticalInset(island: notchPresentation))
    }
}

private struct PanelSubRowInsets: ViewModifier {
    @Environment(\.notchPresentation) private var notchPresentation

    func body(content: Content) -> some View {
        content
            .padding(.leading, PanelRowMetrics.separatorInset(island: notchPresentation))
            .padding(.trailing, PanelRowMetrics.horizontalInset(island: notchPresentation))
            .padding(.bottom, PanelRowMetrics.verticalInset(island: notchPresentation))
    }
}

extension View {
    /// The padding a row gets inside a `PanelRowGroup`.
    func panelRowInsets() -> some View {
        modifier(PanelRowInsets())
    }

    /// An option that belongs to the row above it, such as the switcher's
    /// large icons, lined up under that row's title.
    func panelSubRowInsets() -> some View {
        modifier(PanelSubRowInsets())
    }

    /// A row's description as its tooltip, and through it the VoiceOver
    /// help, whenever the row does not print it. An empty help keeps the
    /// row one view while its caption comes and goes, so a switch that turns
    /// on into a permission note is not rebuilt mid-animation.
    func panelRowDescription(_ description: String?) -> some View {
        help(description ?? "")
    }
}
