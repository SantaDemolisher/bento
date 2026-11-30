// SPDX-License-Identifier: GPL-3.0-or-later

import Carbon.HIToolbox
import CoreGraphics
import Foundation

enum AutoClickerEmergencyStop: Equatable {
    case escape, tapDisabled

    init?(event: CGEventType, keyCode: Int64) {
        switch event {
        case .keyDown where keyCode == kVK_Escape: self = .escape
        case .tapDisabledByTimeout, .tapDisabledByUserInput: self = .tapDisabled
        default: return nil
        }
    }

    var message: String {
        switch self {
        case .escape: return "Emergency stop."
        case .tapDisabled: return "Clicking stopped because the emergency shortcut was unavailable."
        }
    }
}

struct AutoClickerConfiguration: Codable, Equatable {
    enum Click: String, Codable, CaseIterable, Identifiable {
        case left, right, middle, double
        var id: String { rawValue }
        var title: String { rawValue.capitalized }
    }

    enum Position: String, Codable, CaseIterable, Identifiable {
        case cursor, captureOnStart
        var id: String { rawValue }
        var title: String { self == .cursor ? "Follow pointer" : "Lock position after start delay" }
    }

    var intervalMS = 500
    var click = Click.left
    var position = Position.cursor
    var countLimit = 50
    var timeLimitSeconds = 30
    var startDelaySeconds = 3

    var sanitized: Self {
        var safe = self
        safe.intervalMS = min(max(intervalMS, 25), 60_000)
        safe.countLimit = min(max(countLimit, 0), 100_000)
        safe.timeLimitSeconds = min(max(timeLimitSeconds, 0), 86_400)
        safe.startDelaySeconds = min(max(startDelaySeconds, 0), 30)
        if safe.countLimit == 0 && safe.timeLimitSeconds == 0 { safe.timeLimitSeconds = 30 }
        return safe
    }

    func limitReached(clicks: Int, elapsed: TimeInterval) -> Bool {
        (countLimit > 0 && clicks >= countLimit)
            || (timeLimitSeconds > 0 && elapsed >= Double(timeLimitSeconds))
    }

    static func decode(_ data: Data?) -> Self {
        data.flatMap { try? JSONDecoder().decode(Self.self, from: $0) }?.sanitized ?? Self()
    }
}
