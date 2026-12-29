// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import EventKit

/// Registers the launcher's own providers and built-in commands once.
enum LauncherBuiltins {
    private static var registered = false

    static func registerAll() {
        guard !registered else { return }
        registered = true
        let registry = LauncherRegistry.shared
        registry.register(LauncherTabsProvider())
        registry.register(LauncherBookmarksProvider())
        registry.register(LauncherHistoryProvider())
        registry.register(LauncherRecentDocumentsProvider())
        registry.register(LauncherCalendarProvider())
        registry.register(LauncherContactsProvider())
        registry.register(LauncherScriptCommandsProvider())
        registry.register(LauncherAIProviderRows())
        LauncherCommands.register(id: "launcher.system") { systemCommands() }
        // Bento: agent-sessions
        AgentSessionCommands.register()
        ReviewQueueCommands.register() // Bento: ready-to-check
        LimitForecastCommands.register() // Bento: limit-forecast
        ReminderCommands.register() // Bento: reminders
        DeskCommands.register() // Bento: desks
        DictationCommands.register() // Bento: dictation
        registry.register(ScreenshotLauncherProvider()) // Bento: screenshot-names
    }

    /// The system commands the original catalog did not have yet.
    static func systemCommands() -> [CommandBarEntry] {
        let text = FeatureStrings.launcher(L10n.shared.language)
        func restart(_ name: String, id: String, title: String, symbol: String) -> CommandBarEntry {
            CommandBarEntry(id: id, title: title, subtitle: text.systemCaption,
                            keywords: "relaunch kill reload \(name.lowercased())",
                            icon: .symbol(symbol),
                            run: { _ in
                                DispatchQueue.global(qos: .userInitiated).async {
                                    _ = Shell.run("/usr/bin/killall", [name])
                                }
                            })
        }
        var rows = [
            restart("Finder", id: "action.launcher.restartFinder", title: text.restartFinder, symbol: "face.smiling"),
            restart("Dock", id: "action.launcher.restartDock", title: text.restartDock, symbol: "dock.rectangle"),
        ]
        var schedule = CommandBarEntry(
            id: "action.launcher.mySchedule", title: text.mySchedule, subtitle: LauncherSources.title(.calendar),
            keywords: "agenda calendar today events meetings upcoming",
            icon: .symbol("calendar.day.timeline.left"), keepsBarOpen: true,
            run: { _ in LauncherSchedule.open() })
        schedule.launcher = LauncherRowDetail(primaryActionTitle: text.primaryOpen)
        rows.append(schedule)
        rows.append(CommandBarEntry(id: "action.launcher.airdrop", title: "Open AirDrop",
                                    subtitle: text.systemCaption, keywords: "share send files nearby Finder",
                                    icon: .symbol("airplayaudio"), run: { _ in
            NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app/Contents/Applications/AirDrop.app"))
        }))
        rows.append(CommandBarEntry(id: "action.launcher.timer", title: "Start Timer",
                                    subtitle: text.timerCaption, keywords: "set timer countdown minutes",
                                    icon: .symbol("timer"), numericRange: 1...Int(NotchTimerSupport.timerLimit / 60),
                                    run: { startTimer(.timer, seconds: ($0 ?? 5) * 60) }))
        rows.append(timerEntry(seconds: 25 * 60, id: "action.launcher.timer25"))
        rows.append(CommandBarEntry(id: "action.launcher.stopwatch", title: "Start Stopwatch",
                                    subtitle: text.timerCaption, keywords: "stopwatching count up elapsed time",
                                    icon: .symbol("stopwatch"), run: { _ in startTimer(.stopwatch) }))
        rows.append(contentsOf: timerControls())
        return rows
    }

    static func timerEntry(seconds: Int, id: String, countsUsage: Bool = true) -> CommandBarEntry {
        let text = FeatureStrings.launcher(L10n.shared.language)
        let minutes = seconds / 60
        return CommandBarEntry(id: id,
                               title: String(format: text.startTimerFormat, LauncherTimerQuery.label(seconds)),
                               subtitle: text.timerCaption, keywords: "timer countdown \(minutes)m \(minutes) minutes",
                               icon: .symbol("timer"), countsUsage: countsUsage,
                               run: { _ in startTimer(.timer, seconds: seconds) })
    }

    private static func startTimer(_ mode: NotchTimerMode, seconds: Int = 300) {
        let timer = NotchTimerService.shared
        guard timer.start(mode: mode, minutes: seconds / 60, seconds: seconds, fromLauncher: true) else {
            QuickToolHUD.show(icon: "timer", message: "Finish or dismiss the current session first.")
            return
        }
        let title = mode == .stopwatch ? "Stopwatch started" : "Timer started · \(LauncherTimerQuery.label(seconds))"
        QuickToolHUD.show(icon: mode == .stopwatch ? "stopwatch" : "timer", message: title)
    }

    private static func timerControls() -> [CommandBarEntry] {
        let timer = NotchTimerService.shared
        let session = timer.session
        guard session.hasLauncherControls else { return [] }
        let name = session.countsUp ? "Stopwatch" : session.mode == .pomodoro ? "Pomodoro" : "Timer"
        let prefix = "action.launcher.\(name.lowercased())"
        let symbol = session.countsUp ? "stopwatch" : "timer"
        var rows = [CommandBarEntry(id: "\(prefix).status", title: "Show \(name) Status",
                                    subtitle: NotchTimerSupport.clockText(for: session, at: timer.now),
                                    keywords: "remaining time elapsed \(name)", icon: .symbol(symbol),
                                    run: { _ in
            let reading = NotchTimerSupport.clockText(for: timer.session, at: timer.now)
            QuickToolHUD.show(icon: symbol, message: "\(name) · \(reading)")
        })]
        if session.isRunning || session.isPaused {
            rows.append(CommandBarEntry(id: "\(prefix).\(session.isPaused ? "resume" : "pause")",
                                        title: "\(session.isPaused ? "Resume" : "Pause") \(name)",
                                        subtitle: name, icon: .symbol(session.isPaused ? "play" : "pause"),
                                        run: { _ in timer.pauseOrResume() }))
        }
        if session.canStartNext {
            let phase = FeatureStrings.notchActivities(.enUS).phase(session.nextPhase)
            rows.append(CommandBarEntry(id: "\(prefix).next", title: "Start \(phase)", subtitle: name,
                                        icon: .symbol("play"), run: { _ in timer.startNext() }))
        }
        let verb = session.completed ? "Dismiss" : session.countsUp ? "Reset" : "Stop"
        rows.append(CommandBarEntry(id: "\(prefix).\(verb.lowercased())", title: "\(verb) \(name)",
                                    subtitle: name, keywords: "cancel stop clear reset \(name)", icon: .symbol("stop"),
                                    run: { _ in timer.cancel() }))
        return rows
    }
}

/// Documents opened recently on this Mac, from Spotlight's own record of
/// when each file was last used. No permission involved.
final class LauncherRecentDocumentsProvider: NSObject, LauncherProvider {
    let source = CommandBarSource.recentDocuments
    private(set) var searchableEntries: [CommandBarEntry] = []
    private var query: NSMetadataQuery?
    private var lastRead: Date?
    /// Read on the main thread as the query starts.
    private var text = FeatureStrings.launcher(.enUS)
    /// Spotlight is asked and answers here, off the main thread: starting a
    /// query and reading 150 files from it held up the keys typed meanwhile.
    private let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .utility
        return queue
    }()

    func launcherWillOpen() {
        if let lastRead, Date().timeIntervalSince(lastRead) < 120 { return }
        guard query == nil else { return }
        let query = NSMetadataQuery()
        query.operationQueue = queue
        text = FeatureStrings.launcher(L10n.shared.language)
        query.searchScopes = [NSMetadataQueryUserHomeScope]
        let since = Date().addingTimeInterval(-21 * 86_400) as NSDate
        query.predicate = NSPredicate(
            format: "kMDItemLastUsedDate >= %@ AND kMDItemContentTypeTree != 'com.apple.application' AND kMDItemContentTypeTree != 'public.folder'",
            since)
        query.sortDescriptors = [NSSortDescriptor(key: "kMDItemLastUsedDate", ascending: false)]
        NotificationCenter.default.addObserver(self, selector: #selector(finished),
                                               name: .NSMetadataQueryDidFinishGathering, object: query)
        self.query = query
        queue.addOperation { [weak self] in
            guard !query.start() else { return }
            DispatchQueue.main.async { self?.query = nil }
        }
    }

    @objc private func finished(_ note: Notification) {
        guard let query = note.object as? NSMetadataQuery else { return }
        query.disableUpdates()
        query.stop()
        NotificationCenter.default.removeObserver(self, name: .NSMetadataQueryDidFinishGathering, object: query)
        let home = NSHomeDirectory()
        var rows: [CommandBarEntry] = []
        let count = min(query.resultCount, 400)
        for index in 0..<count {
            guard rows.count < 150,
                  let item = query.result(at: index) as? NSMetadataItem,
                  let path = item.value(forAttribute: NSMetadataItemPathKey) as? String,
                  !path.contains("/Library/"), !path.contains("/."),
                  !path.hasSuffix(".app") else { continue }
            let name = (item.value(forAttribute: NSMetadataItemDisplayNameKey) as? String)
                ?? (path as NSString).lastPathComponent
            let used = item.value(forAttribute: "kMDItemLastUsedDate") as? Date
            let folder = ((path as NSString).deletingLastPathComponent)
                .replacingOccurrences(of: home, with: "~")
            var row = CommandBarEntry(
                id: "recent.\(path)", title: name,
                subtitle: folder,
                keywords: (path as NSString).pathExtension + " " + text.recentCaption.lowercased(),
                icon: .filePath(path),
                revealPath: path,
                run: { _ in NSWorkspace.shared.open(URL(fileURLWithPath: path)) })
            row.launcher = LauncherRowDetail(filePath: path, primaryActionTitle: text.primaryOpen,
                                             accessory: used.map(LauncherRelativeTime.short),
                                             copyText: path)
            rows.append(row)
        }
        DispatchQueue.main.async {
            self.query = nil
            self.lastRead = Date()
            self.searchableEntries = rows
            LauncherRegistry.shared.providerDidChange()
        }
    }
}

enum LauncherRelativeTime {
    static func short(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: date, relativeTo: Date())
    }
}

/// Upcoming events (next 7 days) from the calendars the Mac already shares
/// with Bento. Never asks for access itself: the Dynamic Island's calendar
/// is where that is granted.
final class LauncherCalendarProvider: LauncherProvider {
    let source = CommandBarSource.calendar
    private(set) var searchableEntries: [CommandBarEntry] = []
    private var lastRead: Date?
    private let store = EKEventStore()

    static var hasAccess: Bool {
        EKEventStore.authorizationStatus(for: .event) == .fullAccess
    }

    func launcherWillOpen() {
        // Asking macOS about access can hold up the opening bar.
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let hasAccess = Self.hasAccess
            DispatchQueue.main.async { self?.refresh(hasAccess: hasAccess) }
        }
    }

    private func refresh(hasAccess: Bool) {
        guard hasAccess else {
            lastRead = nil
            guard !searchableEntries.isEmpty else { return }
            searchableEntries = []
            LauncherRegistry.shared.providerDidChange()
            return
        }
        if let lastRead, Date().timeIntervalSince(lastRead) < 60 { return }
        let started = Date()
        lastRead = started
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }
            let events = LauncherSchedule.events(store: self.store, days: 7)
            let rows = events.map(LauncherSchedule.row(for:))
            DispatchQueue.main.async {
                guard self.lastRead == started else { return }
                let authorized = Self.hasAccess
                if !authorized { self.lastRead = nil }
                self.searchableEntries = authorized ? rows : []
                LauncherRegistry.shared.providerDidChange()
            }
        }
    }
}

/// "My Schedule": today and tomorrow, as a list page.
enum LauncherSchedule {
    static func events(store: EKEventStore, days: Int) -> [EKEvent] {
        let start = Calendar.current.startOfDay(for: Date())
        guard let end = Calendar.current.date(byAdding: .day, value: days, to: start) else { return [] }
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
        return store.events(matching: predicate)
            .filter { $0.endDate > Date() && $0.isShownInBento }
            .sorted { $0.startDate < $1.startDate }
    }

    static func row(for event: EKEvent) -> CommandBarEntry {
        let text = FeatureStrings.launcher(L10n.shared.language)
        let when = describe(event)
        let link = meetingURL(event)
        let identifier = event.eventIdentifier ?? UUID().uuidString
        var row = CommandBarEntry(
            id: "event.\(identifier).\(Int(event.startDate.timeIntervalSince1970))",
            stableKey: "event.\(identifier)",
            title: event.title ?? "",
            subtitle: [when, event.location ?? ""].filter { !$0.isEmpty }.joined(separator: " · "),
            keywords: [event.calendar?.title ?? "", event.location ?? "", "event meeting"].joined(separator: " "),
            icon: .symbol(link == nil ? "calendar" : "video"),
            countsUsage: false,
            run: { _ in
                if let link {
                    NSWorkspace.shared.open(link)
                } else if let url = URL(string: "ical://ekevent/\(identifier)") {
                    NSWorkspace.shared.open(url)
                }
            })
        row.launcher = LauncherRowDetail(url: link, primaryActionTitle: link == nil ? text.primaryOpen : "Join",
                                         accessory: LauncherRelativeTime.short(event.startDate))
        return row
    }

    static func describe(_ event: EKEvent) -> String {
        let calendar = Calendar.current
        let time = DateFormatter()
        time.timeStyle = .short
        time.dateStyle = .none
        let dayName: String
        if calendar.isDateInToday(event.startDate) { dayName = "Today" }
        else if calendar.isDateInTomorrow(event.startDate) { dayName = "Tomorrow" }
        else {
            let day = DateFormatter()
            day.setLocalizedDateFormatFromTemplate("EEEE")
            dayName = day.string(from: event.startDate)
        }
        if event.isAllDay { return dayName + " · all day" }
        return "\(dayName) \(time.string(from: event.startDate))–\(time.string(from: event.endDate))"
    }

    /// A video-call link in the event's URL, location or notes.
    static func meetingURL(_ event: EKEvent) -> URL? {
        if let url = event.url, LauncherMeetingLinks.isMeeting(url.absoluteString) { return url }
        for text in [event.location, event.notes].compactMap({ $0 }) {
            if let link = LauncherMeetingLinks.first(in: text) { return link }
        }
        return nil
    }

    static func open() {
        let text = FeatureStrings.launcher(L10n.shared.language)
        guard LauncherCalendarProvider.hasAccess else {
            let model = LauncherDetailModel(body: text.calendarNeedsAccess, icon: .symbol("calendar"),
                                            actions: [.init(id: "settings", title: "Open Privacy Settings",
                                                            symbolName: "gearshape") {
                CommandBarService.shared.hide()
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
                    NSWorkspace.shared.open(url)
                }
            }])
            LauncherNavigator.shared.push(.detail(text.mySchedule, icon: .symbol("calendar"), model: model))
            return
        }
        let model = LauncherListModel(rows: [], primaryActionTitle: text.primaryOpen)
        model.loadRows {
            events(store: EKEventStore(), days: 2).map(row(for:))
        }
        model.emptyMessage = text.myScheduleEmpty
        LauncherNavigator.shared.push(.list(text.mySchedule, icon: .symbol("calendar.day.timeline.left"),
                                            model: model))
    }
}

/// Finds join links for the usual video-call services.
enum LauncherMeetingLinks {
    static let hosts = ["zoom.us", "meet.google.com", "teams.microsoft.com", "teams.live.com",
                        "whereby.com", "webex.com", "around.co", "meet.jit.si", "facetime.apple.com"]

    static func isMeeting(_ url: String) -> Bool {
        guard let host = URL(string: url)?.host?.lowercased() else { return false }
        return hosts.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    static func first(in text: String) -> URL? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else {
            return nil
        }
        let range = NSRange(text.startIndex..., in: text)
        return detector.matches(in: text, range: range)
            .compactMap(\.url)
            .first { isMeeting($0.absoluteString) }
    }
}
