// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

private typealias Row = SwitcherIconRowLayout

private enum SwitcherIconStyle {
    static let surface = Color(nsColor: .controlBackgroundColor)
    static let surfaceRaised = Color(nsColor: .windowBackgroundColor)
    static let tile = Color.primary.opacity(0.045)
    static let tileSelected = Color.accentColor.opacity(0.15)
    static let stroke = Color.primary.opacity(0.12)
}

private func rounded(_ radius: CGFloat) -> RoundedRectangle {
    RoundedRectangle(cornerRadius: radius, style: .continuous)
}

/// Content of the switcher panel: a grid of large window cards with live
/// thumbnails, or a row of icons with the selected app's windows above it.
struct SwitcherView: View {
    @EnvironmentObject private var switcher: AppSwitcher
    @ObservedObject private var l10n = L10n.shared
    /// The entry whose close button was just pressed: that click must not
    /// also switch to the window.
    @State private var closingID: String?

    private var preferences: SwitcherPreferences { SwitcherPreferences.current }
    private var simpleMode: Bool { preferences.simpleMode }
    private var minimalPreviews: Bool { preferences.drawsMinimalPreviews }
    private var instantSelection: Bool { preferences.selectsInstantly }
    private var usesWindowRow: Bool { preferences.usesWindowRow(in: switcher.sessionScope) }
    private var layout: SwitcherIconRowLayout { switcher.iconRowLayout }

    private var selectedWindow: SwitcherItem? {
        switcher.windows.indices.contains(switcher.selectedIndex) ? switcher.windows[switcher.selectedIndex] : nil
    }

    var body: some View {
        if preferences.usesIconRow, !switcher.windows.isEmpty {
            iconRowPanel
        } else {
            standardPanel
        }
    }

    private var standardPanel: some View {
        Group {
            if switcher.windows.isEmpty {
                emptyState
            } else {
                cardGrid
            }
        }
        .padding(SwitcherGrid.padding)
        .padding(.top, switcher.searchTopInset)
        .background(HUDBackdrop(cornerRadius: 24))
        .clipShape(rounded(24))
        .overlay(alignment: .topTrailing) { searchChip }
        .overlay(rounded(24).strokeBorder(minimalPreviews ? Color.clear : SwitcherIconStyle.stroke, lineWidth: 1))
    }

    @ViewBuilder
    private var emptyState: some View {
        if switcher.searchQuery.isEmpty {
            Text(l10n.s.switcherNoWindows)
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 24, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(switcher.searchQuery)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(.primary)
                    .frame(maxWidth: SwitcherGridCard.width - 36)
                Text("0/\(switcher.totalWindowCount)")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private var searchChip: some View {
        if !switcher.searchQuery.isEmpty || switcher.isSearchPinned {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 10, weight: .bold))
                    .fixedSize()
                Text(switcher.searchQuery.isEmpty ? l10n.s.switcherSearchPin : switcher.searchQuery)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(minWidth: 0, maxWidth: 180)
                Text("\(switcher.windows.count)/\(switcher.totalWindowCount)")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .fixedSize()
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 9)
            .frame(height: SwitcherSearchLayout.chipHeight)
            .background(SwitcherIconRowSurface(cornerRadius: SwitcherSearchLayout.chipHeight / 2, contrast: .high))
            .padding(SwitcherSearchLayout.edgeInset)
        }
    }

    private var cardGrid: some View {
        RevealingScrollView(axis: .vertical, target: selectedWindow?.id, items: switcher.windows.map(\.id),
                            isDisabled: switcher.grid.rows <= switcher.grid.visibleRows, animates: !instantSelection) {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(SwitcherGridCard.width), spacing: SwitcherGrid.spacing),
                                     count: switcher.grid.columns),
                      spacing: SwitcherGrid.spacing) {
                ForEach(Array(switcher.windows.enumerated()), id: \.element.id) { index, window in
                    WindowCard(window: window, preview: preview(of: window),
                               isSelected: index == switcher.selectedIndex, minimal: minimalPreviews,
                               animatesSelection: !instantSelection,
                               onCommit: { commit(index) }, onClose: { close(window) })
                        .id(window.id)
                        .onHover { hover(index, $0) }
                }
            }
        }
    }

    // MARK: - Icon row

    private var iconRowPanel: some View {
        let size = layout.panelSize(simpleMode: simpleMode, windowRow: usesWindowRow)
        return VStack(spacing: 0) {
            if !simpleMode {
                selectedAppPreviewPanel
                    .padding(.bottom, Row.previewGap)
            } else if !usesWindowRow {
                selectedAppTitlePanel
                    .padding(.bottom, Row.simpleTitleGap)
            }
            iconRow
                .padding(.horizontal, Row.rowHorizontalPadding)
                .background(SwitcherIconRowSurface(cornerRadius: 22, fill: SwitcherIconStyle.surface))
                .shadow(color: Color.black.opacity(0.22), radius: 10, x: 0, y: 5)
                .frame(width: layout.appRowSurfaceWidth, height: layout.iconAreaHeight)
            if preferences.showsShortcutHints {
                shortcutHintBar
                    .padding(.top, Row.hintGap)
            }
        }
        .padding(Row.padding)
        .padding(.top, switcher.searchTopInset)
        .frame(width: size.width, height: size.height + switcher.searchTopInset)
        .overlay(alignment: .topTrailing) { searchChip }
    }

    private var shortcutHintBar: some View {
        HStack(spacing: 12) {
            if switcher.sessionScope == .allWindows {
                shortcutHint(FeatureStrings.switcherShortcuts(l10n.language).allWindows,
                             switcher.sessionShortcut ?? GlobalShortcutRole.switcherAllWindows.savedShortcut)
            } else if usesWindowRow {
                shortcutHint(l10n.s.switcherShortcutHintWindows, GlobalShortcutRole.switcher.savedShortcut)
            } else {
                shortcutHint(l10n.s.switcherShortcutHintApps, GlobalShortcutRole.switcher.savedShortcut)
                Divider()
                    .frame(height: 16)
                    .overlay(Color.primary.opacity(0.18))
                shortcutHint(l10n.s.switcherShortcutHintWindows, GlobalShortcutRole.switcherWindow.savedShortcut)
            }
        }
        .padding(.horizontal, 12)
        .frame(width: min(Row.hintBarWidth, layout.contentWidth(simpleMode: simpleMode, windowRow: usesWindowRow)),
               height: Row.hintHeight)
        .background(SwitcherIconRowSurface(cornerRadius: Row.hintHeight / 2))
    }

    private func shortcutHint(_ label: String, _ shortcut: GlobalShortcut) -> some View {
        HStack(spacing: 6) {
            Text(label)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Color.secondary)
            Text(shortcut.displayString)
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundStyle(Color.primary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }

    // MARK: Above the icons

    private var selectedAppWindows: [(offset: Int, element: SwitcherItem)] {
        Array(switcher.windows.enumerated()).filter { $0.element.pid == selectedWindow?.pid }
    }

    private var appGroups: [SwitcherAppGroup] {
        SwitcherSupport.appGroups(items: switcher.windows, currentSpaceOnly: preferences.currentSpaceOnly)
    }

    @ViewBuilder
    private var selectedAppPreviewPanel: some View {
        if let selected = selectedWindow {
            let appWindows = selectedAppWindows
            let groups = appGroups
            let placement = layout.previewPlacement(selectedApp: groups.firstIndex { $0.pid == selected.pid } ?? 0,
                                                    of: groups.count)
            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    SwitcherAppIcon(window: selected, size: 20, badge: 10)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(selected.appName)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.primary)
                            .lineLimit(1)
                        detailLine(selected)
                    }
                    Spacer(minLength: 0)
                    windowCount(appWindows.count, size: 11, padding: CGSize(width: 7, height: 3))
                }
                let fits = layout.previewFitsWithoutScrolling(cardCount: appWindows.count)
                windowStrip(appWindows, spacing: Row.spacing, isDisabled: fits) { index, window in
                    SwitcherWindowPreviewTile(window: window, preview: preview(of: window),
                                              isSelected: index == switcher.selectedIndex, minimal: minimalPreviews,
                                              instantSelection: instantSelection,
                                              onCommit: { commit(index) }, onClose: { close(window) })
                }
                .frame(width: layout.previewContentWidth, height: Row.previewCardHeight)
            }
            .padding(Row.previewPanelPadding)
            .frame(width: layout.previewSurfaceWidth, height: Row.previewHeight)
            .background(SwitcherIconRowSurface(cornerRadius: 18,
                                               stroke: minimalPreviews ? Color.clear : SwitcherIconStyle.stroke))
            .shadow(color: Color.black.opacity(0.24), radius: 10, x: 0, y: 5)
            .offset(x: placement.leading)
            .frame(width: placement.contentWidth, height: Row.previewHeight, alignment: .topLeading)
        }
    }

    @ViewBuilder
    private var selectedAppTitlePanel: some View {
        if let selected = selectedWindow {
            let appWindows = selectedAppWindows
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    SwitcherAppIcon(window: selected, size: 18, badge: 9)
                    Text(selected.appName)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.primary)
                        .lineLimit(1)
                    windowCount(appWindows.count, size: 10, padding: CGSize(width: 6, height: 2))
                    detailLine(selected)
                    Spacer(minLength: 0)
                }
                windowStrip(appWindows, spacing: Row.simpleTitleSpacing,
                            padding: Row.simpleTitleScrollPadding) { index, window in
                    SwitcherWindowTitleChip(window: window, isSelected: index == switcher.selectedIndex) {
                        commit(index)
                    }
                }
                .frame(height: 25 * Row.scale)
            }
            .padding(Row.simpleTitlePanelPadding)
            .frame(width: layout.contentWidth(simpleMode: true, windowRow: usesWindowRow),
                   height: Row.simpleTitleHeight, alignment: .leading)
            .background(SwitcherIconRowSurface(cornerRadius: 15))
            .shadow(color: Color.black.opacity(0.18), radius: 8, x: 0, y: 4)
        }
    }

    @ViewBuilder
    private func detailLine(_ window: SwitcherItem) -> some View {
        if let detail = window.detail {
            Text(detail)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    private func windowCount(_ count: Int, size: CGFloat, padding: CGSize) -> some View {
        Text("\(count)")
            .font(.system(size: size, weight: .semibold, design: .monospaced))
            .foregroundStyle(Color.secondary)
            .padding(.horizontal, padding.width)
            .padding(.vertical, padding.height)
            .background(Capsule(style: .continuous).fill(SwitcherIconStyle.tile))
    }

    /// The selected app's windows side by side.
    private func windowStrip<Tile: View>(_ windows: [(offset: Int, element: SwitcherItem)], spacing: CGFloat,
                                         padding: CGFloat = 0, isDisabled: Bool = false,
                                         @ViewBuilder tile: @escaping (Int, SwitcherItem) -> Tile) -> some View {
        RevealingScrollView(axis: .horizontal, target: selectedWindow?.id, items: windows.map(\.element.id),
                            anchor: .center, isDisabled: isDisabled, animates: animatesFastScrolling) {
            HStack(spacing: spacing) {
                ForEach(windows, id: \.element.id) { index, window in
                    tile(index, window)
                        .id(window.id)
                        .onHover { hover(index, $0) }
                }
            }
            .padding(.horizontal, padding)
        }
    }

    // MARK: The icons

    private struct Icon {
        let id: AnyHashable
        /// The entry it selects.
        let index: Int
        var windowCount = 1
        var isSelected: Bool
        var followsDivider = false
    }

    private var icons: [Icon] {
        guard !usesWindowRow else {
            return switcher.windows.enumerated().map {
                Icon(id: $1.id, index: $0, isSelected: $0 == switcher.selectedIndex)
            }
        }
        let dividerPIDs = SwitcherSupport.windowlessAppDividerPIDs(items: switcher.windows)
        return appGroups.enumerated().map { position, group in
            Icon(id: group.pid, index: group.representativeIndex, windowCount: group.windowCount,
                 isSelected: group.pid == selectedWindow?.pid,
                 // A wrapped row's first icon has no gap to its left to draw
                 // in; the divider would land outside the grid.
                 followsDivider: dividerPIDs.contains(group.pid)
                     && (!layout.isWrapped || position % layout.columns != 0))
        }
    }

    @ViewBuilder
    private var iconRow: some View {
        let icons = icons
        let tileWidth = usesWindowRow ? Row.windowTileWidth : Row.appTileWidth
        let tiles = ForEach(icons, id: \.id) { icon in
            SwitcherIconTile(window: switcher.windows[icon.index], windowCount: icon.windowCount,
                             showsWindowTitle: usesWindowRow, isSelected: icon.isSelected,
                             animatesSelection: !instantSelection, onCommit: { commit(icon.index) })
                .overlay(alignment: .leading) {
                    if icon.followsDivider {
                        Rectangle()
                            .fill(Color(nsColor: .separatorColor))
                            .frame(width: 1, height: Row.iconSize)
                            // Occupy the existing gap so scrolling and hit targets stay aligned.
                            .offset(x: -(Row.spacing + 1) / 2)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .id(icon.id)
                .onHover {
                    if $0 {
                        switcher.hoverSelectIconRow(index: icon.index)
                    } else {
                        switcher.hoverSelectIconRowEnded(index: icon.index)
                    }
                }
        }
        if layout.isWrapped {
            RevealingScrollView(axis: .vertical, target: icons.first(where: \.isSelected)?.id, items: icons.map(\.id),
                                isDisabled: layout.rows <= layout.visibleRows, animates: animatesFastScrolling) {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(tileWidth), spacing: Row.spacing),
                                         count: layout.columns), spacing: 0) {
                    tiles.frame(height: Row.rowHeight)
                }
            }
            .frame(width: layout.appRowContentWidth, height: layout.iconAreaHeight)
            .contentShape(Rectangle())
        } else {
            let hidden = icons.count > layout.visibleIconCount ? switcher.iconRowPager.first : 0
            HStack(alignment: .center, spacing: Row.spacing) { tiles }
                .frame(height: Row.rowHeight, alignment: .center)
                .offset(x: -CGFloat(hidden) * (tileWidth + Row.spacing))
                .animation(instantSelection ? nil : .easeOut(duration: SwitcherIconPager.animationDuration),
                           value: hidden)
                .frame(width: layout.appRowContentWidth, height: Row.rowHeight, alignment: .leading)
                .clipped()
                .contentShape(Rectangle())
        }
    }

    // MARK: - Entries

    /// Before macOS 26 an animated scroll can be dropped during fast
    /// navigation, so those versions scroll at once.
    private var animatesFastScrolling: Bool {
        guard !instantSelection, #available(macOS 26, *) else { return false }
        return true
    }

    private func preview(of window: SwitcherItem) -> CGImage? {
        window.previewWindowID.flatMap { switcher.previews[$0] }
    }

    private func commit(_ index: Int) {
        guard switcher.windows.indices.contains(index), switcher.windows[index].id != closingID else { return }
        switcher.select(index: index)
        switcher.commitSession()
    }

    private func close(_ window: SwitcherItem) {
        closingID = window.id
        switcher.closeWindow(window)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { closingID = nil }
    }

    private func hover(_ index: Int, _ isHovering: Bool) {
        if isHovering {
            switcher.hoverSelect(index: index)
        } else {
            switcher.hoverSelectEnded(index: index)
        }
    }
}

/// A scroll view that keeps the selected entry on screen.
private struct RevealingScrollView<ID: Hashable, Content: View>: View {
    let axis: Axis.Set
    let target: ID?
    let items: [ID]
    var anchor: UnitPoint?
    var isDisabled = false
    let animates: Bool
    @ViewBuilder let content: Content

    /// A search can keep the selected index while the entry under it changes,
    /// and closing a window can move the selected entry without changing it.
    private struct Contents: Equatable {
        let target: ID?
        let items: [ID]
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(axis, showsIndicators: false) { content }
                .scrollDisabled(isDisabled)
                // The reverse shortcut opens on the last item, which is selected
                // before this view exists, so no change fires to reveal it.
                .onAppear { reveal(in: proxy, animated: false) }
                .onChange(of: Contents(target: target, items: items)) { reveal(in: proxy, animated: animates) }
                // A search can resize the strip without moving the selection.
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { _ in
                    DispatchQueue.main.async { reveal(in: proxy, animated: false) }
                }
        }
    }

    private func reveal(in proxy: ScrollViewProxy, animated: Bool) {
        guard let target else { return }
        withAnimation(animated ? .easeOut(duration: 0.15) : nil) { proxy.scrollTo(target, anchor: anchor) }
    }
}

// MARK: - Tiles

private extension SwitcherItem {
    /// The line under an app's name.
    var detail: String? { windowDetail(noOpenWindow: L10n.shared.s.switcherNoOpenWindow) }
}

private extension View {
    /// The selectable shape every entry sits on.
    func switcherTile(_ shape: some InsettableShape, for window: SwitcherItem, fill: Color, stroke: Color,
                      lineWidth: CGFloat, onCommit: @escaping () -> Void) -> some View {
        let strings = L10n.shared.s
        return background(shape.fill(fill))
            .overlay(shape.strokeBorder(stroke, lineWidth: lineWidth))
            .contentShape(shape)
            .onTapGesture(perform: onCommit)
            .accessibilityLabel(window.spokenLabel(noOpenWindow: strings.switcherNoOpenWindow,
                                                   hiddenApp: strings.panelHiddenItem,
                                                   otherDesktop: strings.switcherOtherDesktop))
    }
}

private struct SwitcherWindowTitleChip: View {
    let window: SwitcherItem
    let isSelected: Bool
    let onCommit: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            if window.isMinimized {
                Image(systemName: "minus.rectangle").font(.system(size: 9, weight: .semibold))
            }
            if window.isOnHiddenSpace {
                Image(systemName: "rectangle.stack").font(.system(size: 9, weight: .semibold))
            }
            Text(window.windowLabel(noOpenWindow: L10n.shared.s.switcherNoOpenWindow))
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium))
        .foregroundStyle(isSelected ? Color.primary : Color.secondary)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .frame(maxWidth: Row.simpleTitleChipMaxWidth)
        .switcherTile(Capsule(style: .continuous), for: window,
                      fill: isSelected ? SwitcherIconStyle.tileSelected : SwitcherIconStyle.tile,
                      stroke: isSelected ? Color.accentColor.opacity(0.9) : SwitcherIconStyle.stroke,
                      lineWidth: isSelected ? 1.15 : 1, onCommit: onCommit)
    }
}

private struct SwitcherIconTile: View {
    let window: SwitcherItem
    let windowCount: Int
    let showsWindowTitle: Bool
    let isSelected: Bool
    let animatesSelection: Bool
    let onCommit: () -> Void

    /// An icon that stands for an app names no window.
    private var spokenApp: String {
        [window.appName, window.isAppHidden ? L10n.shared.s.panelHiddenItem : nil,
         windowCount == 1 && window.isOnHiddenSpace ? L10n.shared.s.switcherOtherDesktop : nil]
            .compactMap { $0 }.joined(separator: ", ")
    }

    var body: some View {
        let tile = VStack(spacing: Row.iconTileSpacing) {
            ZStack(alignment: .topTrailing) {
                SwitcherAppIcon(window: window, size: isSelected ? Row.selectedIconSize : Row.iconSize, badge: 18)
                if windowCount > 1 {
                    Text("\(windowCount)")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Capsule(style: .continuous).fill(Color.accentColor))
                        .offset(x: -2, y: 2)
                } else if window.isOnHiddenSpace {
                    Image(systemName: "rectangle.stack")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Color.white)
                        .frame(width: 18, height: 16)
                        .background(RoundedRectangle(cornerRadius: 5).fill(Color.accentColor))
                        .offset(x: 1, y: -1)
                } else if window.isMinimized || window.isFullscreen {
                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 12, height: 12)
                        .offset(x: 1, y: -1)
                }
            }
            .frame(width: Row.selectedIconSize, height: Row.selectedIconSize, alignment: .bottom)
            Text(showsWindowTitle ? window.displayTitle : window.appName)
                .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                .lineLimit(1)
                .frame(width: showsWindowTitle ? Row.windowLabelWidth : Row.iconLabelWidth, height: Row.iconTitleHeight)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, Row.iconTileVerticalPadding)
        .switcherTile(rounded(16), for: window, fill: isSelected ? SwitcherIconStyle.tileSelected : Color.clear,
                      stroke: isSelected ? Color.accentColor.opacity(0.92) : Color.clear, lineWidth: 1.5,
                      onCommit: onCommit)
        .scaleEffect(isSelected ? 1 : 0.96)
        .animation(animatesSelection ? .spring(response: 0.24, dampingFraction: 0.82) : nil, value: isSelected)
        if showsWindowTitle {
            tile
        } else {
            tile.accessibilityLabel(spokenApp)
        }
    }
}

private struct SwitcherWindowPreviewTile: View {
    let window: SwitcherItem
    let preview: CGImage?
    let isSelected: Bool
    let minimal: Bool
    let instantSelection: Bool
    let onCommit: () -> Void
    let onClose: () -> Void

    @State private var isHovering = false

    var body: some View {
        VStack(spacing: 6) {
            SwitcherThumbnail(window: window, preview: preview,
                              fill: minimal ? Color.clear : Color.primary.opacity(0.055)) {
                window.isAppEntry ? SwitcherAppIcon(window: window, size: Row.appEntryIconSize, badge: 18)
                    : SwitcherAppIcon(window: window, size: 72, badge: 20)
            }
            .overlay(alignment: .bottomLeading) {
                if !minimal {
                    SwitcherStatusBadges(window: window, size: CGSize(width: 20, height: 18), symbolSize: 9, spacing: 4)
                        .padding(7)
                }
            }
            .overlay(alignment: .topLeading) {
                SwitcherCloseButton(window: window, isShown: !minimal && isHovering, isProminent: false,
                                    animates: !instantSelection, onClose: onClose)
                    .padding(5)
            }
            .frame(width: Row.previewCardWidth - 16, height: Row.previewCardHeight - (minimal ? 16 : 38))

            // The header above already names the app.
            if !minimal, let detail = window.detail {
                Text(detail)
                    .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: Row.previewCardWidth - 20)
            }
        }
        .padding(8)
        .frame(width: Row.previewCardWidth, height: Row.previewCardHeight)
        .switcherTile(rounded(14), for: window,
                      fill: isSelected ? SwitcherIconStyle.tileSelected : minimal ? .clear : SwitcherIconStyle.tile,
                      stroke: isSelected ? Color.accentColor.opacity(0.9) : minimal ? .clear : SwitcherIconStyle.stroke,
                      lineWidth: isSelected ? 1.25 : 1, onCommit: onCommit)
        .onHover { isHovering = $0 }
    }
}

private struct WindowCard: View {
    let window: SwitcherItem
    let preview: CGImage?
    let isSelected: Bool
    let minimal: Bool
    let animatesSelection: Bool
    let onCommit: () -> Void
    let onClose: () -> Void

    @State private var isHovering = false

    private static let appBadgeSize: CGFloat = 32
    /// App artwork is drawn on the system icon grid, which leaves a clear
    /// margin around it (measured at 9.4% of the side on every app checked).
    private static let appBadgeArtworkInset: CGFloat = (appBadgeSize * 0.094).rounded()

    var body: some View {
        let scale = PreviewSizing.switcherScale
        VStack(spacing: SwitcherGridCard.titleSpacing) {
            SwitcherThumbnail(window: window, preview: preview,
                              fill: minimal ? Color.clear : Color.white.opacity(0.06)) {
                if window.isAppEntry {
                    // An app with no window has nothing to take a thumbnail of.
                    VStack(spacing: 9) {
                        SwitcherAppIcon(window: window, size: 84 * scale, badge: 22 * scale)
                        Text(L10n.shared.s.switcherNoOpenWindow)
                            .font(.system(size: 11 * scale, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                } else {
                    SwitcherAppIcon(window: window, size: SwitcherGridCard.fallbackIconSize, badge: 22 * scale)
                }
            }
            // One row along the bottom of the thumbnail: the app on the left,
            // the window's state on the right, sharing a baseline.
            .overlay(alignment: .bottom) {
                if !minimal {
                    HStack(alignment: .bottom, spacing: 8) {
                        // Without a thumbnail the app icon already fills the card,
                        // so the small corner badge would only repeat it.
                        if preview != nil {
                            SwitcherAppIcon(window: window, size: Self.appBadgeSize, badge: 12, shadow: 3)
                                .padding(.leading, -Self.appBadgeArtworkInset)
                                .padding(.bottom, -Self.appBadgeArtworkInset)
                        }
                        Spacer(minLength: 0)
                        SwitcherStatusBadges(window: window, size: CGSize(width: 22, height: 20), symbolSize: 10,
                                             spacing: 5)
                    }
                    .padding(7)
                }
            }
            .overlay(alignment: .topLeading) {
                SwitcherCloseButton(window: window, isShown: !minimal && isHovering, isProminent: true, animates: true,
                                    onClose: onClose)
                    .padding(6)
            }
            .frame(width: SwitcherGridCard.thumbnailWidth,
                   height: SwitcherGridCard.thumbnailHeight
                       + (minimal ? SwitcherGridCard.titleSpacing + SwitcherGridCard.titleHeight : 0))

            if !minimal {
                VStack(spacing: 2) {
                    ScrollingTitle(text: window.displayTitle, weight: isSelected ? .semibold : .regular,
                                   width: SwitcherGridCard.titleWidth, alignment: .center, scrolls: isHovering)
                        .foregroundStyle(isSelected ? .primary : .secondary)
                    if let subtitle = window.displaySubtitle {
                        Text(subtitle)
                            .font(.system(size: 10.5, weight: .medium))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(.tertiary)
                    }
                }
                .frame(height: SwitcherGridCard.titleHeight, alignment: .top)
                .frame(maxWidth: SwitcherGridCard.titleWidth)
            }
        }
        .padding(SwitcherGridCard.padding)
        .frame(width: SwitcherGridCard.width, height: SwitcherGridCard.height)
        .switcherTile(rounded(14), for: window, fill: isSelected ? Color.white.opacity(0.14) : Color.clear,
                      stroke: isSelected ? Color.accentColor : Color.clear, lineWidth: 2, onCommit: onCommit)
        .onHover { isHovering = $0 }
        .scaleEffect(isSelected ? 1.0 : 0.97)
        .animation(animatesSelection ? .spring(response: 0.25, dampingFraction: 0.8) : nil, value: isSelected)
    }
}

// MARK: - Pieces of a tile

/// A panel of the icon row.
private struct SwitcherIconRowSurface: View {
    let cornerRadius: CGFloat
    var fill = SwitcherIconStyle.surfaceRaised
    var stroke = SwitcherIconStyle.stroke
    var contrast = HUDBackdrop.Contrast.standard

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @AppStorage(DefaultsKey.liquidGlassEnabled) private var liquidGlassEnabled = false

    var body: some View {
        if HUDBackdrop.drawsLiquidGlass(enabled: liquidGlassEnabled, reduceTransparency: reduceTransparency) {
            // The backdrop draws its own edge.
            HUDBackdrop(cornerRadius: cornerRadius, contrast: contrast)
        } else {
            rounded(cornerRadius)
                .fill(fill)
                .overlay(rounded(cornerRadius).strokeBorder(stroke, lineWidth: 1))
        }
    }
}

/// An app's icon, marked when the app is hidden.
private struct SwitcherAppIcon: View {
    let window: SwitcherItem
    let size: CGFloat
    let badge: CGFloat
    var shadow: CGFloat = 0

    var body: some View {
        if let icon = window.appIcon {
            Image(nsImage: icon)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
                // A zero radius alone would still darken the icon's edges.
                .shadow(color: Color.black.opacity(shadow > 0 ? 0.33 : 0), radius: shadow)
                .overlay(alignment: .bottomTrailing) {
                    if window.isAppHidden {
                        Image(systemName: "eye.slash.fill")
                            .font(.system(size: badge * 0.48, weight: .bold))
                            .foregroundStyle(Color.white)
                            .frame(width: badge, height: badge)
                            .background(Circle().fill(Color.black.opacity(0.72)))
                            .overlay(Circle().strokeBorder(Color.white.opacity(0.68), lineWidth: 1))
                            .accessibilityHidden(true)
                    }
                }
        }
    }
}

/// A window's picture, or its stand-in until one arrives.
private struct SwitcherThumbnail<Fallback: View>: View {
    let window: SwitcherItem
    let preview: CGImage?
    let fill: Color
    @ViewBuilder let fallback: Fallback

    var body: some View {
        ZStack {
            rounded(10).fill(fill)
            if let preview {
                Image(decorative: preview, scale: 2)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .clipShape(rounded(8))
                    .padding(5)
            } else {
                fallback
            }
        }
    }
}

private struct SwitcherStatusBadges: View {
    let window: SwitcherItem
    let size: CGSize
    let symbolSize: CGFloat
    let spacing: CGFloat

    private var symbols: [String] {
        [window.isMinimized ? "minus.rectangle" : nil,
         window.isFullscreen ? "arrow.up.left.and.arrow.down.right" : nil,
         window.isOnHiddenSpace ? "rectangle.stack" : nil].compactMap { $0 }
    }

    var body: some View {
        HStack(spacing: spacing) {
            ForEach(symbols, id: \.self) { symbol in
                Image(systemName: symbol)
                    .font(.system(size: symbolSize, weight: .bold))
                    .foregroundStyle(Color.white.opacity(0.9))
                    .frame(width: size.width, height: size.height)
                    .background(rounded(6).fill(Color.black.opacity(0.46)))
            }
        }
        .accessibilityHidden(true)
    }
}

/// Appears on the entry under the pointer.
private struct SwitcherCloseButton: View {
    let window: SwitcherItem
    let isShown: Bool
    /// Red on the large grid cards, quiet on the small tiles.
    let isProminent: Bool
    let animates: Bool
    let onClose: () -> Void

    @State private var isHovering = false

    var body: some View {
        let isShown = isShown && window.windowID != nil
        Button(action: onClose) {
            if isProminent {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 19, weight: .medium))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(Color.white.opacity(isHovering ? 0.95 : 0.72),
                                     Color(red: 1.0, green: 0.38, blue: 0.33).opacity(isHovering ? 1 : 0.92))
                    .frame(width: 26, height: 26)
                    .contentShape(Circle())
            } else {
                Image(systemName: isHovering ? "xmark.circle.fill" : "xmark.circle")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(isHovering ? Color.primary : Color.secondary)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .opacity(isShown ? 1 : 0)
        .animation(animates ? .easeOut(duration: 0.12) : nil, value: isShown)
        .allowsHitTesting(isShown)
        .help(L10n.shared.s.dockPreviewCloseWindow)
        .accessibilityLabel(L10n.shared.s.dockPreviewCloseWindow)
    }
}
