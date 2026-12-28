// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit

/// What one App Switcher grid card is made of.
enum SwitcherGridCard {
    static var width: CGFloat { 288 * PreviewSizing.switcherScale }
    static var height: CGFloat { 214 * PreviewSizing.switcherScale }
    static let padding: CGFloat = 10
    static let titleSpacing: CGFloat = 7
    /// One 13pt line over one 10.5pt line, 2pt apart, descenders included.
    static let titleHeight: CGFloat = 31
    static var thumbnailWidth: CGFloat { width - padding * 2 }
    static var thumbnailHeight: CGFloat { height - padding * 2 - titleSpacing - titleHeight }
    /// The title band sits inside the thumbnail's width so a long name stops
    /// short of the card's rounded corners.
    static var titleWidth: CGFloat { thumbnailWidth - 8 }
    /// Stands in for a thumbnail that has not arrived, so it has to stay
    /// inside the thumbnail at every preview size (#793).
    static var fallbackIconSize: CGFloat { 80 * PreviewSizing.switcherScale }
}

/// Grid metrics for one switcher session: large cards laid out in as many
/// rows as needed, sized to the screen the panel opens on — no sideways
/// scrolling, no squinting.
struct SwitcherGrid: Equatable {
    var columns = 1
    var rows = 1
    var visibleRows = 1
    var panelSize = CGSize.zero

    // Breathing room scales with the cards, so making previews smaller also
    // keeps the panel from spending that saved space on empty gaps.
    static var spacing: CGFloat { 12 * PreviewSizing.switcherScale }
    static var padding: CGFloat { 20 * PreviewSizing.switcherScale }

    static func compute(count: Int, screenVisibleFrame: CGRect, maxColumns: Int? = nil,
                        searchTopInset: CGFloat = 0) -> SwitcherGrid {
        func fitting(_ space: CGFloat, _ card: CGFloat) -> Int {
            max(1, Int((space - padding * 2 + spacing) / (card + spacing)))
        }
        func length(_ count: Int, _ card: CGFloat) -> CGFloat {
            CGFloat(count) * card + CGFloat(count - 1) * spacing + padding * 2
        }
        let columns = columnCount(itemCount: count, fitByWidth: fitting(screenVisibleFrame.width * 0.92,
                                                                        SwitcherGridCard.width),
                                  userMax: maxColumns)
        let rows = max(1, (count + columns - 1) / columns)
        let visibleRows = min(rows, fitting(screenVisibleFrame.height * 0.85 - searchTopInset, SwitcherGridCard.height))
        return SwitcherGrid(columns: columns, rows: rows, visibleRows: visibleRows,
                            panelSize: CGSize(width: length(columns, SwitcherGridCard.width),
                                              height: length(visibleRows, SwitcherGridCard.height)))
    }

    /// Keeps the same number of rows the screen already requires, but does not
    /// stretch to a full first row when the leftover items would sit almost
    /// empty on the next one. The user's cap can only narrow that.
    static func columnCount(itemCount: Int, fitByWidth: Int, userMax: Int?) -> Int {
        let count = max(itemCount, 1)
        let packed = min(count, max(fitByWidth, 1))
        let rows = (count + packed - 1) / packed
        return max(1, min(packed, (count + rows - 1) / rows, userMax ?? .max))
    }

    /// The entry a row above or below, without wrapping. A shorter last row
    /// takes its last entry.
    static func index(_ index: Int, of count: Int, columns: Int, movingDown: Bool) -> Int {
        guard count > 0 else { return 0 }
        let current = min(max(0, index), count - 1)
        let columns = max(1, columns)
        if !movingDown { return current < columns ? current : current - columns }
        return (current / columns + 1) * columns < count ? min(current + columns, count - 1) : current
    }
}

/// The search chip sits above the first card, including in the transparent
/// icon-row panel. Reserve only the space not already provided by its padding.
enum SwitcherSearchLayout {
    static let chipHeight: CGFloat = 28
    static let edgeInset: CGFloat = 12
    static let contentGap: CGFloat = 8

    static func topInset(query: String, isPinned: Bool, contentPadding: CGFloat) -> CGFloat {
        guard !query.isEmpty || isPinned else { return 0 }
        return max(0, edgeInset + chipHeight + contentGap - contentPadding)
    }
}

struct SwitcherIconRowLayout: Equatable {
    var visibleIconCount = 1
    var appRowContentWidth: CGFloat = 0
    var appRowSurfaceWidth: CGFloat = 0
    var previewContentWidth: CGFloat = 0
    var previewSurfaceWidth: CGFloat = 0
    var simpleTitleSurfaceWidth: CGFloat = 0
    /// The widest content, before the panel's own padding.
    private var widestContent: CGFloat = 0
    var showsShortcutHints = true
    /// Icons per row and how many rows there are.
    var columns = 1
    var rows = 1
    var visibleRows = 1

    var isWrapped: Bool { rows > 1 }

    /// The rows the icon surface shows at once, stacked without gaps: each
    /// row already carries its own vertical margins.
    var iconAreaHeight: CGFloat { CGFloat(max(1, visibleRows)) * Self.rowHeight }

    static var scale: CGFloat { min(PreviewSizing.switcherScale, 1.15) }
    static var iconSize: CGFloat { 68 * scale }
    static var selectedIconSize: CGFloat { 78 * scale }
    static let iconTileSpacing: CGFloat = 5
    static let iconTitleHeight: CGFloat = 14
    static let iconTileVerticalPadding: CGFloat = 5
    static let iconTileVerticalMargin: CGFloat = 3
    static var iconLabelWidth: CGFloat { max(selectedIconSize + 12, 86 * scale) }
    /// Text and padding stay legible instead of shrinking with preview size, so
    /// the row follows the tile's real height and never clips its selection.
    static var rowHeight: CGFloat {
        selectedIconSize + iconTileSpacing + iconTitleHeight
            + 2 * (iconTileVerticalPadding + iconTileVerticalMargin)
    }
    static var appTileWidth: CGFloat { iconLabelWidth + 12 }
    static var windowLabelWidth: CGFloat { 120 * scale }
    static var windowTileWidth: CGFloat { windowLabelWidth + 12 }
    static var previewCardWidth: CGFloat { 220 * scale }
    static var previewCardHeight: CGFloat { 164 * scale }
    static var appEntryIconSize: CGFloat { 66 * scale }
    static var previewHeight: CGFloat { previewCardHeight + 76 * scale }
    static var hintHeight: CGFloat { 28 * scale }
    static var hintGap: CGFloat { 8 * scale }
    static var hintBarWidth: CGFloat { 300 * scale }
    static var rowHorizontalPadding: CGFloat { 8 * scale }
    static var previewPanelPadding: CGFloat { 12 * scale }
    static var padding: CGFloat { 20 * scale }
    static var spacing: CGFloat { 12 * scale }
    static var previewGap: CGFloat { 10 * scale }
    static var simpleTitleHeight: CGFloat { 66 * scale }
    static var simpleTitleGap: CGFloat { 10 * scale }
    static var simpleTitleChipMaxWidth: CGFloat { 180 * scale }
    static var simpleTitlePanelPadding: CGFloat { 10 * scale }
    static let simpleTitleSpacing: CGFloat = 6
    static let simpleTitleScrollPadding: CGFloat = 1

    /// The width `count` items lay out to, including the spacing between them.
    static func rowWidth(_ count: Int, _ itemWidth: CGFloat, spacing: CGFloat = spacing) -> CGFloat {
        CGFloat(max(0, count)) * itemWidth + CGFloat(max(0, count - 1)) * spacing
    }

    /// Whether every preview card is on screen at once, so the scroll view has
    /// nothing to scroll to.
    func previewFitsWithoutScrolling(cardCount: Int) -> Bool {
        Self.rowWidth(cardCount, Self.previewCardWidth) <= previewContentWidth
    }

    /// The widest row the panel has to hold.
    func contentWidth(simpleMode: Bool, windowRow: Bool) -> CGFloat {
        guard simpleMode else { return widestContent }
        return max(appRowSurfaceWidth, windowRow ? 0 : simpleTitleSurfaceWidth,
                   showsShortcutHints ? Self.hintBarWidth : 0)
    }

    /// App-only mode keeps the same icon row and shortcut preference, but
    /// removes the entire preview area so no blank space remains where captures
    /// were. A flat window row names every entry under its icon, so it needs no
    /// separate title strip above the row either.
    func panelSize(simpleMode: Bool, windowRow: Bool) -> CGSize {
        let above = !simpleMode ? Self.previewHeight + Self.previewGap
            : windowRow ? 0 : Self.simpleTitleHeight + Self.simpleTitleGap
        let hints = showsShortcutHints ? Self.hintGap + Self.hintHeight : 0
        return CGSize(width: contentWidth(simpleMode: simpleMode, windowRow: windowRow) + Self.padding * 2,
                      height: above + iconAreaHeight + hints + Self.padding * 2)
    }

    /// Where the preview strip sits: under the selected icon, inside the panel.
    func previewPlacement(selectedApp index: Int, of appCount: Int) -> (contentWidth: CGFloat, leading: CGFloat) {
        let width = max(appRowSurfaceWidth, previewSurfaceWidth)
        let rowLeading = max(0, (width - appRowSurfaceWidth) / 2) + Self.rowHorizontalPadding
        var selectedCenter = rowLeading + appRowContentWidth / 2
        if appCount <= visibleIconCount {
            // A wrapped row puts the selection under its column, not its index.
            let index = min(max(0, index), max(1, appCount) - 1)
            selectedCenter = rowLeading + Self.appTileWidth / 2
                + CGFloat(isWrapped ? index % columns : index) * (Self.appTileWidth + Self.spacing)
        }
        return (width, min(max(0, selectedCenter - previewSurfaceWidth / 2), width - previewSurfaceWidth))
    }

    static func compute(iconCount: Int, selectedWindowCount: Int, maximumWindowCount: Int = 1,
                        sessionScope: SwitcherSessionScope = .allApps, screenVisibleFrame: CGRect,
                        showsShortcutHints: Bool = true, tileWidth: CGFloat = appTileWidth,
                        maxColumns: Int? = nil, searchTopInset: CGFloat = 0) -> SwitcherIconRowLayout {
        let iconCount = max(1, iconCount)
        let windowCount = max(1, selectedWindowCount)
        let maxContentWidth = max(tileWidth, max(320, screenVisibleFrame.width * 0.96) - padding * 2)
        let maxRowWidth = max(tileWidth, maxContentWidth - rowHorizontalPadding * 2)
        // The screen still wins: a cap wider than what fits never overflows it.
        let fitByWidth = max(1, Int((maxRowWidth + spacing) / (tileWidth + spacing)))
        let cap = max(1, min(fitByWidth, maxColumns ?? fitByWidth))
        // Only a user cap wraps: Auto keeps the single row that pages sideways.
        let wraps = maxColumns != nil && iconCount > cap

        var layout = SwitcherIconRowLayout()
        layout.showsShortcutHints = showsShortcutHints
        // Wrapped rows scroll down instead of paging sideways, so every icon
        // counts as visible: that keeps the edge-hover paging switched off.
        layout.visibleIconCount = wraps ? iconCount : min(iconCount, fitByWidth)
        layout.columns = wraps ? cap : layout.visibleIconCount
        layout.rows = wraps ? (iconCount + cap - 1) / cap : 1
        layout.appRowContentWidth = min(rowWidth(wraps ? cap : iconCount, tileWidth), maxRowWidth)
        layout.appRowSurfaceWidth = min(layout.appRowContentWidth + rowHorizontalPadding * 2, maxContentWidth)

        // Reserve room for a pair whenever any app has multiple windows, so a
        // short icon row stays put while the selection changes apps.
        let mostWindows = max(windowCount, maximumWindowCount)
        let reserved = rowWidth(sessionScope == .frontmostApp ? mostWindows : min(2, mostWindows), previewCardWidth)
        let previewCeiling = min(max(previewCardWidth, maxContentWidth - previewPanelPadding * 2),
                                 max(reserved, layout.appRowSurfaceWidth - previewPanelPadding * 2))
        layout.previewContentWidth = min(rowWidth(windowCount, previewCardWidth), previewCeiling)
        layout.previewSurfaceWidth = min(layout.previewContentWidth + previewPanelPadding * 2, maxContentWidth)
        layout.simpleTitleSurfaceWidth = min(
            rowWidth(windowCount, simpleTitleChipMaxWidth, spacing: simpleTitleSpacing)
                + (simpleTitleScrollPadding + simpleTitlePanelPadding) * 2,
            maxContentWidth)
        layout.widestContent = min(max(layout.appRowSurfaceWidth, previewCeiling + previewPanelPadding * 2,
                                       showsShortcutHints ? hintBarWidth : 0), maxContentWidth)

        // Rows beyond what the screen holds scroll.
        let around = max(previewHeight + previewGap, simpleTitleHeight + simpleTitleGap)
            + (showsShortcutHints ? hintGap + hintHeight : 0) + padding * 2 + searchTopInset
        layout.visibleRows = max(1, min(layout.rows, Int((screenVisibleFrame.height * 0.85 - around) / rowHeight)))
        return layout
    }
}

/// The part of an overflowing icon row that is on screen.
struct SwitcherIconPager: Equatable {
    /// How long the pointer must stay on the last visible icon before the
    /// overflow row reveals the next one, then the cadence of later steps, and
    /// how long each one-icon slide takes.
    static let hoverInterval: TimeInterval = 0.24
    static let repeatInterval: TimeInterval = 0.20
    static let animationDuration: TimeInterval = 0.18

    private let count: Int
    private let visible: Int
    /// First icon currently shown, never past either end.
    private(set) var first: Int

    init(count: Int = 0, visible: Int = 1, first: Int = 0) {
        self.count = count
        self.visible = min(max(1, visible), max(1, count))
        self.first = min(max(0, first), max(0, count - self.visible))
    }

    private var last: Int { first + visible - 1 }

    /// Slides just far enough for `index` to stay on screen. Centering would
    /// yank several icons past the pointer at once.
    func revealing(_ index: Int) -> SwitcherIconPager {
        let index = min(max(0, index), max(0, count - 1))
        let first = index < first ? index : max(first, index - visible + 1)
        return SwitcherIconPager(count: count, visible: visible, first: first)
    }

    /// One icon further when the pointer rests on an edge with more behind it,
    /// with the revealed icon to highlight so it stays under the pointer.
    /// Hovering a middle icon must not move the row.
    func stepped(hovering index: Int) -> (pager: SwitcherIconPager, icon: Int)? {
        let index = min(max(0, index), max(0, count - 1))
        if index == last, last < count - 1 {
            let next = SwitcherIconPager(count: count, visible: visible, first: first + 1)
            return (next, next.last)
        }
        if index == first, first > 0 {
            let next = SwitcherIconPager(count: count, visible: visible, first: first - 1)
            return (next, next.first)
        }
        return nil
    }
}
