// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import SwiftUI

/// Today: the date, weather, a month calendar with week numbers, the agenda
/// with one-click join buttons, quick event entry and world clocks. Shown in
/// the clock dropdown and as the Bento panel's Today tab.
struct TodayView: View {
    enum Context { case dropdown, panel }

    var width: CGFloat = 308
    var context: Context = .panel
    /// Snapshot hooks: fixed inputs so offscreen renders are deterministic.
    var nowOverride: Date? = nil
    var eventsOverride: [TodayEvent]? = nil
    var weatherOverride: WeatherSnapshot? = nil
    var accessOverride: TodayCalendarService.Access? = nil

    @ObservedObject private var calendarService = TodayCalendarService.shared
    @ObservedObject private var weather = WeatherService.shared
    @AppStorage(DefaultsKey.todayShowsWeekNumbers) private var showWeekNumbers = true
    @AppStorage(DefaultsKey.todayISOWeekNumbers) private var isoWeeks = true
    @AppStorage(DefaultsKey.todayWorldClocks) private var worldClocksRaw = ""
    @AppStorage(DefaultsKey.todayShowsWeather) private var showsWeather = true
    @Environment(\.colorScheme) private var colorScheme

    @State private var month = Date()
    @State private var selectedDay: Date?
    @State private var quickText = ""
    @State private var quickError: String?
    @State private var quickSaved = false
    @FocusState private var quickFocused: Bool

    private var calendar: Calendar { .current }
    private var now: Date { nowOverride ?? Date() }
    private var access: TodayCalendarService.Access { accessOverride ?? calendarService.access }
    private var allEvents: [TodayEvent] { eventsOverride ?? calendarService.events }
    private var snapshot: WeatherSnapshot? { weatherOverride ?? weather.usableSnapshot }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            monthCard
            agendaCard
            if !worldClocks.isEmpty { worldClockCard }
            if showsWeather, let snapshot { forecastCard(snapshot) }
            footer
        }
        .frame(width: width, alignment: .leading)
        .onAppear {
            if nowOverride == nil {
                month = now
                calendarService.load(month: month)
                weather.refresh()
            }
        }
        .onChange(of: month) { _, value in
            if nowOverride == nil { calendarService.load(month: value) }
        }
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
                Image(systemName: WeatherSupport.symbolName(code: snapshot.current.weatherCode, isDay: snapshot.current.isDay))
                    .symbolRenderingMode(.multicolor)
                    .font(.system(size: 22))
                VStack(alignment: .trailing, spacing: 0) {
                    Text(WeatherSupport.temperatureText(snapshot.current.temperature))
                        .font(.system(size: 20, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                    if let today = snapshot.days.first {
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
                SettingsRouter.shared.page = .menuBar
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
        let eventDays = Set(allEvents.flatMap { event -> [Date] in
            let start = calendar.startOfDay(for: event.start)
            let last = calendar.startOfDay(for: event.end.addingTimeInterval(event.allDay ? -1 : -0.5))
            var result: [Date] = []
            var day = start
            while day <= last && result.count < 42 {
                result.append(day)
                day = calendar.date(byAdding: .day, value: 1, to: day) ?? last.addingTimeInterval(1)
            }
            return result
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
                    Text("W").frame(width: 24)
                        .foregroundStyle(.tertiary)
                }
                ForEach(Array(ClockCalendarSupport.weekdaySymbols(calendar: calendar).enumerated()), id: \.offset) { _, symbol in
                    Text(symbol).frame(maxWidth: .infinity)
                }
            }
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.secondary)
            ForEach(Array(weeks.enumerated()), id: \.offset) { _, week in
                HStack(spacing: 0) {
                    if showWeekNumbers, let first = week.first {
                        Text("\(ClockCalendarSupport.weekNumber(of: first, iso: isoWeeks, calendar: calendar))")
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
                    .frame(width: 24, height: 22)
                    .background(
                        Circle().fill(isToday ? Color.accentColor
                                      : isSelected ? Color.accentColor.opacity(0.18) : Color.clear)
                    )
                Circle()
                    .fill(hasEvents ? (inMonth ? Color.accentColor.opacity(0.85) : Color.secondary.opacity(0.4)) : Color.clear)
                    .frame(width: 3.5, height: 3.5)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(day.formatted(date: .complete, time: .omitted) + (hasEvents ? ", has events" : ""))
    }

    // MARK: Agenda

    private var agendaTitle: String {
        guard let selectedDay, !calendar.isDate(selectedDay, inSameDayAs: now) else { return "Up next" }
        return selectedDay.formatted(.dateTime.weekday(.wide).day().month(.abbreviated))
    }

    private var agendaEvents: [TodayEvent] {
        if let selectedDay, !calendar.isDate(selectedDay, inSameDayAs: now) {
            guard let interval = calendar.dateInterval(of: .day, for: selectedDay) else { return [] }
            return allEvents.filter { $0.start < interval.end && $0.end > interval.start }
        }
        return Array(allEvents.filter { $0.end > now }.sorted { $0.start < $1.start }.prefix(context == .dropdown ? 6 : 5))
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
                    } else {
                        ForEach(Array(agendaEvents.enumerated()), id: \.element.id) { index, event in
                            if index > 0 { Divider().padding(.leading, 18).opacity(0.5) }
                            eventRow(event)
                        }
                    }
                    quickAdd
                }
            }
            .panelCard(interactive: false, padded: false)
        }
    }

    private func permissionRow(text: String, button: String, action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(text, systemImage: "calendar.badge.exclamationmark")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            Button(button, action: action)
                .controlSize(.small)
        }
        .padding(10)
    }

    private func eventRow(_ event: TodayEvent) -> some View {
        HStack(alignment: .top, spacing: 8) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(Color(nsColor: event.color))
                .frame(width: 3)
                .padding(.vertical, 2)
            VStack(alignment: .leading, spacing: 2) {
                Text(event.title)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                HStack(spacing: 5) {
                    Text(timeText(event))
                        .monospacedDigit()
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
            Spacer(minLength: 4)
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
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { calendarService.openInCalendar(event) }
    }

    private func timeText(_ event: TodayEvent) -> String {
        let sameDay = calendar.isDate(event.start, inSameDayAs: now)
        let dayPrefix = sameDay || selectedDay != nil ? ""
            : calendar.isDateInTomorrow(event.start) ? "Tomorrow " : event.start.formatted(.dateTime.weekday(.abbreviated)) + " "
        if event.allDay { return dayPrefix + "All day" }
        return dayPrefix + event.start.formatted(date: .omitted, time: .shortened)
            + "–" + event.end.formatted(date: .omitted, time: .shortened)
    }

    private var quickDraft: QuickEventDraft? {
        QuickEventParser.parse(quickText, now: now, monthFirst: Self.monthFirst)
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
                TextField("Add: Lunch with Sam fri 1pm @ Luna", text: $quickText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5))
                    .focused($quickFocused)
                    .onSubmit(saveQuickEvent)
                    .onChange(of: quickText) { _, _ in
                        quickError = nil
                        quickSaved = false
                    }
            }
            if let draft = quickDraft, !quickText.isEmpty {
                Text(previewText(draft))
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
        let columns = [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)]
        return LazyVGrid(columns: columns, alignment: .leading, spacing: 6) {
            ForEach(worldClocks) { clock in
                let zone = TimeZone(identifier: clock.identifier) ?? .current
                HStack(spacing: 6) {
                    Image(systemName: ClockCalendarSupport.isNight(in: zone, at: now) ? "moon.fill" : "sun.max.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(ClockCalendarSupport.isNight(in: zone, at: now) ? Color.indigo : Color.orange)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(clock.label)
                            .font(.system(size: 10.5, weight: .semibold))
                            .lineLimit(1)
                        Text(ClockCalendarSupport.offsetText(of: zone, relativeTo: .current, at: now))
                            .font(.system(size: 9.5))
                            .foregroundStyle(.tertiary)
                    }
                    Spacer(minLength: 2)
                    Text(zonedTime(now, zone))
                        .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(PanelSurface.cardFill(for: colorScheme)))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(PanelSurface.border(for: colorScheme), lineWidth: 0.6))
            }
        }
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
                ForEach(Array(WeatherSupport.upcomingHours(snapshot, now: now, count: 6).enumerated()), id: \.offset) { index, hour in
                    VStack(spacing: 3) {
                        Text(index == 0 ? "Now" : hour.time.formatted(.dateTime.hour()))
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(.secondary)
                        Image(systemName: WeatherSupport.symbolName(code: hour.weatherCode, isDay: hour.isDay))
                            .symbolRenderingMode(.multicolor)
                            .font(.system(size: 13))
                            .frame(height: 16)
                        Text(WeatherSupport.temperatureText(hour.temperature))
                            .font(.system(size: 11, weight: .semibold))
                            .monospacedDigit()
                        if let rain = hour.precipitationProbability, rain >= 20 {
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
            VStack(spacing: 3) {
                ForEach(Array(snapshot.days.prefix(context == .dropdown ? 5 : 4).enumerated()), id: \.offset) { index, day in
                    dayForecastRow(day, isToday: index == 0, range: temperatureRange(snapshot))
                }
            }
        }
        .panelCard(interactive: false)
    }

    private func temperatureRange(_ snapshot: WeatherSnapshot) -> ClosedRange<Double> {
        let lows = snapshot.days.map(\.low)
        let highs = snapshot.days.map(\.high)
        let low = lows.min() ?? 0
        let high = max(highs.max() ?? 1, low + 1)
        return low...high
    }

    private func dayForecastRow(_ day: WeatherSnapshot.Day, isToday: Bool, range: ClosedRange<Double>) -> some View {
        HStack(spacing: 8) {
            Text(isToday ? "Today" : day.date.formatted(.dateTime.weekday(.abbreviated)))
                .font(.system(size: 11, weight: .medium))
                .frame(width: 42, alignment: .leading)
            Image(systemName: WeatherSupport.symbolName(code: day.weatherCode, isDay: true))
                .symbolRenderingMode(.multicolor)
                .font(.system(size: 12))
                .frame(width: 20)
            Text(WeatherSupport.temperatureText(day.low))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(width: 30, alignment: .trailing)
            GeometryReader { proxy in
                let span = range.upperBound - range.lowerBound
                let start = (day.low - range.lowerBound) / span
                let end = (day.high - range.lowerBound) / span
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.08))
                    Capsule()
                        .fill(LinearGradient(colors: [.cyan, .yellow, .orange], startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(6, proxy.size.width * (end - start)))
                        .offset(x: proxy.size.width * start)
                }
            }
            .frame(height: 4)
            Text(WeatherSupport.temperatureText(day.high))
                .font(.system(size: 11, weight: .semibold))
                .monospacedDigit()
                .frame(width: 30, alignment: .trailing)
        }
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
                    SettingsRouter.shared.page = .menuBar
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
            TodayView(width: 308, context: .panel)
        }
    }
}
