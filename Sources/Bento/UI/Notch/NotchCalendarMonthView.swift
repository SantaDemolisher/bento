// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

/// The month as a grid. It stands beside the agenda of a tall island; one too
/// short for that gives the `height` it has left, and the weekday line and the
/// rows are sized to it, under the island's top row with the title, the arrows
/// and Today.
struct NotchCalendarMonthView: View {
    let month: Date
    let selectedDay: Date?
    let now: Date
    var height: CGFloat?
    let events: [NotchCalendarEvent]
    let text: NotchCalendarStrings
    let select: (Date) -> Void
    @Environment(\.locale) private var locale
    @AppStorage(DefaultsKey.notchCalendarWeekNumbers) private var weekNumbers = false

    private var fits: Bool { height == nil }
    private var weekdayHeight: CGFloat { fits ? 18 : NotchLayout.calendarMonthWeekdayHeight }
    private var rowHeight: CGFloat { height.map { NotchLayout.calendarMonthRowHeight(height: $0) } ?? 30 }
    private var circle: CGFloat { fits ? 24 : min(24, rowHeight - 3) }
    private var spacing: CGFloat { fits ? 2 : 0 }

    var body: some View {
        LazyVGrid(columns: NotchCalendarWeekNumber.columns(numbered: weekNumbers), spacing: fits ? 4 : 0) {
            if weekNumbers { Color.clear.frame(height: weekdayHeight).accessibilityHidden(true) }
            ForEach(0..<7, id: \.self) { column in
                Text(weekdaySymbols(locale)[(Calendar.current.firstWeekday - 1 + column) % 7])
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.white.opacity(0.45))
                    .frame(maxWidth: .infinity).frame(height: weekdayHeight)
                    .accessibilityHidden(true)
            }
            ForEach(NotchCalendarSupport.monthDays(containing: month), id: \.self) { date in
                if weekNumbers, NotchCalendarSupport.startsWeek(date) {
                    NotchCalendarWeekNumber(date: date, text: text, digit: circle, spacing: spacing, height: rowHeight)
                }
                NotchCalendarDayButton(date: date, month: month, selectedDay: selectedDay, now: now,
                                       events: events, text: text, fontSize: min(11, circle * 0.62), circle: circle,
                                       spacing: spacing, height: rowHeight, cornerRadius: fits ? 8 : 6) { _ in
                    select(date)
                }
            }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: fits ? nil : .infinity, maxHeight: fits ? nil : .infinity, alignment: .top)
    }
}

/// One week as a row of days across the page, for islands too short to hold
/// the month grid.
struct NotchCalendarWeekStrip: View {
    static let height: CGFloat = 52
    let focus: Date
    let selectedDay: Date?
    let now: Date
    let events: [NotchCalendarEvent]
    let text: NotchCalendarStrings
    let select: (Date) -> Void
    let week: () -> Void
    @Environment(\.locale) private var locale

    var body: some View {
        HStack(spacing: 4) {
            ForEach(NotchCalendarSupport.weekDays(containing: focus), id: \.self) { date in
                let weekday = weekdaySymbols(locale)[Calendar.current.component(.weekday, from: date) - 1]
                // A second tap on the selected day returns to the coming week.
                NotchCalendarDayButton(date: date, weekday: weekday, selectedDay: selectedDay, now: now,
                                       events: events, text: text, fontSize: 12, circle: 26,
                                       spacing: 2, height: Self.height, cornerRadius: 10) { selected in
                    selected ? week() : select(date)
                }
            }
        }
        .frame(height: Self.height)
        .foregroundStyle(.white)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(focus, format: .dateTime.month(.wide).year()))
    }
}

private func weekdaySymbols(_ locale: Locale) -> [String] {
    var calendar = Calendar.current
    calendar.locale = locale
    return calendar.veryShortStandaloneWeekdaySymbols
}

/// A day to pick: its number in a circle, over a dot for each of up to three
/// calendars with events that day.
private struct NotchCalendarDayButton: View {
    let date: Date
    /// Days outside this month are dimmed.
    var month: Date?
    var weekday: String?
    let selectedDay: Date?
    let now: Date
    let events: [NotchCalendarEvent]
    let text: NotchCalendarStrings
    let fontSize: CGFloat
    let circle: CGFloat
    let spacing: CGFloat
    let height: CGFloat
    let cornerRadius: CGFloat
    /// Told whether the day was already the selected one.
    let action: (Bool) -> Void
    @Environment(\.locale) private var locale
    private let accent = Color(red: 1, green: 0.36, blue: 0.39)

    var body: some View {
        let calendar = Calendar.current
        let isToday = calendar.isDate(date, inSameDayAs: now)
        let selected = selectedDay.map { calendar.isDate(date, inSameDayAs: $0) } ?? false
        let inMonth = month.map { calendar.isDate(date, equalTo: $0, toGranularity: .month) } ?? true
        let dayEvents = NotchCalendarSupport.events(events, on: date)
        let colors = dayEvents.reduce(into: [NotchCalendarColor]()) { result, event in
            if result.count < 3 && !result.contains(event.color) { result.append(event.color) }
        }
        Button { action(selected) } label: {
            VStack(spacing: spacing) {
                if let weekday {
                    Text(weekday)
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.white.opacity(0.45))
                }
                // The number alone: a formatted day carries the language's suffix,
                // as 28日 or 28일, which the circle cuts off.
                Text(calendar.component(.day, from: date), format: .number)
                    .font(.system(size: fontSize, weight: isToday || selected ? .bold : .medium))
                    .foregroundStyle(selected && !isToday ? .black : .white.opacity(isToday || inMonth ? 1 : 0.4))
                    .frame(width: circle, height: circle)
                    .background(isToday ? accent : selected ? .white : .clear, in: Circle())
                    .overlay {
                        Circle().strokeBorder(.white.opacity(selected && isToday ? 0.8 : 0), lineWidth: 1.5)
                    }
                HStack(spacing: 2) {
                    ForEach(Array(colors.enumerated()), id: \.offset) { _, color in
                        Circle().fill(color.color).frame(width: 3, height: 3)
                    }
                }
                .frame(height: 3)
            }
            .frame(maxWidth: .infinity).frame(height: height)
            .contentShape(Rectangle())
        }
        .buttonStyle(NotchButtonStyle(cornerRadius: cornerRadius, lifts: false))
        .help(date.formatted(.dateTime.weekday(.wide).day().month(.wide).year().locale(locale)))
        .accessibilityLabel(Text(date, format: .dateTime.weekday(.wide).day().month(.wide).year()))
        .accessibilityValue([isToday ? text.today : "", dayEvents.isEmpty ? "" : text.hasEvents]
            .filter { !$0.isEmpty }.joined(separator: ", "))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The number of the week a row of the month grid holds, in a narrow column
/// ahead of its days.
struct NotchCalendarWeekNumber: View {
    static let width: CGFloat = 18
    let date: Date
    let text: NotchCalendarStrings
    let digit: CGFloat
    let spacing: CGFloat
    let height: CGFloat

    static func columns(numbered: Bool) -> [GridItem] {
        (numbered ? [GridItem(.fixed(width), spacing: 0)] : [])
            + Array(repeating: GridItem(.flexible(), spacing: 0), count: 7)
    }

    var body: some View {
        VStack(spacing: spacing) {
            Text(NotchCalendarSupport.weekNumber(of: date), format: .number)
                .font(.system(size: 9, weight: .medium).monospacedDigit())
                .foregroundStyle(.white.opacity(0.45))
                .frame(height: digit)
                .accessibilityLabel(NotchCalendarSupport.weekNumberLabel(of: date, text: text))
            Color.clear.frame(height: 3)
        }
        .frame(width: Self.width, height: height)
    }
}
