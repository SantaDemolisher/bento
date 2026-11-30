// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// Registers the shared helper. For a moment after `unregister` finishes,
/// macOS can still hold the old record and refuse to register the helper again
/// ("Job is not allowed to bootstrap"), so a refusal is tried again shortly.
/// Main thread only.
enum HelperRegistration {
    /// The wait before each retry. Tests shorten it.
    static var retryDelays: [TimeInterval] = [0.5, 1, 2]
    /// Changes when Bento gives up its helper. To replace the helper, read
    /// this before removing the old one.
    private(set) static var ticket = 0

    /// Giving up the helper must not be undone by a replacement still under way.
    static func cancelPending() { ticket += 1 }

    /// `canRetry` is checked after a refusal and again after the wait, when
    /// something else may have registered the helper or turned it off.
    /// Completes with `CancellationError` if the helper was given up.
    static func register(_ attempt: @escaping () throws -> Void, ticket: Int, canRetry: @escaping () -> Bool,
                         completion: @escaping (Error?) -> Void) {
        run(attempt, delays: retryDelays[...], ticket: ticket, canRetry: canRetry, completion: completion)
    }

    private static func run(_ attempt: @escaping () throws -> Void, delays: ArraySlice<TimeInterval>, ticket: Int,
                            canRetry: @escaping () -> Bool, completion: @escaping (Error?) -> Void) {
        guard ticket == self.ticket else { completion(CancellationError()); return }
        do {
            try attempt()
            completion(nil)
        } catch {
            guard let delay = delays.first, canRetry() else { completion(error); return }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                guard ticket != self.ticket || canRetry() else { completion(error); return }
                run(attempt, delays: delays.dropFirst(), ticket: ticket, canRetry: canRetry, completion: completion)
            }
        }
    }
}
