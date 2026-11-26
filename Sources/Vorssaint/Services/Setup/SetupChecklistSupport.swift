// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// The rules behind the Set Up Bento checklist, kept out of the view so they
/// can be tested: how a permission's state reads, what its button does, and
/// how far along setup is.
enum SetupChecklistSupport {
    /// What the system says about one permission. `unknowable` is for the
    /// ones macOS offers no way to read (Local Network, System Audio
    /// Recording) and for Automation of a browser that is not running.
    enum Status: Equatable {
        case granted
        case notAsked
        case denied
        case unknowable(String)

        var title: String {
            switch self {
            case .granted: return "Allowed"
            case .notAsked: return "Not set up"
            case .denied: return "Off"
            case .unknowable(let reason): return reason
            }
        }

        /// Whether the row still wants attention.
        var isOpen: Bool {
            switch self {
            case .granted, .unknowable: return false
            case .notAsked, .denied: return true
            }
        }
    }

    /// What the row's button does: ask macOS (it shows its own prompt), or
    /// open the matching System Settings pane once a prompt can no longer
    /// appear. Nothing happens until the button is clicked.
    enum Action: Equatable {
        case none
        case ask
        case openSettings
    }

    static func action(for status: Status, canAsk: Bool) -> Action {
        switch status {
        case .granted: return .none
        case .notAsked: return canAsk ? .ask : .openSettings
        case .denied, .unknowable: return .openSettings
        }
    }

    static func buttonTitle(for action: Action) -> String? {
        switch action {
        case .none: return nil
        case .ask: return "Allow…"
        case .openSettings: return "Open Settings…"
        }
    }

    /// Keep completed steps from this visit and show new work immediately,
    /// always in the order provided by the checklist.
    static func visibleSteps<Step: Identifiable>(_ steps: [Step], remembered: Set<Step.ID>,
                                                 isOpen: (Step) -> Bool) -> [Step] {
        steps.filter { remembered.contains($0.id) || isOpen($0) }
    }

    /// "5 of 12 ready". Rows whose state cannot be read do not count either way.
    static func progress(_ statuses: [Status]) -> (done: Int, total: Int) {
        let countable = statuses.filter {
            if case .unknowable = $0 { return false }
            return true
        }
        return (countable.filter { $0 == .granted }.count, countable.count)
    }

    static func summary(_ statuses: [Status]) -> String {
        let progress = progress(statuses)
        if progress.total > 0, progress.done == progress.total { return "Everything Bento can use is allowed." }
        return "\(progress.done) of \(progress.total) ready"
    }
}
