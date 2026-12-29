// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import CoreGraphics
import Foundation

/// Notes each wheel event at the HID stage so the wheel taps further down
/// can leave remote scrolling alone (`ScrollWheelHIDStageLedger`). An active
/// tap, not a listener, so the note is in before the event moves on.
final class ScrollWheelHIDStage {
    static let shared = ScrollWheelHIDStage()

    enum Client: Hashable {
        case smoothScroll
        case wheelTap
    }

    /// Guards the ledger: pointer thread, wheel taps and main all use it.
    private let lock = NSLock()
    private var ledger = ScrollWheelHIDStageLedger()
    /// Main thread only, like `setWatching`.
    private var clients = Set<Client>()
    private var tap: EventTap?
    private let retry = EventTapRetry()

    private init() {}

    /// Whether `event` came in at the HID stage (yes while nothing watches).
    func passed(_ event: CGEvent) -> Bool {
        let timestamp = event.timestamp
        let sourceProcessID = event.getIntegerValueField(.eventSourceUnixProcessID)
        return lock.withLock { ledger.passed(timestamp, sourceProcessID: sourceProcessID) }
    }

    /// Main thread. The tap lives while any wheel tap wants it.
    func setWatching(_ wanted: Bool, for client: Client) {
        if wanted { clients.insert(client) } else { clients.remove(client) }
        watch()
    }

    private func watch() {
        guard !clients.isEmpty else {
            retry.reset()
            tap?.stop()
            tap = nil
            lock.withLock { ledger.reset() }
            return
        }
        if let tap { return tap.resume() }
        tap = EventTap([.scrollWheel], at: .cghidEventTap, place: .tailAppendEventTap, on: .pointer) { [self] _, event in
            let timestamp = event.timestamp
            lock.withLock { ledger.note(timestamp) }
            return Unmanaged.passUnretained(event)
        }
        guard tap != nil else { return retry.schedule(watch) }
        retry.reset()
        // Until the tap is on, every event still counts as local.
        lock.withLock { ledger.isWatching = true }
    }
}
