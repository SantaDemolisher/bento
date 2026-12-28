// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// The page's own state runs over a held-back system service. No login item or
/// user preference is changed by these tests.
enum LaunchAtLoginSettingsTests {
    final class Queue {
        static let main = Queue()
        static let worker = Queue()
        var jobs: [() -> Void] = []
        func async(execute action: @escaping () -> Void) { jobs.append(action) }
        func drain() { while !jobs.isEmpty { jobs.removeFirst()() } }
    }

    enum Failure: LocalizedError {
        case approval, unavailable
        var errorDescription: String? { "test service failure" }
    }

    enum Service {
        static var registration: LaunchAtLoginSupport.Registration = .off
        static var result: LaunchAtLoginSupport.Registration = .off
        static var failure: Failure?
        static var writes: [Bool] = []
        // Like the real service: one serial worker, answers published on main.
        static func refresh(_ completion: @escaping (LaunchAtLoginSupport.Registration) -> Void) {
            Queue.worker.async {
                let current = registration
                Queue.main.async { completion(current) }
            }
        }
        static func setEnabled(_ enabled: Bool,
                               completion: @escaping (LaunchAtLoginSupport.Registration, Error?) -> Void) {
            Queue.worker.async {
                writes.append(enabled)
                registration = result
                let current = registration
                let error = failure
                Queue.main.async { completion(current, error) }
            }
        }
    }

    static func run(_ suite: TestSuite) {
        defer {
            Queue.main.jobs = []; Queue.worker.jobs = []
            Service.registration = .off; Service.result = .off
            Service.failure = nil; Service.writes = []
        }
        let view = LoginItemState(read: Service.refresh, write: Service.setEnabled)
        func settle() {
            Queue.worker.drain()
            Queue.main.drain()
        }
        func refresh(to registration: LaunchAtLoginSupport.Registration) {
            Service.registration = registration
            view.refresh()
            settle()
        }

        view.refresh()
        suite.expect(!view.isPending,
                     "a status read keeps the switch usable, so opening the page does not flash a spinner")
        refresh(to: .needsApproval)
        suite.expect(view.registration == .needsApproval,
                     "opening settings preserves pending approval instead of flattening it to off")
        refresh(to: .enabled)
        suite.expect(view.registration == .enabled && view.error == nil,
                     "refresh after system approval enables the toggle and clears the old warning")
        refresh(to: .needsApproval)
        refresh(to: .off)
        suite.expect(view.registration == .off && view.error == nil,
                     "removing the login item clears approval guidance without claiming it is enabled")
        suite.expect(Service.writes.isEmpty, "refresh never registers or unregisters a login item")

        Service.result = .needsApproval
        Service.failure = .approval
        view.setEnabled(true)
        suite.expect(view.isPending && view.error == nil,
                     "the switch waits for the system to answer a change, without the last attempt's error")
        suite.expect(view.registration == .enabled,
                     "the switch stays where the user put it instead of springing back while it waits")
        settle()
        suite.expect(view.registration == .needsApproval && view.error == nil && !view.isPending,
                     "pending approval is shown from current status without a duplicate operation error")
        Service.failure = nil
        view.setEnabled(true)
        settle()
        suite.expect(view.registration == .needsApproval,
                     "a successful register call does not imply that macOS allowed the item")
        Service.result = .off
        Service.failure = .unavailable
        view.setEnabled(true)
        settle()
        suite.expect(view.registration == .off && view.error == Failure.unavailable.localizedDescription,
                     "an unrelated registration failure still has an actionable error")
        view.setEnabled(true)
        suite.expect(view.isPending && view.error == nil, "trying again clears the last attempt's error at once")
        settle()

        refresh(to: .off)
        suite.expect(view.error == nil, "the next read clears the failure of the attempt before it")

        Service.registration = .enabled
        view.refresh()
        Queue.worker.drain() // The old enabled snapshot is waiting for publication.
        Service.result = .off
        Service.failure = nil
        view.setEnabled(false)
        settle()
        suite.expect(view.registration == .off && view.error == nil && !view.isPending,
                     "a stale refresh cannot undo a later user disable")

        Service.result = .enabled
        view.setEnabled(true)
        view.refresh() // An activation reads while the change is still queued.
        settle()
        suite.expect(view.registration == .enabled && !view.isPending,
                     "a read that replaces a change's answer reports the change and frees the switch")

        Service.registration = .needsApproval
        view.refresh()
        Queue.worker.drain()
        Service.registration = .enabled
        view.refresh()
        Queue.worker.drain()
        let newest = Queue.main.jobs.removeLast()
        newest()
        Queue.main.drain()
        suite.expect(view.registration == .enabled,
                     "an older approval snapshot cannot overwrite a newer refresh")
        suite.expect(Service.writes == [true, true, true, true, false, true],
                     "only explicit toggle actions write to the system service")
    }
}
