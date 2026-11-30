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
    private static var removals = 0

    /// Removing Bento's helper must not be undone by a retry still waiting.
    static func cancelRetries() { removals += 1 }

    /// `canRetry` is checked after a refusal and again after the wait, when
    /// something else may have registered the helper or turned it off.
    static func register(_ attempt: @escaping () throws -> Void, canRetry: @escaping () -> Bool,
                         completion: @escaping (Error?) -> Void) {
        run(attempt, delays: retryDelays[...], removal: removals, canRetry: canRetry, completion: completion)
    }

    private static func run(_ attempt: @escaping () throws -> Void, delays: ArraySlice<TimeInterval>, removal: Int,
                            canRetry: @escaping () -> Bool, completion: @escaping (Error?) -> Void) {
        do {
            try attempt()
            completion(nil)
        } catch {
            guard let delay = delays.first, canRetry() else { completion(error); return }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                guard removal == removals, canRetry() else { completion(error); return }
                run(attempt, delays: delays.dropFirst(), removal: removal, canRetry: canRetry, completion: completion)
            }
        }
    }
}
