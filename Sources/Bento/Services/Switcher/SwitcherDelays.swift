// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit

/// Delayed work on main that a later request replaces.
final class SwitcherDelay {
    private var request: UUID?
    var isPending: Bool { request != nil }

    /// Runs the work at once when there is nothing to wait for.
    func run(after delay: TimeInterval, _ work: @escaping () -> Void) {
        guard delay > 0 else {
            request = nil
            return work()
        }
        let request = UUID()
        self.request = request
        DesktopPort.current.after(delay) { [weak self] in
            guard let self, self.request == request else { return }
            self.request = nil
            work()
        }
    }

    func cancel() { request = nil }
}

/// A protected Q or W waiting for its second press.
final class SwitcherLetterConfirmation {
    private var pending: (action: SwitcherLetterAction, itemID: String)?
    private let expiry = SwitcherDelay()
    private let protection: Protection

    typealias Protection = (QuitProtectionShortcut, String?) -> QuitProtectionService.SelectionConfirmation?

    init(protection: @escaping Protection = {
        QuitProtectionService.shared.selectionConfirmation(for: $0, bundleIdentifier: $1)
    }) { self.protection = protection }

    /// Whether the press may act: right away without protection, else when it
    /// repeats the last one on the same item in time.
    func confirms(_ action: SwitcherLetterAction, itemID: String, bundleIdentifier: String?,
                  screen: () -> NSScreen?) -> Bool {
        let shortcut: QuitProtectionShortcut = action == .quitApp ? .quit : .close
        guard let confirmation = protection(shortcut, bundleIdentifier) else { return true }
        let previous = pending
        cancel()
        if let previous, previous == (action, itemID) { return true }
        pending = (action, itemID)
        if confirmation.showsFeedback { QuitProtectionService.shared.showSelectionHUD(for: shortcut, on: screen()) }
        expiry.run(after: confirmation.intervalMilliseconds / 1_000) { [weak self] in self?.cancel() }
        return false
    }

    func cancel() {
        guard pending != nil else { return }
        pending = nil
        expiry.cancel()
        QuitProtectionService.shared.hideSelectionHUD()
    }
}

/// Fresh thumbnails for one session, published in small batches.
final class SwitcherPreviewUpdates {
    private var capture: Task<Void, Never>?
    private var updates: [CGWindowID: CGImage] = [:]
    private let batch = SwitcherDelay()
    private let refresh: Refresh

    typealias Refresh = ([SwitcherItem], @escaping (CGWindowID, CGImage) -> Void) -> Task<Void, Never>?

    init(refresh: @escaping Refresh = { items, onUpdate in
        WindowPreviewProvider.shared.refreshPreviews(
            for: items, maxPixelSize: 640 * PreviewSizing.switcherScale,
            excludedAppsKey: DefaultsKey.switcherPreviewExcludedApps, onUpdate: onUpdate)
    }) { self.refresh = refresh }

    func start(for items: [SwitcherItem], isListed: @escaping (CGWindowID) -> Bool,
               deliver: @escaping ([CGWindowID: CGImage]) -> Void) {
        capture?.cancel()
        capture = refresh(items) { [weak self] windowID, image in
            guard let self, isListed(windowID) else { return }
            updates[windowID] = image
            guard !batch.isPending else { return }
            batch.run(after: 0.04) { [weak self] in
                guard let self else { return }
                let listed = updates.filter { isListed($0.key) }
                updates = [:]
                if !listed.isEmpty { deliver(listed) }
            }
        }
    }

    func cancel() {
        capture?.cancel()
        capture = nil
        batch.cancel()
        updates = [:]
    }
}
