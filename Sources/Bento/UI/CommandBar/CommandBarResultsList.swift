// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import SwiftUI

/// The launcher's results. It only draws the rows on screen, and a key only
/// redraws the rows it changed.
struct CommandBarResultsList: NSViewRepresentable {
    let rows: [CommandBarEntry]
    let headings: [Int: String]
    let selectedIndex: Int
    let layout: CommandBarListLayout
    /// The island and its drop are black in both appearances.
    let alwaysDark: Bool
    let content: (CommandBarEntry, Int) -> CommandBarRowContent
    let label: (CommandBarEntry) -> String
    let activate: (CommandBarEntry) -> Void
    let hover: (Int) -> Void

    static let rowWidth = CommandBarView.width - CommandBarListLayout.padding * 2

    static func layout(rows: [CommandBarEntry], headings: [Int: String],
                       subtitle: (CommandBarEntry) -> CommandBarRowContent.Subtitle) -> CommandBarListLayout {
        CommandBarListLayout(rowHeights: rows.map { entry in
            let lines: Int
            switch subtitle(entry) {
            case .none: lines = 0
            case .plain: lines = 1
            case .warning(_, let count): lines = count
            }
            return CommandBarRowPainter.height(isAnswer: entry.isAnswer, subtitleLines: lines)
        }, headings: Set(headings.keys))
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.verticalScrollElasticity = .automatic
        let view = CommandBarResultsView()
        scroll.documentView = view
        view.watch(scroll.contentView)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? CommandBarResultsView else { return }
        scroll.appearance = alwaysDark ? NSAppearance(named: .darkAqua) : nil
        // The bar shows more than fits when nothing is typed, and a list with
        // no scrollbar looks like a list that ends there.
        scroll.hasVerticalScroller = rows.count > 14
        view.show(self)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? CommandBarView.width, height: min(layout.height, CommandBarView.listCeiling))
    }
}

final class CommandBarResultsView: NSView {
    private var list: CommandBarResultsList?
    /// What each visible line last drew, to redraw only the ones that changed.
    private var drawn: [Int: CommandBarRowContent] = [:]
    private var hovered: Int?
    /// The row pressed, by what it shows too: a refresh can reuse an id.
    private var pressed: (index: Int, id: String, title: String, subtitle: String, value: String?)?
    private var pressIsInside = false
    private var thumbnails: [String: Task<Void, Never>] = [:]
    private var loadingIcons: Set<String> = []
    /// Thumbnails that couldn't be read, not asked for again while listed.
    private var missingThumbnails: Set<String> = []
    private var announcedLabel: String?
    private var elements: [CommandBarRowElement]?

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    /// Rows are drawn as they come into view, so scrolling waits for them.
    override class var isCompatibleWithResponsiveScrolling: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways,
                                                              .inVisibleRect], owner: self))
        setAccessibilityElement(true)
        setAccessibilityRole(.list)
    }

    required init?(coder: NSCoder) { nil }

    deinit { thumbnails.values.forEach { $0.cancel() } }

    func show(_ list: CommandBarResultsList) {
        let old = self.list
        self.list = list
        let moved = old?.layout != list.layout
        let rowsChanged = moved || old?.rows.map(\.id) != list.rows.map(\.id)
        if moved { setFrameSize(NSSize(width: CommandBarView.width, height: list.layout.height)) }
        if rowsChanged {
            hovered = nil
            elements = nil
            missingThumbnails = missingThumbnails.filter { name in
                list.rows.contains { $0.icon == .clipboardImage(name: name) }
            }
            thumbnails = thumbnails.filter { name, task in
                let shown = list.rows.contains { $0.icon == .clipboardImage(name: name) }
                if !shown { task.cancel() }
                return shown
            }
        }
        if moved || old?.headings != list.headings {
            drawn = [:]
            needsDisplay = true
        } else {
            for (index, content) in drawn {
                guard list.rows.indices.contains(index) else { continue }
                if list.content(list.rows[index], index) != content {
                    setNeedsDisplay(frame(ofRow: index))
                }
            }
            if let before = old?.selectedIndex, before != list.selectedIndex {
                for index in [before, list.selectedIndex] where list.rows.indices.contains(index) {
                    setNeedsDisplay(frame(ofRow: index))
                }
            }
        }
        // The field keeps the keyboard, so VoiceOver hears it from here, once
        // for each thing it would say.
        let selected = list.rows.indices.contains(list.selectedIndex) ? list.rows[list.selectedIndex] : nil
        let label = selected.map { "\($0.id)\u{0}\(list.label($0))" }
        defer { announcedLabel = label }
        if old?.selectedIndex != list.selectedIndex || label != announcedLabel {
            NSAccessibility.post(element: self, notification: .selectedChildrenChanged)
        }
        if rowsChanged { updateToolTips() }
        if old == nil || old?.selectedIndex != list.selectedIndex || old?.rows.first?.id != list.rows.first?.id {
            reveal(list.selectedIndex)
        }
    }

    private func frame(ofRow index: Int) -> NSRect {
        guard let span = list?.layout.rows[index] else { return .zero }
        return NSRect(x: CommandBarListLayout.padding, y: span.y, width: CommandBarResultsList.rowWidth,
                      height: span.height)
    }

    private func reveal(_ index: Int) {
        guard let list, list.rows.indices.contains(index), let clip = enclosingScrollView?.contentView else { return }
        let span = list.layout.reveal(index)
        // SwiftUI sizes the list after it updates, so the height it will have
        // decides what fits.
        let height = min(list.layout.height, CommandBarView.listCeiling)
        var top = clip.bounds.minY
        if span.y < top { top = span.y } else if span.maxY > top + height { top = span.maxY - height }
        top = min(max(0, top), max(0, list.layout.height - height))
        guard top != clip.bounds.minY else { return }
        clip.scroll(to: NSPoint(x: 0, y: top))
        enclosingScrollView?.reflectScrolledClipView(clip)
    }

    // MARK: Drawing

    /// The rows in view now, and one more each way.
    private var rowsInView: Range<Int> {
        guard let list, let clip = enclosingScrollView?.contentView.bounds else { return 0..<0 }
        return list.layout.rows(from: clip.minY - 44, to: clip.maxY + 44)
    }

    /// The layer behind a list holds all of it, so drawing on request drew
    /// the rows nobody could see too. Those wait until they come into view.
    fileprivate func watch(_ clip: NSClipView) {
        clip.postsBoundsChangedNotifications = true
        clip.postsFrameChangedNotifications = true
        for name in [NSView.boundsDidChangeNotification, NSView.frameDidChangeNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(viewMoved), name: name, object: clip)
        }
    }

    @objc private func viewMoved() {
        for index in rowsInView where drawn[index] == nil { setNeedsDisplay(area(ofRow: index)) }
    }

    /// A row with the heading above it.
    private func area(ofRow index: Int) -> NSRect {
        guard let heading = list?.layout.headings[index] else { return frame(ofRow: index) }
        return frame(ofRow: index).union(NSRect(x: 0, y: heading.y, width: 1, height: heading.height))
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let list else { return }
        CommandBarRowPainter.prepare()
        let inView = rowsInView
        for index in list.layout.rows(from: dirtyRect.minY, to: dirtyRect.maxY) {
            guard inView.contains(index) else {
                // Its place was cleared, so it is drawn when it comes into view.
                if needsToDraw(area(ofRow: index)) { drawn[index] = nil }
                continue
            }
            if let heading = list.headings[index], let span = list.layout.headings[index] {
                CommandBarRowPainter.drawHeading(heading, in: NSRect(
                    x: CommandBarListLayout.padding, y: span.y, width: CommandBarResultsList.rowWidth,
                    height: span.height))
            }
            let rect = frame(ofRow: index)
            guard needsToDraw(rect.insetBy(dx: -4, dy: -4)) else { continue }
            let entry = list.rows[index]
            let content = list.content(entry, index)
            drawn[index] = content
            switch content.icon {
            case .clipboardImage(let name): loadThumbnail(name)
            case .appIcon(let path), .filePath(let path): loadIcon(path)
            case .symbol, .color: break
            }
            CommandBarRowPainter.draw(content, in: rect, isSelected: index == list.selectedIndex,
                                      isPressed: pressIsInside && pressed?.index == index)
        }
        // Rows scrolled out of reach are drawn again when they come back.
        if drawn.count > 60 {
            let near = list.layout.rows(from: visibleRect.minY - 200, to: visibleRect.maxY + 200)
            drawn = drawn.filter { near.contains($0.key) }
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    /// Decoded off the main thread, once per image while it is listed.
    private func loadThumbnail(_ name: String) {
        let source = ClipboardImageStore.ThumbnailSource.stored(name: name)
        guard thumbnails[name] == nil, !missingThumbnails.contains(name),
              ClipboardImageStore.cachedThumbnail(source) == nil else { return }
        thumbnails[name] = Task { @MainActor [weak self] in
            let image = await ClipboardImageStore.loadThumbnail(source)
            // Done, so a thumbnail the cache drops later can load again.
            if !Task.isCancelled {
                self?.thumbnails[name] = nil
                if image == nil { self?.missingThumbnails.insert(name) }
            }
            guard !Task.isCancelled, image != nil, let self else { return }
            self.redrawRows { $0 == .clipboardImage(name: name) }
        }
    }

    private func loadIcon(_ path: String) {
        guard CommandBarIconCache.cached(path) == nil, loadingIcons.insert(path).inserted else { return }
        CommandBarIconCache.load(path) { [weak self] in
            self?.loadingIcons.remove(path)
            self?.redrawRows { $0 == .appIcon(path: path) || $0 == .filePath(path) }
        }
    }

    private func redrawRows(where matches: (CommandBarEntry.Icon) -> Bool) {
        guard let list else { return }
        for index in list.layout.rows(from: visibleRect.minY, to: visibleRect.maxY)
        where matches(list.rows[index].icon) {
            setNeedsDisplay(frame(ofRow: index))
        }
    }

    // MARK: Pointer

    private func row(at event: NSEvent) -> Int? {
        let point = convert(event.locationInWindow, from: nil)
        guard visibleRect.contains(point), let index = list?.layout.row(at: point.y),
              frame(ofRow: index).contains(point) else { return nil }
        return index
    }

    override func mouseMoved(with event: NSEvent) { pointerMoved(event) }
    override func mouseEntered(with event: NSEvent) { pointerMoved(event) }
    override func mouseExited(with event: NSEvent) { hovered = nil }

    private func pointerMoved(_ event: NSEvent) {
        let index = row(at: event)
        guard index != hovered else { return }
        hovered = index
        if let index { list?.hover(index) }
    }

    override func mouseDown(with event: NSEvent) {
        guard let list, let index = row(at: event) else { return }
        let entry = list.rows[index]
        pressed = (index, entry.id, entry.title, entry.subtitle, entry.answerValue)
        pressIsInside = true
        setNeedsDisplay(frame(ofRow: index))
    }

    override func mouseDragged(with event: NSEvent) {
        guard let pressed else { return }
        let inside = row(at: event) == pressed.index
        guard inside != pressIsInside else { return }
        pressIsInside = inside
        redrawPressed()
    }

    /// A click runs the row it pressed. A refresh between pressing and
    /// letting go can put another row on that line, and that one must not run.
    override func mouseUp(with event: NSEvent) {
        defer {
            redrawPressed()
            pressed = nil
            pressIsInside = false
        }
        guard let list, let pressed, row(at: event) == pressed.index,
              list.rows.indices.contains(pressed.index) else { return }
        let entry = list.rows[pressed.index]
        guard entry.id == pressed.id, entry.title == pressed.title, entry.subtitle == pressed.subtitle,
              entry.answerValue == pressed.value else { return }
        list.activate(list.rows[pressed.index])
    }

    private func redrawPressed() {
        guard let pressed, list?.rows.indices.contains(pressed.index) == true else { return }
        setNeedsDisplay(frame(ofRow: pressed.index))
    }

    // MARK: Full titles

    /// A row's whole title under the pointer, for one cut short. One area per
    /// row, because the system asks an area for its text only once.
    private func updateToolTips() {
        removeAllToolTips()
        guard let list else { return }
        for index in list.rows.indices.prefix(300) where !list.rows[index].isAnswer {
            addToolTip(frame(ofRow: index), owner: self, userData: nil)
        }
    }
}

extension CommandBarResultsView: NSViewToolTipOwner {
    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint,
              userData data: UnsafeMutableRawPointer?) -> String {
        guard let list, let index = list.layout.row(at: point.y), !list.rows[index].isAnswer else { return "" }
        return list.rows[index].title
    }
}

// MARK: - VoiceOver

extension CommandBarResultsView {
    override func accessibilityChildren() -> [Any]? {
        guard let list else { return [] }
        if let elements { return elements }
        var built: [CommandBarRowElement] = []
        for (index, entry) in list.rows.enumerated() {
            if list.headings[index] != nil {
                built.append(CommandBarRowElement(owner: self, index: index, rowID: nil))
            }
            built.append(CommandBarRowElement(owner: self, index: index, rowID: entry.id))
        }
        elements = built
        return built
    }

    override func accessibilitySelectedChildren() -> [Any]? {
        accessibilityChildren()?.filter { ($0 as? CommandBarRowElement)?.isAccessibilitySelected() == true }
    }

    fileprivate func accessibilityText(_ element: CommandBarRowElement) -> String? {
        guard let list, list.rows.indices.contains(element.index) else { return nil }
        guard let rowID = element.rowID else { return list.headings[element.index] }
        let entry = list.rows[element.index]
        return entry.id == rowID ? list.label(entry) : nil
    }

    fileprivate func accessibilityFrame(_ element: CommandBarRowElement) -> NSRect {
        guard let list, let window, list.rows.indices.contains(element.index) else { return .zero }
        var rect = frame(ofRow: element.index)
        if element.rowID == nil {
            guard let span = list.layout.headings[element.index] else { return .zero }
            rect.origin.y = span.y
            rect.size.height = span.height
        }
        return window.convertToScreen(convert(rect, to: nil))
    }

    fileprivate func accessibilitySelected(_ element: CommandBarRowElement) -> Bool {
        element.rowID != nil && list?.selectedIndex == element.index
    }

    fileprivate func accessibilityPress(_ element: CommandBarRowElement) -> Bool {
        guard let list, let rowID = element.rowID, list.rows.indices.contains(element.index),
              list.rows[element.index].id == rowID else { return false }
        list.activate(list.rows[element.index])
        return true
    }
}

/// One row or heading as VoiceOver sees it. It reads everything when asked,
/// so it never describes a row that has changed.
private final class CommandBarRowElement: NSAccessibilityElement {
    let index: Int
    /// Nil for a heading.
    let rowID: String?
    private weak var owner: CommandBarResultsView?

    init(owner: CommandBarResultsView, index: Int, rowID: String?) {
        self.owner = owner
        self.index = index
        self.rowID = rowID
        super.init()
        setAccessibilityParent(owner)
        setAccessibilityRole(rowID == nil ? .staticText : .button)
    }

    override func accessibilityLabel() -> String? { rowID == nil ? nil : owner?.accessibilityText(self) }
    override func accessibilityValue() -> Any? { rowID == nil ? owner?.accessibilityText(self) : nil }
    override func accessibilityFrame() -> NSRect { owner?.accessibilityFrame(self) ?? .zero }
    override func isAccessibilitySelected() -> Bool { owner?.accessibilitySelected(self) ?? false }
    override func accessibilityPerformPress() -> Bool { owner?.accessibilityPress(self) ?? false }
}
