// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

struct NotchActivityStrings {
    let timer = "Timer"
    let timerDescription = "Timers, a stopwatch and focused work sessions in the Dynamic Island."
    let pomodoro = "Pomodoro"
    let stopwatch = "Stopwatch"
    let focus = "Focus"
    let shortBreak = "Short break"
    let longBreak = "Long break"
    let pomodoroHint = "Start each phase when you are ready. The cycle ends after the last focus session."
    let totalSessions = "Total sessions"
    let longBreakInterval = "Sessions between long breaks"
    let sessionProgress = "Session %d of %d"
    let pomodoroFinished = "Pomodoro complete"
    let minutes = "Minutes"
    let start = "Start"
    let resume = "Resume"
    let finished = "Time is up"
    let soundEnabled = "Play sound when time is up"
    let hideTimerCountdown = "Hide timer countdown"
    let camera = "Camera mirror"
    let cameraUnavailable = "The camera could not start. Try opening it again."
    let cameraHint = "Open a live mirror here. The camera stops when you leave this view."
    let startCamera = "Open camera"
    let stopCamera = "Stop camera"
    let accessories = "Accessory alerts"
    let accessoryDescription = "Show connected accessories and warn once when their battery falls to 20%."
    let connected = "Connected"
    let lowBattery = "Low battery"
    let keepAwakeActivity = "Show “Keep awake” in the closed island"
    let keepAwakeActivityHint = "A running session appears beside the camera with the time it has left, or ∞ when it has no end."

    func phase(_ phase: NotchTimerPhase) -> String {
        switch phase {
        case .timer: return timer
        case .stopwatch: return stopwatch
        case .focus: return focus
        case .shortBreak: return shortBreak
        case .longBreak: return longBreak
        }
    }
}

extension FeatureStrings {
    static func notchActivities(_ language: AppLanguage) -> NotchActivityStrings { NotchActivityStrings() }
}
