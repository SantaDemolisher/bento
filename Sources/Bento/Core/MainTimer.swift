// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

extension Timer {
    /// A timer that is already running on the main thread, and keeps firing
    /// while a menu is open or something is dragged.
    static func common(every interval: TimeInterval, tolerance: TimeInterval = 0, repeats: Bool = true,
                       _ block: @escaping @Sendable (Timer) -> Void) -> Timer {
        let timer = Timer(timeInterval: interval, repeats: repeats, block: block)
        timer.tolerance = tolerance
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }
}
