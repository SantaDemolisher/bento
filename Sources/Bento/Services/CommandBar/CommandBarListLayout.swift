// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import CoreGraphics

/// Where each result and heading goes, worked out from heights that are known
/// up front, so a key never has to measure the list. Pure, so it is tested.
struct CommandBarListLayout: Equatable {
    static let padding: CGFloat = 8
    static let spacing: CGFloat = 1
    static let headingHeight: CGFloat = 20

    struct Span: Equatable {
        let y: CGFloat
        let height: CGFloat
        var maxY: CGFloat { y + height }
    }

    let rows: [Span]
    let headings: [Int: Span]
    let height: CGFloat

    /// A heading goes above the row whose index it has.
    init(rowHeights: [CGFloat], headings headingRows: Set<Int> = []) {
        var rows: [Span] = []
        rows.reserveCapacity(rowHeights.count)
        var headings: [Int: Span] = [:]
        var y = Self.padding
        for (index, height) in rowHeights.enumerated() {
            if headingRows.contains(index) {
                headings[index] = Span(y: y, height: Self.headingHeight)
                y += Self.headingHeight + Self.spacing
            }
            rows.append(Span(y: y, height: height))
            y += height + Self.spacing
        }
        self.rows = rows
        self.headings = headings
        self.height = rows.isEmpty ? Self.padding * 2 : y - Self.spacing + Self.padding
    }

    /// The row at this height, or nil over a heading, a gap or the padding.
    func row(at y: CGFloat) -> Int? {
        let index = firstRow(endingAfter: y)
        return rows.indices.contains(index) && rows[index].y <= y ? index : nil
    }

    /// The rows from `minY` to `maxY`, with the row after them when its
    /// heading is in view.
    func rows(from minY: CGFloat, to maxY: CGFloat) -> Range<Int> {
        let start = firstRow(endingAfter: minY)
        var end = start
        while end < rows.count, (headings[end] ?? rows[end]).y < maxY { end += 1 }
        return start..<end
    }

    /// What has to be on screen for a row to be reached, with its heading and
    /// the padding beside the first and last rows.
    func reveal(_ index: Int) -> Span {
        let row = rows[index]
        let top = index == 0 ? 0 : (headings[index] ?? row).y
        let bottom = index == rows.count - 1 ? height : row.maxY
        return Span(y: top, height: bottom - top)
    }

    private func firstRow(endingAfter y: CGFloat) -> Int {
        var low = 0, high = rows.count
        while low < high {
            let middle = (low + high) / 2
            if rows[middle].maxY > y { high = middle } else { low = middle + 1 }
        }
        return low
    }
}
