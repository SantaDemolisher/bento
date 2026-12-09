// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// A failed read must never authorize a later autosave.
struct ScratchpadStore {
    let directoryURL: URL?
    private(set) var lastSavedDocument: ScratchpadDocument?
    private var canSave = false

    init(directoryURL: URL?) {
        self.directoryURL = directoryURL
    }

    mutating func load(defaultName: String,
                       retention: ScratchpadRetention,
                       now: Date) throws -> ScratchpadDocument {
        canSave = false
        lastSavedDocument = nil
        guard let directoryURL else { throw CocoaError(.fileReadUnknown) }
        let url = directoryURL.appendingPathComponent("Scratchpad.json")
        let decoded: ScratchpadDocument
        if let storedData = try Self.readIfPresent(at: url) {
            decoded = try JSONDecoder().decode(ScratchpadDocument.self, from: storedData)
            lastSavedDocument = decoded
        } else {
            decoded = .initial(defaultName: defaultName)
        }

        var loaded = decoded.sanitized(defaultName: defaultName)
        loaded.applyRetention(retention, now: now)
        canSave = true
        save(loaded)
        return loaded
    }

    @discardableResult
    mutating func save(_ document: ScratchpadDocument) -> Bool {
        guard canSave else { return false }
        if document == lastSavedDocument { return true }
        guard let directoryURL, let data = document.encoded() else { return false }
        let url = directoryURL.appendingPathComponent("Scratchpad.json")
        guard PrivateFileStore.createDirectory(at: directoryURL),
              PrivateFileStore.write(data, to: url),
              (try? Data(contentsOf: url)) == data else { return false }
        lastSavedDocument = document
        return true
    }

    private static func readIfPresent(at url: URL) throws -> Data? {
        do {
            return try Data(contentsOf: url)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        }
    }
}
