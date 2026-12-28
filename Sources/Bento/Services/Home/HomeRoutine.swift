// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

struct HomeRoutine: Codable, Identifiable, Equatable {
    enum Action: String, Codable, CaseIterable, Identifiable {
        case fireplace, hueScene, roomOff, keyboardLightsOff, mouseLightOff, dockLightOff
        case restoreLighting, focus, keepAwake, endKeepAwake, wallpaper, quitApp, sleepDisplays, nightSwitch, mouseColor
        // Bento: automation — steps anyone can point at their own home setup.
        case shortcut, webhook, script, openURL, wait
        // Bento: cues — music and Alexa, both empty until someone fills them in.
        case playMusic, askAlexa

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
            case .shortcut: return "Run a Shortcut"
            case .webhook: return "Call a webhook"
            case .script: return "Run a script"
            case .openURL: return "Open a URL or app link"
            case .wait: return "Wait"
            case .playMusic: return "Play a playlist"
            case .askAlexa: return "Ask Alexa"
            }
        }

        var changesDeviceLighting: Bool {
            switch self {
            case .keyboardLightsOff, .mouseLightOff, .mouseColor, .dockLightOff, .restoreLighting, .nightSwitch:
                return true
            default: return false
            }
        }

        /// The one specific accessory a step drives, if any. Such a step is
        /// offered only while that accessory is connected. Turning keyboard
        /// lighting off also dims the Mac's own backlight, so it is always offered.
        var device: HomeDevice? {
            switch self {
            case .mouseLightOff, .mouseColor: return .mouse
            case .dockLightOff: return .dockLight
            default: return nil
            }
        }

        /// A step whose accessory was checked and found missing.
        func isMissingDevice(in presence: HomeDevicePresence) -> Bool {
            guard presence.checked, let device else { return false }
            return !presence.contains(device)
        }

        /// What the editor's Add Action menu offers.
        static func offered(with presence: HomeDevicePresence) -> [Action] {
            allCases.filter { action in action.device.map { presence.contains($0) } ?? true }
        }
    }

    struct Step: Codable, Identifiable, Equatable {
        var id = UUID()
        var action: Action
        var argument = ""
        var count = 30
        // Bento: automation — optional so routines saved before these existed still decode.
        /// Webhook HTTP method, "GET" or "POST"; nil means POST.
        var method: String?
        /// Webhook POST body, sent as-is.
        var body: String?
        /// Webhook POST Content-Type header.
        var contentType: String?
        // Bento: cues
        /// The percentage the fireplace step dims to; nil means Lights Out's own.
        var brightness: Int?

        /// A new step with the defaults the editor starts it from.
        static func new(_ action: Action) -> Step {
            switch action {
            case .mouseColor: return Step(action: action, argument: "#000000")
            case .webhook: return Step(action: action, method: HomeWebhook.Method.post.rawValue,
                                       contentType: "application/json")
            case .wait: return Step(action: action, count: 5)
            case .fireplace: return Step(action: action, count: lightsOutMinutes)
            default: return Step(action: action)
            }
        }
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
    // Bento: cues — optional so routines saved before it existed still decode.
    /// The routine has its own button in the menu bar.
    var menuBar: Bool?

    /// Minutes until Lights Out switches the room off.
    static let lightsOutMinutes = 15

    static let lightsOut = HomeRoutine(title: "Lights Out", steps: [
        Step.new(.fireplace), Step(action: .keyboardLightsOff), Step(action: .dockLightOff),
        Step(action: .mouseLightOff), Step(action: .sleepDisplays)
    ])
    /// Lights Out for this Mac: only the device steps whose devices are here.
    /// The fireplace scene needs a paired Hue bridge; nothing replaces it otherwise.
    static func lightsOut(for presence: HomeDevicePresence, huePaired: Bool) -> HomeRoutine {
        var steps: [Step] = []
        if huePaired { steps.append(.new(.fireplace)) }
        if presence.galaxyKeyboard || presence.macKeyboardBacklight { steps.append(Step(action: .keyboardLightsOff)) }
        if presence.dockLight { steps.append(Step(action: .dockLightOff)) }
        if presence.mouse { steps.append(Step(action: .mouseLightOff)) }
        steps.append(Step(action: .sleepDisplays))
        return template(HomeRoutine(title: lightsOut.title, steps: steps))
    }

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

    // Bento: cues
    /// Only starts music, so running it needs no second thought. Any other
    /// link could make another app do anything.
    var isPlaylist: Bool {
        steps.contains { $0.action == .playMusic } && steps.allSatisfy { step in
            step.action == .wait
                || step.action == .playMusic && [.spotify, .music].contains((try? HomeMusic.target(from: step.argument))?.app)
        }
    }

    var runTitle: String { "\(isPlaylist ? "Play" : "Run") \(title)" }

    var symbolName: String {
        if isPlaylist { return "music.note.list" }
        let bedtime: Set<Action> = [.fireplace, .roomOff, .sleepDisplays, .nightSwitch]
        return steps.contains { bedtime.contains($0.action) } ? "moon.stars" : "sparkles"
    }

    static func playlist(named name: String, link: String, menuBar: Bool) -> HomeRoutine {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var step = Step.new(.playMusic)
        step.argument = link.trimmingCharacters(in: .whitespacesAndNewlines)
        return HomeRoutine(title: name.isEmpty ? "My playlist" : name, steps: [step], menuBar: menuBar ? true : nil)
    }

    private static let deliveryWindow: TimeInterval = 90

    struct PendingRun {
        let deadline: Date
        let receivedAtUptime: TimeInterval

        func isTimely(now: Date, uptime: TimeInterval) -> Bool {
            // Waiting behind another routine while awake is expected. Sleep
            // still ages a queued action just as it ages an undelivered timer.
            let awakeWait = max(0, uptime - receivedAtUptime)
            return now >= deadline && now.timeIntervalSince(deadline) - awakeWait < HomeRoutine.deliveryWindow
        }
    }

    static func isTimely(_ deadline: Date, now: Date) -> Bool {
        (0..<deliveryWindow).contains(now.timeIntervalSince(deadline))
    }

    /// A delayed delivery may cover several different routines. Consume expired
    /// one-shots as well, but only look back through the grace period for repeats.
    func dueRun(from first: Date, through now: Date, calendar: Calendar = .current) -> Date? {
        guard first <= now else { return nil }
        if scheduling == .once {
            return scheduled && !steps.isEmpty && (first...now).contains(date) ? date : nil
        }
        let after = max(first.addingTimeInterval(-1), now.addingTimeInterval(-Self.deliveryWindow))
        guard let fire = nextRun(after: after, calendar: calendar), (first...now).contains(fire) else { return nil }
        return fire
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
            // Resolve from local midnight so recalculation inside the second
            // fall-back hour still sees the first occurrence as already past.
            let today = calendar.startOfDay(for: now)
            for offset in 0...7 {
                guard let day = calendar.date(byAdding: .day, value: offset, to: today),
                      weekdays.contains(calendar.component(.weekday, from: day)),
                      let fire = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day,
                                               matchingPolicy: .nextTime, repeatedTimePolicy: .first),
                      fire > now else { continue }
                return fire
            }
            return nil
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

// Bento: automation
enum HomeDevice: String, Sendable {
    case galaxyKeyboard, mouse, dockLight
}

/// Which of the supported accessories were found the last time Bento looked.
struct HomeDevicePresence: Equatable, Sendable {
    /// False until the first check finishes, so nothing reads as missing yet.
    var checked = false
    var galaxyKeyboard = false
    var mouse = false
    var dockLight = false
    var macKeyboardBacklight = false

    func contains(_ device: HomeDevice) -> Bool {
        switch device {
        case .galaxyKeyboard: return galaxyKeyboard
        case .mouse: return mouse
        case .dockLight: return dockLight
        }
    }
}

/// How the last routine went. A failure stays, with its time, until the next run: for one that ran
/// overnight this is its only record. Anything else is news for a minute.
struct HomeRoutineStatus {
    let text: String
    var failed = false
    var date = Date()

    func line(now: Date) -> String? {
        guard failed else { return now.timeIntervalSince(date) < 60 ? text : nil }
        let time = DateFormatter()
        time.dateStyle = .medium
        time.timeStyle = .short
        time.doesRelativeDateFormatting = true
        return text + "\n" + time.string(from: date)
    }

    /// What the Home tab says, the bridge first: it explains a switch that just flipped back.
    static func lines(hue: String?, routine: HomeRoutineStatus?, now: Date) -> [String] {
        [hue, routine?.line(now: now)].compactMap { $0 }
    }
}
