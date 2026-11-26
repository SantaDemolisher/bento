// SPDX-License-Identifier: GPL-3.0-or-later

import Vision

enum OCRTableRecognizer {
    static func recognize(_ image: CGImage, preferredLanguages: [String]) async -> String? {
        if #available(macOS 26.0, *), let recognized = await documentTables(image) {
            return recognized
        }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.automaticallyDetectsLanguage = true
        if let supported = try? request.supportedRecognitionLanguages() {
            let languages = preferredLanguages.filter(supported.contains)
            if !languages.isEmpty { request.recognitionLanguages = languages }
        }
        let handler = VNImageRequestHandler(cgImage: image)
        guard (try? handler.perform([request])) != nil,
              let results = request.results, !results.isEmpty else { return nil }
        let cells = results.compactMap { observation -> OCRTableLayout.Cell? in
            guard let text = observation.topCandidates(1).first?.string else { return nil }
            return OCRTableLayout.Cell(text: text, bounds: observation.boundingBox)
        }
        return OCRTableLayout.tsv(OCRTableLayout.inferredRows(cells))
    }

    @available(macOS 26.0, *)
    private static func documentTables(_ image: CGImage) async -> String? {
        guard let documents = try? await RecognizeDocumentsRequest().perform(on: image) else { return nil }
        let tables = documents.flatMap(\.document.tables)
        let output = tables.map { table in
            let rows = table.rows.indices.map { row in
                table.columns.indices.map { column in
                    guard let cell = table.cell(row: row, col: column),
                          cell.rowRange.lowerBound == row, cell.columnRange.lowerBound == column
                    else { return "" }
                    return cell.content.text.lines.map(\.transcript).joined(separator: "\n")
                }
            }
            return OCRTableLayout.tsv(rows)
        }
        let text = output.joined(separator: "\n\n")
        return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : text
    }
}
