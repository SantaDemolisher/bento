// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

enum OCRTableLayout {
    struct Cell {
        let text: String
        let bounds: CGRect
    }

    static func tsv(_ rows: [[String]]) -> String {
        rows.map { row in
            row.map { cell in
                guard cell.contains("\t") || cell.contains("\"") || cell.unicodeScalars.contains(where: CharacterSet.newlines.contains)
                else { return cell }
                return "\"" + cell.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            }
            .joined(separator: "\t")
        }
        .joined(separator: "\n")
    }

    /// Geometry fallback for captures without a Vision document table.
    /// Repeated left edges identify the columns. Missing cells stay empty.
    static func inferredRows(_ cells: [Cell]) -> [[String]] {
        let cells = cells.filter { !$0.text.isEmpty && $0.bounds.height > 0 }
        guard !cells.isEmpty else { return [] }
        let heights = cells.map(\.bounds.height).sorted()
        let tolerance = max(0.003, heights[heights.count / 2] * 0.45)
        let sorted = cells.sorted { $0.bounds.midY > $1.bounds.midY }
        var rows: [[Cell]] = []
        for cell in sorted {
            if let first = rows.last?.first, first.bounds.midY - cell.bounds.midY < tolerance {
                rows[rows.count - 1].append(cell)
            } else {
                rows.append([cell])
            }
        }
        let leftEdges = cells.map(\.bounds.minX).sorted()
        var anchors: [CGFloat] = []
        let xTolerance = min(0.07, max(0.025, tolerance * 1.6))
        for x in leftEdges where anchors.last.map({ x - $0 >= xTolerance }) ?? true {
            anchors.append(x)
        }
        if rows.count < 2 || anchors.count > 24 {
            return rows.map { $0.sorted { $0.bounds.minX < $1.bounds.minX }.map(\.text) }
        }
        return rows.map { row in
            var output = Array(repeating: "", count: anchors.count)
            for cell in row.sorted(by: { $0.bounds.minX < $1.bounds.minX }) {
                guard let column = anchors.lastIndex(where: { $0 <= cell.bounds.minX }) else { continue }
                if !output[column].isEmpty { output[column].append(" ") }
                output[column].append(cell.text)
            }
            return output
        }
    }
}
