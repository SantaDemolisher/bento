// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import SwiftUI

/// Today: date, month calendar, agenda, quick event entry and world clocks. Shown in the clock
/// dropdown and as the panel's Today tab, with the weather only where it is joined (`WeatherPlacement`).
struct TodayView: View {
    enum Context { case dropdown, panel }

    var width: CGFloat = 308
    var context: Context = .panel
    /// Snapshot hooks: fixed inputs so offscreen renders are deterministic.
    var nowOverride: Date? = nil
    var eventsOverride: [TodayEvent]? = nil
    var weatherOverride: WeatherSnapshot? = nil
    var accessOverride: TodayCalendarService.Access? = nil
    var remindersOverride: (access: ReminderAccess, items: [ReminderItem])? = nil // Bento: reminders

    @ObservedObject private var calendarService = TodayCalendarService.shared
    @ObservedObject private var weather = WeatherService.shared
    @AppStorage(DefaultsKey.todayShowsWeekNumbers) private var showWeekNumbers = true
    @AppStorage(DefaultsKey.todayISOWeekNumbers) private var isoWeeks = true
    @AppStorage(DefaultsKey.todayWorldClocks) private var worldClocksRaw = ""
    // Read for their changes; `WeatherPlacement` decides.
    @AppStorage(DefaultsKey.todayShowsWeather) private var dropdownForecast = true
    @AppStorage(DefaultsKey.menuBarWeatherEnabled) private var weatherItem = false
    @AppStorage(DefaultsKey.panelShowWeather) private var weatherTab = true
    @AppStorage(DefaultsKey.panelTodayShowsWeather) private var weatherJoinsToday = false
    // Bento: reminders
    @AppStorage(DefaultsKey.todayShowsReminders) private var showsReminders = true
    @ObservedObject private var reminders = ReminderService.shared
    @State var quickReminder = false
    @State private var quickSaving = false
    @Environment(\.colorScheme) private var colorScheme

    @State private var month = Date()
    @State private var selectedDay: Date?
    @State var quickText = ""
    @State private var quickError: String?
    @State private var quickSaved = false
    @FocusState private var quickFocused: Bool

    private var calendar: Calendar { .current }
    private var now: Date { nowOverride ?? Date() }
    private var access: TodayCalendarService.Access { accessOverride ?? calendarService.access }
    private var allEvents: [TodayEvent] { eventsOverride ?? calendarService.events }
    private var snapshot: WeatherSnapshot? { weatherOverride ?? weather.usableSnapshot }

    private var showsWeather: Bool {
        guard nowOverride == nil else { return weatherOverride != nil }
        _ = (dropdownForecast, weatherItem, weatherTab, weatherJoinsToday)
        return context == .dropdown ? WeatherPlacement.clockDropdownShowsForecast()
            : WeatherPlacement.panel() == .withToday
    }

    var body: some View {
        TimelineView(.everyMinute) { _ in content }
            .watchesWeather(when: nowOverride == nil && showsWeather)
            .watchesReminders(when: nowOverride == nil && showsReminders) // Bento: reminders
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            monthCard
            if showsReminders, reminderAccess != .denied { // Bento: reminders
                TodayDueCard(access: reminderAccess, loaded: remindersOverride != nil || reminders.loaded,
                             items: remindersOverride?.items ?? reminders.items, day: selectedDay, now: now)
            }
            agendaCard
            if !worldClocks.isEmpty { worldClockCard }
            if showsWeather, let snapshot { forecastCard(snapshot) }
            footer
        }
        .frame(width: width, alignment: .leading)
        .onAppear(perform: showToday)
        // The panel keeps this view after closing, so reopening it doesn't make it appear.
        .onReceive(NotificationCenter.default.publisher(for: .menuPanelWillShow)) { _ in
            if context == .panel, !MenuPanelFocus.shared.isSwitchingMetricAnchor { showToday() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: DispatchQueue.main)) { _ in
            if selectedDay == nil { showToday() }
        }
        .onChange(of: month) { old, value in
            if nowOverride == nil, !calendar.isDate(old, equalTo: value, toGranularity: .month) { calendarService.load(month: value) }
        }
    }

    private func showToday() {
        month = now
        selectedDay = nil
        if nowOverride == nil { calendarService.load(month: now) }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(now.formatted(.dateTime.weekday(.wide)))
                    .font(.system(size: 20, weight: .semibold, design: .rounded))
                Text(now.formatted(.dateTime.day().month(.wide).year()))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 6)
            if showsWeather { weatherGlance }
        }
        .padding(.horizontal, 2)
    }

    @ViewBuilder
    private var weatherGlance: some View {
        if let snapshot {
            HStack(spacing: 8) {
                WeatherGlyph(code: snapshot.current.weatherCode, isDay: snapshot.current.isDay, size: 22)
                VStack(alignment: .trailing, spacing: 0) {
                    Text(WeatherSupport.temperatureText(snapshot.current.temperature))
                        .font(.system(size: 20, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                    if let today = snapshot.today(at: now) {
                        Text("\(WeatherSupport.temperatureText(today.high)) / \(WeatherSupport.temperatureText(today.low))")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
            }
            .help("\(WeatherSupport.description(code: snapshot.current.weatherCode)) in \(snapshot.location.name), feels like \(WeatherSupport.temperatureText(snapshot.current.apparentTemperature))")
        } else {
            Button {
                // Bento: settingslinks — straight to the weather section.
                SettingsRouter.shared.request(FeatureSettingsDestination(.menuBar, sectionAnchor: .menuBarWeather))
                appDelegate()?.openSettingsWindow()
            } label: {
                Label(weatherPlaceholder, systemImage: "cloud.sun")
                    .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
        }
    }

    private var weatherPlaceholder: String {
        switch weather.status {
        case .loading: return "Loading…"
        case .locationDenied: return "Set a city"
        case .failed: return "Weather offline"
        default: return "Add weather"
        }
    }

    // MARK: Month

    private var monthCard: some View {
        let days = ClockCalendarSupport.monthGrid(for: month, calendar: calendar)
        let weeks = stride(from: 0, to: days.count, by: 7).map { Array(days[$0..<min($0 + 7, days.count)]) }
        let eventDays = Set(allEvents.flatMap {
            ClockCalendarSupport.eventDays(from: $0.start, to: $0.end, in: days, calendar: calendar)
        })
        return VStack(spacing: 4) {
            HStack(spacing: 4) {
                Text(month.formatted(.dateTime.month(.wide).year()))
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                navButton("chevron.left", help: "Previous month") { shiftMonth(-1) }
                Button("Today") {
                    month = now
                    selectedDay = nil
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(isCurrentMonth ? Color.secondary : Color.accentColor)
                .padding(.horizontal, 4)
                navButton("chevron.right", help: "Next month") { shiftMonth(1) }
            }
            .padding(.bottom, 2)
            HStack(spacing: 0) {
                if showWeekNumbers {
                    Color.clear.frame(width: 24, height: 1)
                }
                ForEach(Array(ClockCalendarSupport.weekdaySymbols(calendar: calendar).enumerated()), id: \.offset) { _, symbol in
                    Text(symbol).frame(maxWidth: .infinity)
                }
            }
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.secondary)
            ForEach(Array(weeks.enumerated()), id: \.offset) { _, week in
                HStack(spacing: 0) {
                    if showWeekNumbers, let middle = week.dropFirst(3).first ?? week.first {
                        Text("\(ClockCalendarSupport.weekNumber(of: middle, iso: isoWeeks, calendar: calendar))")
                            .font(.system(size: 9.5, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(.tertiary)
                            .frame(width: 24)
                    }
                    ForEach(week, id: \.self) { day in
                        dayCell(day, hasEvents: eventDays.contains(calendar.startOfDay(for: day)))
                    }
                }
            }
        }
        .panelCard(interactive: false)
    }

    private var isCurrentMonth: Bool {
        calendar.isDate(month, equalTo: now, toGranularity: .month)
    }

    private func shiftMonth(_ delta: Int) {
        selectedDay = nil
        month = calendar.date(byAdding: .month, value: delta, to: month) ?? month
    }

    private func navButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10.5, weight: .semibold))
                .frame(width: 22, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .help(help)
    }

    private func dayCell(_ day: Date, hasEvents: Bool) -> some View {
        let inMonth = calendar.isDate(day, equalTo: month, toGranularity: .month)
        let isToday = calendar.isDate(day, inSameDayAs: now)
        let isSelected = selectedDay.map { calendar.isDate($0, inSameDayAs: day) } ?? false
        let weekend = calendar.isDateInWeekend(day)
        return Button {
            selectedDay = isSelected ? nil : day
        } label: {
            VStack(spacing: 1) {
                Text("\(calendar.component(.day, from: day))")
                    .font(.system(size: 11.5, weight: isToday ? .bold : .medium))
                    .monospacedDigit()
                    .foregroundStyle(isToday ? Color.white
                                     : !inMonth ? Color.secondary.opacity(0.45)
                                     : weekend ? Color.secondary : Color.primary)
                    .frame(width: 23, height: 21)
                    .background(
                        Circle().fill(isToday ? Color.accentColor
                                      : isSelected ? Color.accentColor.opacity(0.18) : Color.clear)
                    )
                Circle()
                    .fill(hasEvents ? (inMonth ? Color.accentColor.opacity(0.85) : Color.secondary.opacity(0.4)) : Color.clear)
                    .frame(width: 3.5, height: 3.5)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 26)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(day.formatted(date: .complete, time: .omitted) + (hasEvents ? ", has events" : ""))
    }

    // MARK: Agenda

    private var agendaTitle: String {
        guard let selectedDay else { return "Up next" }
        return selectedDay.formatted(.dateTime.weekday(.wide).day().month(.abbreviated))
    }

    /// Several all-day events in one row, which opens today's full list.
    private static let allDayRow = "all-day"

    private var agendaEvents: [TodayEvent] {
        if let selectedDay {
            guard let interval = calendar.dateInterval(of: .day, for: selectedDay) else { return [] }
            return allEvents.filter { $0.start < interval.end && $0.end > interval.start }
        }
        let (next, allDay) = ClockCalendarSupport.upNext(allEvents, now: now)
        guard let first = allDay.first, allDay.count > 1 else { return next + allDay }
        return next + [TodayEvent(id: Self.allDayRow, title: "\(allDay.count) all-day events", start: first.start,
                                  end: now, allDay: true, location: allDay.map(\.title).joined(separator: ", "),
                                  calendarTitle: "", color: first.color, meeting: nil, calendarItemIdentifier: "")]
    }

    private var agendaCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                sectionTitle(agendaTitle)
                Spacer()
            }
            .padding(.horizontal, 2)
            VStack(alignment: .leading, spacing: 0) {
                switch access {
                case .notDetermined:
                    permissionRow(text: "See your events here and add new ones by typing.",
                                  button: "Allow Calendar Access") { calendarService.requestAccess() }
                case .denied:
                    permissionRow(text: "Calendar access is off for Bento.",
                                  button: "Open Privacy Settings") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                case .granted:
                    if agendaEvents.isEmpty {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.circle")
                                .foregroundStyle(.tertiary)
                            Text(selectedDay == nil ? "Nothing else today." : "No events.")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        ForEach(Array(agendaEvents.enumerated()), id: \.element.id) { index, event in
                            if index > 0 { Divider().padding(.leading, 18).opacity(0.5) }
                            eventRow(event)
                        }
                    }
                }
                if access == .granted || takesReminders { quickAdd }
            }
            .panelCard(interactive: false, padded: false)
        }
    }

    private func permissionRow(text: String, button: String, action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(text, systemImage: "calendar.badge.exclamationmark")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(button, action: action)
                .controlSize(.small)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func eventRow(_ event: TodayEvent) -> some View {
        let open = {
            if event.id == Self.allDayRow { selectedDay = now } else { calendarService.openInCalendar(event) }
        }
        return HStack(alignment: .top, spacing: 8) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(Color(nsColor: event.color))
                .frame(width: 3)
                .frame(maxHeight: .infinity)
                .padding(.vertical, 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(event.title)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                HStack(spacing: 5) {
                    if event.id != Self.allDayRow {
                        Text(ClockCalendarSupport.agendaTime(event, now: now, namesDay: selectedDay == nil))
                            .monospacedDigit()
                    }
                    if let soon = ClockCalendarSupport.startsInText(start: event.start, end: event.end, now: now), !event.allDay {
                        Text(soon)
                            .foregroundStyle(soon == "now" ? Color.green : Color.orange)
                            .fontWeight(.semibold)
                    }
                    if !event.location.isEmpty, event.meeting == nil {
                        Text(event.location).lineLimit(1)
                    }
                }
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
            }
            .focusable(interactions: .activate)
            .onKeyPress(.return) { open(); return .handled }
            .onKeyPress(.space) { open(); return .handled }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(event.id == Self.allDayRow ? "Show today’s events" : "Open in Calendar")
            .accessibilityAction { open() }
            Spacer(minLength: 4)
            EventAlertBell(event: event, now: now) // Bento: event-alerts
            if let meeting = event.meeting {
                Button {
                    NSWorkspace.shared.open(meeting.url)
                } label: {
                    Label("Join", systemImage: "video.fill")
                        .font(.system(size: 10.5, weight: .semibold))
                        .padding(.horizontal, 8)
                        .frame(height: 22)
                        .background(Capsule().fill(Color.accentColor))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                .help("Join on \(meeting.service.title)")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .onTapGesture(count: 2, perform: open)
        .contextMenu { EventAlertMenuItem(event: event, now: now) } // Bento: event-alerts
    }

    // Bento: reminders
    private var reminderAccess: ReminderAccess { remindersOverride?.access ?? reminders.access }
    private var takesReminders: Bool { showsReminders && reminderAccess == .granted }
    /// The only choice while Bento may add to just one of them.
    private var makesReminder: Bool { takesReminders && (quickReminder || access != .granted) }

    private var reminderDraft: ReminderDraft? {
        ReminderSupport.draft(quickText, now: now, monthFirst: Self.monthFirst, twelveHour: Self.twelveHour,
                              lists: reminders.lists)
    }

    private var quickPreview: String? {
        guard makesReminder else { return quickDraft.map(previewText) }
        return reminderDraft.map { draft in
            let list = (draft.list ?? reminders.usualList)?.title
            let when = ReminderSupport.when(draft, now: now)
            return "“\(draft.title)” · \(when)" + (list.map { " · \($0)" } ?? "") + "  ⏎"
        }
    }

    private func saveQuickReminder() {
        guard let draft = reminderDraft, !quickSaving else { return }
        let typed = quickText
        quickSaving = true
        reminders.add(draft) { problem in
            quickSaving = false
            quickError = problem
            // The field may hold the next one already.
            guard problem == nil, quickText == typed else { return }
            quickText = ""
            quickSaved = true
            if let due = draft.due {
                selectedDay = calendar.isDate(due, inSameDayAs: now) ? nil : calendar.startOfDay(for: due)
                month = due
            }
        }
    }

    private var quickDraft: QuickEventDraft? {
        QuickEventParser.parse(quickText, now: now, monthFirst: Self.monthFirst, twelveHour: Self.twelveHour)
    }

    // Bento: reminders. "5:30" is only the morning where clocks run to 24.
    static var twelveHour: Bool {
        QuickEventParser.saysTwelveHours(Locale.current.identifier)
    }

    static var monthFirst: Bool {
        let format = DateFormatter.dateFormat(fromTemplate: "Md", options: 0, locale: .current) ?? "M/d"
        return (format.firstIndex(of: "M") ?? format.startIndex) < (format.firstIndex(of: "d") ?? format.endIndex)
    }

    private var quickAdd: some View {
        VStack(alignment: .leading, spacing: 4) {
            Divider().opacity(0.5)
            HStack(spacing: 6) {
                Image(systemName: quickSaved ? "checkmark.circle.fill" : "plus.circle.fill")
                    .foregroundStyle(quickSaved ? Color.green : Color.accentColor)
                    .font(.system(size: 13))
                TextField(makesReminder ? FeatureStrings.reminders.placeholder : "Add: Lunch with Sam fri 1pm @ Luna", text: $quickText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5))
                    .focused($quickFocused)
                    .onSubmit { makesReminder ? saveQuickReminder() : saveQuickEvent() }
                    .onChange(of: quickText) { _, text in
                        quickError = nil
                        // Saving empties the field too.
                        if !text.isEmpty { quickSaved = false }
                    }
                    .task(id: quickSaved) {
                        guard quickSaved else { return }
                        try? await Task.sleep(for: .seconds(2))
                        quickSaved = false
                    }
                if takesReminders, access == .granted { QuickKindSwitch(reminder: $quickReminder) } // Bento: reminders
            }
            if !quickText.isEmpty, let preview = quickPreview {
                Text(preview)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 19)
            }
            if let quickError {
                Text(quickError)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.red)
                    .padding(.leading, 19)
            }
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 8)
    }

    private func previewText(_ draft: QuickEventDraft) -> String {
        var text = "“\(draft.title)” · "
        if draft.allDay {
            text += draft.start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) + ", all day"
        } else {
            text += draft.start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute())
                + "–" + draft.end.formatted(date: .omitted, time: .shortened)
        }
        if let location = draft.location { text += " · \(location)" }
        return text + "  ⏎"
    }

    private func saveQuickEvent() {
        guard let draft = quickDraft else { return }
        if let error = calendarService.create(draft) {
            quickError = error
        } else {
            quickText = ""
            quickSaved = true
            selectedDay = calendar.startOfDay(for: draft.start)
            month = draft.start
        }
    }

    // MARK: World clocks

    private var worldClocks: [ClockCalendarSupport.WorldClock] {
        ClockCalendarSupport.decodeWorldClocks(worldClocksRaw)
    }

    private var worldClockCard: some View {
        return VStack(alignment: .leading, spacing: 5) {
            ForEach(worldClocks) { clock in
                let zone = TimeZone(identifier: clock.identifier) ?? .current
                let night = ClockCalendarSupport.isNight(in: zone, at: now)
                HStack(spacing: 5) {
                    Image(systemName: night ? "moon.fill" : "sun.max.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(night ? Color.indigo : Color.orange)
                        .frame(width: 11)
                    Text(clock.label)
                        .font(.system(size: 11, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help("\(clock.identifier), \(ClockCalendarSupport.offsetText(of: zone, relativeTo: .current, at: now))")
                    Spacer(minLength: 6)
                    Text(ClockCalendarSupport.offsetText(of: zone, relativeTo: .current, at: now))
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                    Text(zonedTime(now, zone))
                        .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                }
            }
        }
        .panelCard(interactive: false)
    }

    private func zonedTime(_ date: Date, _ zone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.timeZone = zone
        formatter.locale = .current
        formatter.setLocalizedDateFormatFromTemplate("jmm")
        return formatter.string(from: date)
    }

    // MARK: Forecast

    private func forecastCard(_ snapshot: WeatherSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                sectionTitle(snapshot.location.name)
                Spacer()
                Text(WeatherSupport.description(code: snapshot.current.weatherCode))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 0) {
                ForEach(WeatherSupport.upcomingHours(snapshot, now: now, count: 6), id: \.time) { hour in
                    VStack(spacing: 3) {
                        Text(hour.time <= now ? "Now" : hour.time.formatted(Date.FormatStyle(timeZone: snapshot.calendar.timeZone).hour()))
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(.secondary)
                        WeatherGlyph(code: hour.weatherCode, isDay: hour.isDay, size: 13)
                        Text(WeatherSupport.temperatureText(hour.temperature))
                            .font(.system(size: 11, weight: .semibold))
                            .monospacedDigit()
                        if let rain = hour.precipitationProbability, (20...100).contains(rain) {
                            Text("\(Int(rain))%")
                                .font(.system(size: 8.5, weight: .semibold))
                                .foregroundStyle(.cyan)
                        } else {
                            Text(" ").font(.system(size: 8.5))
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            Divider().opacity(0.5)
            HStack(spacing: 0) {
                let start = snapshot.calendar.startOfDay(for: now)
                ForEach(snapshot.days.filter { $0.date >= start }.prefix(5), id: \.date) { day in
                    VStack(spacing: 3) {
                        Text(snapshot.calendar.isDate(day.date, inSameDayAs: now) ? "Today"
                             : day.date.formatted(Date.FormatStyle(timeZone: snapshot.calendar.timeZone).weekday(.abbreviated)))
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(.secondary)
                        WeatherGlyph(code: day.weatherCode, isDay: true, size: 13)
                        HStack(spacing: 3) {
                            Text(WeatherSupport.temperatureText(day.high))
                                .fontWeight(.semibold)
                            Text(WeatherSupport.temperatureText(day.low))
                                .foregroundStyle(.secondary)
                        }
                        .font(.system(size: 10.5))
                        .monospacedDigit()
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .panelCard(interactive: false)
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 12) {
            Button {
                calendarService.openInCalendar(nil)
            } label: {
                Label("Calendar", systemImage: "calendar")
            }
            Spacer()
            if context == .dropdown {
                Button {
                    // Bento: settingslinks — Today's own section of Menu Bar.
                    SettingsRouter.shared.request(PanelSectionID.today.settingsDestination)
                    appDelegate()?.openSettingsWindow()
                } label: {
                    Label("Settings", systemImage: "gearshape")
                }
            }
        }
        .buttonStyle(.plain)
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 4)
    }
}

/// The Bento panel's Today tab.
struct TodaySection: View {
    var collapsible = true

    var body: some View {
        PanelSection(.today, title: "Today", collapsible: collapsible) {
            TodayView(width: PanelMetrics.contentWidth, context: .panel)
        }
    }
}

/// A weather symbol that reads in both appearances (white clouds vanish in light mode).
struct WeatherGlyph: View {
    let code: Int
    let isDay: Bool
    var size: CGFloat = 13
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let name = WeatherSupport.symbolName(code: code, isDay: isDay)
        Group {
            if colorScheme == .dark || name.hasPrefix("sun") {
                Image(systemName: name).symbolRenderingMode(.multicolor)
            } else if name.hasPrefix("cloud"), name.contains("sun") || name.contains("moon") || name.contains("bolt") {
                // Layers: cloud, then sun/moon/bolt, then precipitation.
                Image(systemName: name)
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(Color(white: 0.55), name.contains("moon") ? Color.indigo : Color.yellow, Color.cyan)
            } else if name.hasPrefix("cloud") {
                // Layers: cloud, then precipitation.
                Image(systemName: name)
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(Color(white: 0.55), Color.cyan)
            } else {
                Image(systemName: name).foregroundStyle(Color.indigo)
            }
        }
        .font(.system(size: size))
        .frame(height: size + 3)
    }
}

/// Current conditions in the Dynamic Island's calendar page; nothing when off or stale.
struct NotchWeatherGlance: View {
    @ObservedObject private var weather = WeatherService.shared
    @AppStorage(DefaultsKey.todayShowsWeather) private var showsWeather = true

    var body: some View {
        if AppFeature.menuBarClock.isAvailable, showsWeather, let snapshot = weather.usableSnapshot {
            HStack(spacing: 5) {
                Image(systemName: WeatherSupport.symbolName(code: snapshot.current.weatherCode, isDay: snapshot.current.isDay))
                    .symbolRenderingMode(.multicolor)
                    .font(.system(size: 13))
                Text(WeatherSupport.temperatureText(snapshot.current.temperature))
                    .font(.system(size: 13, weight: .semibold))
                    .monospacedDigit()
                if let today = snapshot.today(at: Date()) {
                    Text("\(WeatherSupport.temperatureText(today.high))/\(WeatherSupport.temperatureText(today.low))")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.55))
                        .monospacedDigit()
                }
            }
            .fixedSize()
            .help("\(WeatherSupport.description(code: snapshot.current.weatherCode)) in \(snapshot.location.name)")
        }
    }
}

/// The panel header's date, opening Today, and weather, opening its own tab or Today when joined to it.
struct PanelHeaderGlance: View {
    @ObservedObject private var weather = WeatherService.shared
    @AppStorage(DefaultsKey.panelShowWeather) private var weatherTab = true
    @AppStorage(DefaultsKey.panelTodayShowsWeather) private var weatherJoinsToday = false

    var body: some View {
        let placement = WeatherPlacement.panel(ownTab: weatherTab, joined: weatherJoinsToday)
        if AppFeature.menuBarClock.isAvailable {
            HStack(spacing: 0) {
                Button { open(.today) } label: {
                    Text(Date().formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Today")
                Spacer(minLength: 60)
                if placement != .off, let snapshot = weather.usableSnapshot {
                    Button { open(placement == .ownTab ? .weather : .today) } label: {
                        HStack(spacing: 4) {
                            WeatherGlyph(code: snapshot.current.weatherCode, isDay: snapshot.current.isDay, size: 11)
                            Text(WeatherSupport.temperatureText(snapshot.current.temperature))
                                .font(.system(size: 11, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("\(WeatherSupport.description(code: snapshot.current.weatherCode)) in \(snapshot.location.name)")
                }
            }
            .padding(.horizontal, 4)
            .watchesWeather(when: placement != .off)
        }
    }

    private func open(_ section: PanelSectionID) {
        guard PanelLayout.isVisibleInPanel(section) else { return }
        MenuPanelFocus.shared.focus(section)
    }
}

// The main popover keeps its hosting controller when closed.
private struct WeatherSurfaceVisibleKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    var weatherSurfaceVisible: Bool {
        get { self[WeatherSurfaceVisibleKey.self] }
        set { self[WeatherSurfaceVisibleKey.self] = newValue }
    }
}

extension View {
    /// Keeps the forecast current while this view shows it.
    func watchesWeather(when enabled: Bool = true) -> some View {
        modifier(WeatherViewer(enabled: enabled))
    }
}

private struct WeatherViewer: ViewModifier {
    let enabled: Bool
    @Environment(\.weatherSurfaceVisible) private var surfaceVisible
    @State private var viewer = UUID()

    func body(content: Content) -> some View {
        let visible = enabled && surfaceVisible
        content
            .onAppear { WeatherService.shared.setVisible(visible, viewer: viewer) }
            .onChange(of: visible) { _, visible in
                WeatherService.shared.setVisible(visible, viewer: viewer)
            }
            .onDisappear { WeatherService.shared.setVisible(false, viewer: viewer) }
    }
}
