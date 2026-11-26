// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

struct HomeRoutine: Codable, Identifiable, Equatable {
    enum Action: String, Codable, CaseIterable, Identifiable {
        case fireplace, hueScene, roomOff, keyboardLightsOff, mouseLightOff, dockLightOff
        case restoreLighting, focus, keepAwake, endKeepAwake, wallpaper, quitApp, sleepDisplays, nightSwitch, mouseColor

        var id: String { rawValue }
        var title: String {
            switch self {
            case .fireplace: return "Fireplace and room off timer"
            case .hueScene: return "Recall Hue scene"
            case .roomOff: return "Turn Hue room off"
            case .keyboardLightsOff: return "Turn keyboard lighting off"
            case .mouseLightOff: return "Turn mouse lighting off"
            case .mouseColor: return "Set mouse lighting color"
            case .dockLightOff: return "Turn dock light bar off"
            case .restoreLighting: return "Restore device lighting"
            case .focus: return "Run a Focus shortcut"
            case .keepAwake: return "Keep Awake"
            case .endKeepAwake: return "End Keep Awake"
            case .wallpaper: return "Set wallpaper"
            case .quitApp: return "Quit app"
            case .sleepDisplays: return "Sleep displays"
            case .nightSwitch: return "Night Switch until displays wake"
            }
        }
    }

    struct Step: Codable, Identifiable, Equatable {
        var id = UUID()
        var action: Action
        var argument = ""
        var count = 30
    }

    enum Repeat: String, Codable, CaseIterable, Identifiable {
        case manual, once, daily, weekdays, weekends
        var id: String { rawValue }
        var title: String {
            switch self {
            case .manual: return "Manual"
            case .once: return "Once"
            case .daily: return "Every day"
            case .weekdays: return "Weekdays"
            case .weekends: return "Weekends"
            }
        }
    }

    var id = UUID()
    var title: String
    var steps: [Step]
    var scheduling = Repeat.manual
    var scheduled = false
    var date = Date()
    var hour = 23
    var minute = 0

    static let lightsOut = HomeRoutine(title: "Lights Out", steps: [
        Step(action: .fireplace), Step(action: .keyboardLightsOff), Step(action: .dockLightOff),
        Step(action: .mouseLightOff), Step(action: .sleepDisplays)
    ])
    static let nightSwitch = HomeRoutine(title: "Night Switch", steps: [Step(action: .nightSwitch)],
                                         scheduling: .once)

    static func nightSwitchDate(hour: Int, minute: Int, after now: Date, calendar: Calendar = .current) -> Date? {
        calendar.nextDate(after: now, matching: DateComponents(hour: hour, minute: minute, second: 0),
                          matchingPolicy: .nextTime, repeatedTimePolicy: .first)
    }

    static func template(_ source: HomeRoutine, now: Date = Date(), calendar: Calendar = .current) -> HomeRoutine {
        var copy = source
        copy.id = UUID()
        if copy.scheduling == .once {
            copy.date = nightSwitchDate(hour: copy.hour, minute: copy.minute, after: now, calendar: calendar) ?? now
        }
        copy.steps = copy.steps.map { var step = $0; step.id = UUID(); return step }
        return copy
    }

    static func isTimely(_ deadline: Date, now: Date) -> Bool {
        (0..<90).contains(now.timeIntervalSince(deadline))
    }

    func nextRun(after now: Date, calendar: Calendar = .current) -> Date? {
        guard scheduled, !steps.isEmpty else { return nil }
        switch scheduling {
        case .manual: return nil
        case .once: return date > now ? date : nil
        case .daily, .weekdays, .weekends:
            let weekdays: [Int]
            switch scheduling {
            case .weekdays: weekdays = Array(2...6)
            case .weekends: weekdays = [1, 7]
            default: weekdays = Array(1...7)
            }
            let hour = min(max(hour, 0), 23)
            let minute = min(max(minute, 0), 59)
            return weekdays.compactMap { weekday in
                calendar.nextDate(after: now, matching: DateComponents(hour: hour, minute: minute,
                                                                        second: 0, weekday: weekday),
                                  matchingPolicy: .nextTime, repeatedTimePolicy: .first)
            }.min()
        }
    }

    static func decode(_ data: Data?) -> [HomeRoutine] {
        guard let data, let routines = try? JSONDecoder().decode([HomeRoutine].self, from: data)
        else { return [] }
        var seen = Set<UUID>()
        return routines.prefix(100).compactMap { routine in
            guard seen.insert(routine.id).inserted else { return nil }
            var routine = routine
            routine.title = String(routine.title.prefix(100)).trimmingCharacters(in: .whitespacesAndNewlines)
            if routine.title.isEmpty { routine.title = "Untitled routine" }
            routine.steps = Array(routine.steps.prefix(50))
            return routine
        }
    }
}
