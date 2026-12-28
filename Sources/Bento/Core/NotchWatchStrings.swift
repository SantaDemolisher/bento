// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

struct NotchWatchStrings {
    let title = "Watch"
    let description = "Turn any part of any window into a live activity in the Dynamic Island, with an alert when it changes, finishes or shows what you are waiting for."
    let setupHint = "Choose any part of a window, like a progress bar, a build status or a score. The island reads it for you and tells you when it changes."
    let choose = "Choose Area"
    let chooseAgain = "Choose Another Area"
    let purpose = "Choose what to watch"
    let stop = "Stop Watching"
    let watchAgain = "Watch Again"
    let permissionHint = "Watch reads the area you choose on your Mac, so it needs Screen Recording. Nothing leaves your Mac."
    let allowAccess = "Allow Screen Recording"
    let tellMe = "Tell me"
    let changes = "When it changes"
    let settles = "When it stops changing"
    let contains = "When it shows"
    let reaches = "When the number reaches"
    let settlesHint = "After it changes, it must stay still for 30 seconds."
    let textPlaceholder = "Text, like Done"
    let numberPlaceholder = "Number, like 100"
    let noText = "No text"
    let inIsland = "Show in the island"
    let automatic = "Automatic"
    let hidden = "The window is hidden. Watching continues when it returns."
    let changedNotice = "It changed"
    let settledNotice = "It stopped changing"
    let showsFormat = "It shows %@"
    let reachedFormat = "It reached %@"
    let closedNotice = "The window closed"
    let sinceFormat = "Watching since %@"
    let sound = "Play a sound"

    func condition(_ condition: NotchWatchCondition) -> String {
        switch condition {
        case .changes: return changes
        case .settles: return settles
        case .contains: return contains
        case .reaches: return reaches
        }
    }

    func outcome(_ outcome: NotchWatchOutcome) -> String {
        switch outcome {
        case .changed: return changedNotice
        case .settled: return settledNotice
        case .shows(let text): return String(format: showsFormat, text)
        case .reached(let text): return String(format: reachedFormat, text)
        case .closed: return closedNotice
        }
    }

    func since(_ time: String) -> String { String(format: sinceFormat, time) }
}

extension FeatureStrings {
    static func notchWatch(_ language: AppLanguage) -> NotchWatchStrings { NotchWatchStrings() }
}
