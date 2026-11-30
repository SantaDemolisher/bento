// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit

protocol ClipboardHistoryPasteboard {
    func clearContents() -> Int
    var changeCount: Int { get }
    func setString(_ string: String, forType type: NSPasteboard.PasteboardType) -> Bool
    func setData(_ data: Data?, forType type: NSPasteboard.PasteboardType) -> Bool
    func writeObjects(_ objects: [NSPasteboardWriting]) -> Bool
}

extension NSPasteboard: ClipboardHistoryPasteboard {}

struct ClipboardHistoryWriteResult {
    let succeeded: Bool
    let changeCount: Int
    /// The count from when Bento took over the pasteboard. It differs from
    /// `changeCount` if another app has copied something since.
    let ownedChangeCount: Int
}

enum ClipboardHistoryWrite {
    case text(String)
    case image(png: Data, tiff: Data?)
    case files([NSURL])
    case rich(NSAttributedString, plain: String)

    /// Expiry stops subsequent writes. Once cleared, always read the final
    /// change count so history can exclude our mutation, even after timeout.
    /// A call in progress cannot be cancelled or a partial write undone.
    func write(to pasteboard: any ClipboardHistoryPasteboard,
               isExpired: () -> Bool) -> ClipboardHistoryWriteResult? {
        guard !isExpired() else { return nil }
        let ownedChangeCount = pasteboard.clearContents()

        var succeeded = false
        if !isExpired() {
            switch self {
            case let .text(text):
                succeeded = pasteboard.setString(text, forType: .string)
            case let .image(png, tiff):
                succeeded = pasteboard.setData(png, forType: .png)
                if succeeded, let tiff, !isExpired() {
                    _ = pasteboard.setData(tiff, forType: .tiff)
                }
            case let .files(urls):
                succeeded = pasteboard.writeObjects(urls)
            case let .rich(rich, plain):
                succeeded = pasteboard.writeObjects([rich])
                if succeeded, !plain.isEmpty, !isExpired() {
                    _ = pasteboard.setString(plain, forType: .string)
                }
            }
        }

        let changeCount = pasteboard.changeCount
        return ClipboardHistoryWriteResult(succeeded: !isExpired() && succeeded && changeCount == ownedChangeCount,
                                           changeCount: changeCount,
                                           ownedChangeCount: ownedChangeCount)
    }
}

/// A queued write may wait behind another app's promised pasteboard data.
/// The history owner invalidates the captured payload before the lane can use it.
final class ClipboardHistoryCopyRequest {
    private let selected: [UUID: ClipboardHistoryEntry]
    private let lock = NSLock()
    private var cancelled = false

    init(_ entries: [ClipboardHistoryEntry]) {
        selected = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    func invalidateIfChanged(in history: [ClipboardHistoryEntry]) {
        var remaining = Set(selected.keys)
        for current in history {
            if let entry = selected[current.id], entry.hasSameCopyPayload(as: current) {
                remaining.remove(current.id)
            }
        }
        if !remaining.isEmpty { lock.withLock { cancelled = true } }
    }

    var isCancelled: Bool { lock.withLock { cancelled } }
}

extension ClipboardHistoryEntry {
    func hasSameCopyPayload(as other: Self) -> Bool {
        id == other.id && kind == other.kind && text == other.text
            && imageFile == other.imageFile && filePaths == other.filePaths
    }
}
