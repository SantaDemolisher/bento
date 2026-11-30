// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit

struct ClipboardHistoryWriteTests {
    static func run(_ suite: TestSuite) {
        let entry = ClipboardHistoryEntry(text: "selected")
        var changed = entry
        changed.text = "new text"
        let request = ClipboardHistoryCopyRequest([entry])
        var pinned = entry
        pinned.pinnedAt = Date()
        request.invalidateIfChanged(in: [pinned])
        suite.expect(!request.isCancelled, "pinning does not invalidate a queued payload")
        request.invalidateIfChanged(in: [changed])
        let board = FakeHistoryPasteboard()
        let stale = ClipboardHistoryWrite.text(entry.text).write(to: board, isExpired: { request.isCancelled })
        suite.expect(stale == nil && board.operations.isEmpty, "editing before admission leaves the clipboard untouched")
        let deleted = ClipboardHistoryCopyRequest([entry])
        deleted.invalidateIfChanged(in: [])
        suite.expect(deleted.isCancelled, "removing a selected entry cancels its queued copy")

        let png = Data([1, 2, 3])
        let tiff = Data([4, 5, 6])
        let rich = NSAttributedString(string: "saved rich text")
        let writes: [(String, ClipboardHistoryWrite, String)] = [
            ("text", .text("saved text"), "string"),
            ("files", .files([NSURL(fileURLWithPath: "/tmp/saved-file")]), "objects"),
            ("rich", .rich(rich, plain: "fallback"), "objects"),
            ("PNG", .image(png: png, tiff: tiff), "png"),
        ]
        for (name, write, requiredOperation) in writes {
            let pasteboard = FakeHistoryPasteboard()
            pasteboard.rejectedOperations = [requiredOperation]
            let result = write.write(to: pasteboard, isExpired: { false })
            suite.expect(result?.succeeded == false, "failed \(name) write reports failure")
            suite.expect(result?.changeCount == 11, "failed \(name) preserves final change count")
            suite.expect(pasteboard.operations == ["clear", requiredOperation, "count"],
                   "failed \(name) skips optional representations")
        }

        for (name, write, optionalOperation) in [
            ("PNG", ClipboardHistoryWrite.image(png: png, tiff: tiff), "tiff"),
            ("rich", ClipboardHistoryWrite.rich(rich, plain: "fallback"), "string"),
        ] {
            let pasteboard = FakeHistoryPasteboard()
            pasteboard.rejectedOperations = [optionalOperation]
            let result = write.write(to: pasteboard, isExpired: { false })
            suite.expect(result?.succeeded == true,
                   "successful \(name) remains successful if optional representation fails")
            suite.expect(pasteboard.operations.contains(optionalOperation),
                   "successful \(name) attempts optional representation")
            suite.expect(result?.changeCount == 11, "\(name) uses the same ownership count for optional writes")
        }

        for (name, write, _) in writes {
            let pasteboard = FakeHistoryPasteboard()
            let result = write.write(to: pasteboard, isExpired: { false })
            suite.expect(result?.succeeded == true, "successful \(name) reports success")
        }

        // Expire before clear, after each mutation, and during the final
        // count read. Timed-out mutations still need history bookkeeping.
        for (name, write, requiredOperation) in writes {
            var mutations = ["clear", requiredOperation]
            if name == "PNG" { mutations.append("tiff") }
            if name == "rich" { mutations.append("string") }
            for allowedCalls in 0...(mutations.count + 1) {
                let pasteboard = FakeHistoryPasteboard()
                let result = write.write(to: pasteboard) {
                    pasteboard.operations.count >= allowedCalls
                }
                if allowedCalls == 0 {
                    suite.expect(result == nil && pasteboard.operations.isEmpty,
                           "expired \(name) leaves clipboard untouched before clear")
                } else {
                    let expectedMutations = Array(mutations.prefix(allowedCalls))
                    suite.expect(result?.succeeded == false,
                           "expired \(name) reports failure at boundary \(allowedCalls)")
                    suite.expect(result?.changeCount == 11,
                           "expired \(name) retains final change count at boundary \(allowedCalls)")
                    suite.expect(pasteboard.operations == expectedMutations + ["count"],
                           "expired \(name) only reads count after boundary \(allowedCalls)")
                }
            }
        }

        let textPasteboard = FakeHistoryPasteboard()
        let textResult = ClipboardHistoryWrite.text("exact saved text").write(to: textPasteboard, isExpired: { false })
        suite.expect(textResult?.ownedChangeCount == 11 && textResult?.changeCount == 11,
                     "a successful copy still owns the same change count after writing")
        let overtaken = FakeHistoryPasteboard()
        overtaken.replacedByOtherApp = true
        let overtakenResult = ClipboardHistoryWrite.text("saved").write(to: overtaken, isExpired: { false })
        suite.expect(overtakenResult?.succeeded == false && overtakenResult?.ownedChangeCount == 11
                     && overtakenResult?.changeCount == 12,
                     "a copy by another app after Bento takes over isn't counted as Bento's")
        suite.expect(textPasteboard.strings == ["exact saved text"], "text write preserves saved text")
        let imagePasteboard = FakeHistoryPasteboard()
        _ = ClipboardHistoryWrite.image(png: png, tiff: tiff).write(to: imagePasteboard, isExpired: { false })
        suite.expect(imagePasteboard.data == [png, tiff], "image write preserves PNG and TIFF payloads")

        let privateBoard = NSPasteboard.withUniqueName()
        defer { privateBoard.releaseGlobally() }
        for (name, write, _) in writes {
            let result = write.write(to: privateBoard, isExpired: { false })
            suite.expect(result?.succeeded == true && result?.changeCount == result?.ownedChangeCount,
                         "AppKit \(name) writes keep the change count obtained on clear")
        }
    }
}

private final class FakeHistoryPasteboard: ClipboardHistoryPasteboard {
    var operations: [String] = []
    var rejectedOperations: Set<String> = []
    var strings: [String] = []
    var data: [Data] = []
    var replacedByOtherApp = false
    private var count = 10

    var changeCount: Int {
        operations.append("count")
        return count + (replacedByOtherApp ? 1 : 0)
    }

    func clearContents() -> Int {
        _ = mutate("clear")
        count += 1
        return count
    }

    func setString(_ string: String, forType type: NSPasteboard.PasteboardType) -> Bool {
        strings.append(string)
        return mutate("string")
    }

    func setData(_ value: Data?, forType type: NSPasteboard.PasteboardType) -> Bool {
        if let value { data.append(value) }
        return mutate(type == .png ? "png" : "tiff")
    }

    func writeObjects(_ objects: [NSPasteboardWriting]) -> Bool {
        mutate("objects")
    }

    private func mutate(_ operation: String) -> Bool {
        operations.append(operation)
        return !rejectedOperations.contains(operation)
    }
}
