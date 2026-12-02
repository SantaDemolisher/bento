// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import CoreGraphics
import Foundation

/// The Now card's size while it lists sessions, measured the way the card
/// draws them, so the island can size its page before drawing it.
enum AgentSessionLayout {
    static let rowHeight: CGFloat = 34
    static let rowSpacing: CGFloat = 2
    static let labelHeight: CGFloat = 13
    static let labelGap: CGFloat = 3
    static let groupSpacing: CGFloat = 8
    static let moreHeight: CGFloat = 16
    /// The card's vertical padding, its header and the gap below it.
    static let chrome: CGFloat = 20 + 17 + 7

    struct Section: Equatable, Identifiable {
        let group: AgentSessionRow.Group
        let rows: [AgentSessionRow]
        /// Rows past the group's limit, summed up as "+N more".
        let hidden: Int
        var id: Int { group.rawValue }
    }

    static func sections(_ rows: [AgentSessionRow], limit: Int = AgentSessionList.groupLimit) -> [Section] {
        AgentSessionRow.Group.allCases.compactMap { group in
            let members = rows.filter { $0.group == group }
            guard !members.isEmpty else { return nil }
            return Section(group: group, rows: Array(members.prefix(limit)), hidden: max(0, members.count - limit))
        }
    }

    static func height(_ sections: [Section]) -> CGFloat {
        guard !sections.isEmpty else { return 0 }
        let groups = sections.map { section -> CGFloat in
            let count = CGFloat(section.rows.count)
            return labelHeight + labelGap + count * rowHeight + max(0, count - 1) * rowSpacing
                + (section.hidden > 0 ? moreHeight : 0)
        }
        return chrome + groups.reduce(0, +) + groupSpacing * CGFloat(sections.count - 1)
    }

    static func height(_ rows: [AgentSessionRow]) -> CGFloat { height(sections(rows)) }

    /// What the card's height depends on: how many rows each group shows.
    static func signature(_ rows: [AgentSessionRow]) -> [Int] {
        sections(rows).flatMap { [$0.group.rawValue, $0.rows.count, $0.hidden > 0 ? 1 : 0] }
    }
}
