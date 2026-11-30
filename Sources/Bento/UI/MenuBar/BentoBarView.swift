// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import SwiftUI

/// A floating strip under the menu bar that lists hidden items (and, from
/// the search, every item). It exists so items that would land under the
/// notch stay reachable: click one to open it.
final class BentoBarController {
    private var panel: NSPanel?
    private let model = BentoBarModel()

    var containsPointer: Bool {
        guard let panel, panel.isVisible else { return false }
        return panel.frame.insetBy(dx: -8, dy: -8).contains(NSEvent.mouseLocation)
    }

    func show(items: [MenuBarItemInfo], showAll: Bool, anchor: NSStatusBarButton?, focusSearch: Bool = false) {
        let pointer = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) })
                ?? anchor?.window?.screen ?? NSScreen.main else { return }
        let visible = screen.visibleFrame
        model.maximumStripWidth = max(1, visible.width - 32) // outer margin and content padding
        model.items = items.filter { showAll || $0.section != .alwaysHidden }
        model.query = ""
        model.searchMode = focusSearch
        model.accessibility = MenuBarInventory.accessibilityTrusted
        let panel = self.panel ?? makePanel()
        self.panel = panel
        let size = panel.contentView?.fittingSize ?? NSSize(width: 420, height: 64)
        let frame = MenuBarLayoutSupport.bentoBarFrame(size: size, visibleFrame: visible,
                                                       anchor: anchor?.window?.frame, screen: screen.frame,
                                                       pointer: pointer)
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
        if focusSearch {
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKey()
        }
    }

    func close() {
        panel?.orderOut(nil)
    }

    private func makePanel() -> NSPanel {
        let panel = BentoBarPanel(contentRect: NSRect(x: 0, y: 0, width: 420, height: 64),
                                  styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
                                  backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        let host = NSHostingView(rootView: BentoBarView(model: model, onClose: { [weak self] in self?.close() }))
        host.sizingOptions = [.intrinsicContentSize]
        panel.contentView = host
        return panel
    }
}

private final class BentoBarPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { orderOut(nil) }
}

final class BentoBarModel: ObservableObject {
    @Published var items: [MenuBarItemInfo] = []
    @Published var query = ""
    @Published var maximumStripWidth: CGFloat = .infinity
    @Published var searchMode = false
    @Published var accessibility = false

    var filtered: [MenuBarItemInfo] {
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return items }
        var scored: [(item: MenuBarItemInfo, score: Int)] = []
        for item in items {
            if let score = MenuBarLayoutSupport.matches(query, names: item.searchNames) {
                scored.append((item, score))
            }
        }
        scored.sort { lhs, rhs in
            lhs.score == rhs.score ? lhs.item.position < rhs.item.position : lhs.score > rhs.score
        }
        return scored.map { $0.item }
    }
}

struct BentoBarView: View {
    @ObservedObject var model: BentoBarModel
    var onClose: () -> Void
    @FocusState private var searchFocused: Bool
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.searchMode {
                searchField
            }
            if model.filtered.isEmpty {
                Text(model.items.isEmpty
                     ? (model.accessibility ? "Nothing hidden. ⌘-drag icons left of the │ divider to hide them."
                                            : "Bento lists items macOS has a position for; allow Accessibility to see every item.")
                     : "No menu bar item matches “\(model.query)”.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 8)
            } else if model.searchMode {
                list
            } else if CGFloat(model.filtered.count * 32 - 2) > model.maximumStripWidth {
                ScrollView(.horizontal) { strip }.frame(width: model.maximumStripWidth, height: 30)
            } else {
                strip
            }
            if !model.accessibility {
                Label(model.searchMode ? "Allow Accessibility to open items directly; until then Bento opens their app."
                                       : "Allow Accessibility to open items directly",
                      systemImage: "hand.raised")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 4)
            }
        }
        .padding(8)
        .frame(width: model.searchMode ? 340 : nil)
        .frame(minWidth: 160)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(.regularMaterial)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.10), lineWidth: 0.7)
        )
        .onAppear { if model.searchMode { searchFocused = true } }
        .onChange(of: model.searchMode) { _, value in if value { searchFocused = true } }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
            TextField("Search menu bar items", text: $model.query)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($searchFocused)
                .onSubmit { if let first = model.filtered.first { open(first) } }
            if !model.query.isEmpty {
                Button { model.query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.06)))
    }

    /// Icons in one row, in menu bar order (left to right).
    private var strip: some View {
        HStack(spacing: 2) {
            ForEach(model.filtered.reversed()) { item in
                Button { open(item) } label: {
                    BentoBarIcon(item: item, size: 18)
                        .frame(width: 30, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(BentoBarButtonStyle())
                .help(item.name + (item.underNotch ? " — under the notch" : ""))
                .accessibilityLabel(item.name)
            }
        }
    }

    private var list: some View {
        ScrollView {
            VStack(spacing: 1) {
                ForEach(model.filtered) { item in
                    Button { open(item) } label: {
                        HStack(spacing: 9) {
                            BentoBarIcon(item: item, size: 16)
                                .frame(width: 20)
                            Text(item.name)
                                .font(.system(size: 12.5, weight: .medium))
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            sectionBadge(item)
                        }
                        .padding(.horizontal, 8)
                        .frame(height: 28)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(BentoBarButtonStyle())
                }
            }
        }
        .frame(maxHeight: 320)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func sectionBadge(_ item: MenuBarItemInfo) -> some View {
        let text: String? = item.underNotch ? "Under notch"
            : item.section == .hidden ? "Hidden"
            : item.section == .alwaysHidden ? "Always hidden" : nil
        if let text {
            Text(text)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Capsule().fill(Color.primary.opacity(0.07)))
        }
    }

    private func open(_ item: MenuBarItemInfo) {
        onClose()
        MenuBarManager.shared.activate(item, openOwnerOnFailure: model.searchMode)
    }
}

struct BentoBarIcon: View {
    let item: MenuBarItemInfo
    var size: CGFloat

    var body: some View {
        if let symbol = item.symbolName {
            Image(systemName: symbol)
                .font(.system(size: size * 0.8, weight: .medium))
                .frame(width: size, height: size)
        } else if let image = MenuBarInventory.icon(for: item) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
        }
    }
}

private struct BentoBarButtonStyle: ButtonStyle {
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(configuration.isPressed ? 0.14 : (hovering ? 0.08 : 0)))
            )
            .onHover { hovering = $0 }
    }
}
