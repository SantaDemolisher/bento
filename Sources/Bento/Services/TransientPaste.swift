// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import Carbon.HIToolbox
import CoreGraphics

/// Temporarily places plain text on the general pasteboard, pastes it, then
/// restores the previous content if the user did not copy something else.
/// All pasteboard reads share the app's serial lane because promised data can
/// block while its owning process renders it.
final class TransientPaste {
    static let shared = TransientPaste()

    private static let restoreDelay: TimeInterval = 0.5
    /// The clipboard's owner may never answer. By then the paste has failed, and whoever waits for it is told.
    private static let patience: TimeInterval = 2
    static let transientType = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")

    private var pendingRestore: (snapshot: [NSPasteboardItem], changeCount: Int)?
    private var restoreWork: DispatchWorkItem?
    private var isPerforming = false

    /// Forwards a paste of non-text content without reading promised data,
    /// taking a snapshot or changing the clipboard. It shares the modifier
    /// wait and shortcut handoff used by a temporary text paste.
    @discardableResult
    func pasteCurrentContents(expectedChangeCount: Int? = nil,
                              canPostShortcut: (() -> Bool)? = nil,
                              willPostShortcut: (() -> Void)? = nil,
                              didPostShortcut: (() -> Void)? = nil,
                              didFail: (() -> Void)? = nil) -> Bool {
        guard Thread.isMainThread, !isPerforming else { return false }
        isPerforming = true
        GeneralPasteboardAccess.shared.async({ NSPasteboard.general.changeCount }) { changeCount in
            Self.postPasteWhenModifiersReleased(attempt: 0,
                                                expectedChangeCount: expectedChangeCount ?? changeCount,
                                                canPost: canPostShortcut,
                                                willPost: willPostShortcut,
                                                didPost: didPostShortcut,
                                                didFail: didFail) {
                self.isPerforming = false
            }
        }
        return true
    }

    @discardableResult
    func paste(_ text: String,
               expectedChangeCount: Int? = nil,
               canPostShortcut: (() -> Bool)? = nil,
               willPostShortcut: (() -> Void)? = nil,
               didPostShortcut: (() -> Void)? = nil,
               didFail: (() -> Void)? = nil) -> Bool {
        guard Thread.isMainThread else { return false }
        guard !isPerforming else { return false }
        isPerforming = true

        let previous = pendingRestore
        // Main thread only. True once the shortcut goes out or the paste has failed, whichever is first.
        var isDecided = false
        let decideFailed = {
            guard !isDecided else { return }
            isDecided = true
            didFail?()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.patience, execute: decideFailed)

        GeneralPasteboardAccess.shared.async {
            let pasteboard = NSPasteboard.general
            let originalChangeCount = pasteboard.changeCount
            func fail(ignoring changeCount: Int? = nil) {
                DispatchQueue.main.async {
                    if let changeCount { ClipboardHistoryService.shared.ignoreNextChange(upTo: changeCount) }
                    self.isPerforming = false
                    decideFailed()
                }
            }
            guard expectedChangeCount.map({ $0 == originalChangeCount }) ?? true else {
                fail()
                return
            }
            let snapshot: [NSPasteboardItem]?
            if let previous, originalChangeCount == previous.changeCount {
                snapshot = previous.snapshot
            } else {
                snapshot = Self.snapshot(of: pasteboard)
            }
            guard let snapshot, pasteboard.changeCount == originalChangeCount else {
                fail()
                return
            }

            let replacement = NSPasteboardItem()
            guard replacement.setString(text, forType: .string),
                  replacement.setData(Data(), forType: Self.transientType) else {
                fail()
                return
            }
            // Bento: dictation. Text passing through is never offered to the person's other devices.
            let changeCount = pasteboard.prepareForNewContents(with: .currentHostOnly)
            let wroteText = pasteboard.writeObjects([replacement])
            guard pasteboard.changeCount == changeCount else {
                fail(ignoring: changeCount)
                return
            }
            guard wroteText else {
                let restoredCount = pasteboard.clearContents()
                if !snapshot.isEmpty {
                    pasteboard.writeObjects(snapshot)
                }
                fail(ignoring: restoredCount)
                return
            }

            DispatchQueue.main.async {
                self.restoreWork?.cancel()
                self.restoreWork = nil
                ClipboardHistoryService.shared.ignoreNextChange(upTo: changeCount)
                self.pendingRestore = (snapshot, changeCount)
                Self.postPasteWhenModifiersReleased(
                    attempt: 0,
                    expectedChangeCount: changeCount,
                    canPost: { !isDecided && canPostShortcut?() != false },
                    willPost: {
                        isDecided = true
                        willPostShortcut?()
                    },
                    didPost: didPostShortcut,
                    didFail: decideFailed
                ) {
                    self.isPerforming = false
                    self.scheduleRestore(snapshot: snapshot, changeCount: changeCount)
                }
            }
        }
        return true
    }

    private func scheduleRestore(snapshot: [NSPasteboardItem], changeCount: Int) {
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.restoreWork = nil
            self.pendingRestore = nil
            GeneralPasteboardAccess.shared.async {
                let pasteboard = NSPasteboard.general
                guard pasteboard.changeCount == changeCount else { return }
                let restoredCount = pasteboard.clearContents()
                if !snapshot.isEmpty { pasteboard.writeObjects(snapshot) }
                DispatchQueue.main.async {
                    ClipboardHistoryService.shared.ignoreNextChange(upTo: restoredCount)
                }
            }
        }
        restoreWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.restoreDelay, execute: work)
    }

    /// Nil means at least one advertised flavor could not be preserved, so the
    /// transient paste fails open instead of clearing incomplete user data.
    private static func snapshot(of pasteboard: NSPasteboard) -> [NSPasteboardItem]? {
        guard let items = pasteboard.pasteboardItems else {
            return pasteboard.types?.isEmpty == false ? nil : []
        }
        var snapshot: [NSPasteboardItem] = []
        for item in items {
            let copy = NSPasteboardItem()
            for type in item.types {
                guard let data = item.data(forType: type) else { return nil }
                copy.setData(data, forType: type)
            }
            snapshot.append(copy)
        }
        return snapshot
    }

    private static func postPasteWhenModifiersReleased(attempt: Int,
                                                       expectedChangeCount: Int,
                                                       canPost: (() -> Bool)?,
                                                       willPost: (() -> Void)?,
                                                       didPost: (() -> Void)?,
                                                       didFail: (() -> Void)?,
                                                       completion: @escaping () -> Void) {
        if modifiersAreReleased {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
                // A copy made while waiting belongs to the user, not this
                // operation. Do not paste it or delete a snippet's trigger.
                // Read on the shared lane: pboard can block even for its count.
                GeneralPasteboardAccess.shared.async({
                    NSPasteboard.general.changeCount == expectedChangeCount
                }) { isCurrent in
                    guard isCurrent, modifiersAreReleased, canPost?() != false else {
                        didFail?()
                        completion()
                        return
                    }
                    postPasteShortcut(willPost: willPost) { succeeded in
                        if succeeded {
                            didPost?()
                        } else {
                            didFail?()
                        }
                        completion()
                    }
                }
            }
            return
        }
        guard attempt < 100 else {
            didFail?()
            completion()
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.015) {
            postPasteWhenModifiersReleased(attempt: attempt + 1,
                                           expectedChangeCount: expectedChangeCount,
                                           canPost: canPost,
                                           willPost: willPost,
                                           didPost: didPost,
                                           didFail: didFail,
                                           completion: completion)
        }
    }

    private static var modifiersAreReleased: Bool {
        CGEventSource.flagsState(.combinedSessionState)
            .intersection([.maskCommand, .maskAlternate, .maskShift, .maskControl]).isEmpty
    }

    private static func postPasteShortcut(willPost: (() -> Void)?,
                                          completion: @escaping (Bool) -> Void) {
        guard let keyDown = CGEvent(keyboardEventSource: nil,
                                    virtualKey: CGKeyCode(kVK_ANSI_V),
                                    keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: nil,
                                  virtualKey: CGKeyCode(kVK_ANSI_V),
                                  keyDown: false)
        else {
            completion(false)
            return
        }
        keyDown.flags = .maskCommand
        // Read before the press, which counts as holding Command.
        keyUp.flags = CGEventSource.flagsState(.hidSystemState)
        willPost?()
        keyDown.post(tap: .cghidEventTap)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) {
            keyUp.post(tap: .cghidEventTap)
            completion(true)
        }
    }
}
