// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit

/// Finds which part of a status item a click is on. It uses the rects where the
/// button draws its icon and title, and lays the title out again inside its rect.
enum MenuBarTitleHitTest {
    /// Names one clickable part of a title. It isn't drawn. The value is a
    /// string, so two equal titles still compare equal.
    static let mark = NSAttributedString.Key("BentoMenuBarMark")

    /// A marked part of a title, as tall as the line it's on.
    struct Region {
        let mark: String
        let frame: CGRect
    }

    /// The pointer on screen, in AppKit's coordinates. Tests replace it.
    static var pointer: () -> NSPoint = { NSEvent.mouseLocation }

    /// Where `event` clicked in `button`, or nil for a press with no position,
    /// such as one from VoiceOver or the keyboard. AppKit can still report the
    /// previous mouse event then, so an old event or one outside the button
    /// doesn't count.
    ///
    /// macOS 27 draws status items in another process and hands the app a
    /// click without the place it landed: every click came in at the middle of
    /// the item. So the pointer is read against where the item is on screen,
    /// which Accessibility knows (`itemFrame`, by default the button's own
    /// accessibility frame). The event's own position is the fallback.
    static func point(of event: NSEvent?, in button: NSView, itemFrame: CGRect? = nil,
                      now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> CGPoint? {
        guard let event,
              [.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp].contains(event.type),
              (0...0.5).contains(now - event.timestamp) else { return nil }
        let bounds = button.bounds.insetBy(dx: -4, dy: -4)
        let frame = itemFrame ?? button.accessibilityFrame()
        let pointer = pointer()
        let padded = frame.insetBy(dx: -4, dy: -4)
        // The status item can be shorter than the menu bar. macOS still
        // sends it clicks in the strip above it, including the screen edge.
        let top = pointer.y > padded.maxY && pointer.x >= frame.minX && pointer.x <= frame.maxX
            ? NSScreen.screens.first { $0.frame.contains(CGPoint(x: pointer.x, y: frame.midY)) }?.frame.maxY
            : nil
        if frame.width > 0, frame.height > 0,
           (padded.contains(pointer) || top.map { pointer.y <= $0 && $0 - frame.maxY <= 24 } == true) {
            let x = (pointer.x - frame.minX) / frame.width * button.bounds.width
            let up = min(1, max(0, (pointer.y - frame.minY) / frame.height)) * button.bounds.height
            return CGPoint(x: x, y: button.isFlipped ? button.bounds.height - up : up)
        }
        let point = button.convert(event.locationInWindow, from: nil)
        return bounds.contains(point) ? point : nil
    }

    /// The mark nearest `point`, or nil when the icon is nearer.
    static func mark(at point: CGPoint, in button: NSButton) -> String? {
        guard let cell = button.cell as? NSButtonCell else { return nil }
        // A hidden icon is an empty image, whose rect means nothing.
        let iconIsDrawn = (button.image?.size.width ?? 0) > 0 && button.imagePosition != .noImage
        return mark(at: point,
                    icon: iconIsDrawn ? cell.imageRect(forBounds: button.bounds) : nil,
                    regions: regions(in: button.attributedTitle,
                                     titleRect: cell.titleRect(forBounds: button.bounds)))
    }

    /// Within the title's lines, the nearer line wins. In the padding above
    /// or below, align with the reading at that x before breaking a tie by line.
    static func mark(at point: CGPoint, icon: CGRect?, regions: [Region]) -> String? {
        func distance(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
            max(low - value, value - high, 0)
        }
        func across(_ rect: CGRect) -> CGFloat { distance(point.x, rect.minX, rect.maxX) }
        func down(_ rect: CGRect) -> CGFloat { distance(point.y, rect.minY, rect.maxY) }
        let inPadding = regions.allSatisfy { point.y < $0.frame.minY }
            || regions.allSatisfy { point.y > $0.frame.maxY }
        func distance(to rect: CGRect) -> (CGFloat, CGFloat) {
            inPadding ? (across(rect), down(rect)) : (down(rect), across(rect))
        }
        let nearest = regions.min { distance(to: $0.frame) < distance(to: $1.frame) }
        guard let nearest else { return nil }
        if let icon, across(icon) <= across(nearest.frame) { return nil }
        return nearest.mark
    }

    static func regions(in title: NSAttributedString, titleRect: CGRect) -> [Region] {
        let storage = NSTextStorage(attributedString: title)
        let layout = NSLayoutManager()
        // Wide enough not to wrap, because the button clips its title instead.
        let container = NSTextContainer(size: NSSize(width: max(titleRect.width, ceil(title.size().width) + 1),
                                                     height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)

        var regions: [Region] = []
        storage.enumerateAttribute(mark, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            guard let value = value as? String else { return }
            let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            layout.enumerateLineFragments(forGlyphRange: glyphs) { line, _, _, lineGlyphs, _ in
                let part = layout.boundingRect(forGlyphRange: NSIntersectionRange(glyphs, lineGlyphs), in: container)
                regions.append(Region(mark: value,
                                      frame: CGRect(x: titleRect.minX + part.minX, y: titleRect.minY + line.minY,
                                                    width: part.width, height: line.height)))
            }
        }
        return regions
    }
}
