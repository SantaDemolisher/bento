// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import SwiftUI

/// The weather on its own: now, the next hours and the days ahead. Shown
/// under the weather's menu bar item and as the panel's Weather tab.
struct WeatherView: View {
    enum Context { case dropdown, panel }
    static let dropdownWidth: CGFloat = 344

    var width: CGFloat = PanelMetrics.contentWidth
    var context: Context = .panel
    /// Snapshot hooks: fixed inputs so offscreen renders are deterministic.
    var nowOverride: Date?
    var snapshotOverride: WeatherSnapshot?
    var statusOverride: WeatherService.Status?

    @ObservedObject private var weather = WeatherService.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.notchPresentation) private var notchPresentation

    private var isFixed: Bool { nowOverride != nil }
    private var snapshot: WeatherSnapshot? { isFixed ? snapshotOverride : weather.usableSnapshot }
    private var status: WeatherService.Status { statusOverride ?? (isFixed ? .idle : weather.status) }
    private var tint: Color { PanelSectionID.weather.accent }

    var body: some View {
        TimelineView(.everyMinute) { context in content(now: nowOverride ?? context.date) }
            .watchesWeather(when: !isFixed)
    }

    private func content(now: Date) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let snapshot {
                currentCard(snapshot, now: now)
                hoursCard(snapshot, now: now)
                daysCard(snapshot, now: now)
            } else {
                emptyCard
            }
            footer
        }
        .frame(width: width, alignment: .leading)
    }

    // MARK: Now

    private func currentCard(_ snapshot: WeatherSnapshot, now: Date) -> some View {
        let today = snapshot.today(at: now)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                WeatherGlyph(code: snapshot.current.weatherCode, isDay: snapshot.current.isDay, size: 34)
                    .frame(width: 46)
                VStack(alignment: .leading, spacing: 0) {
                    Text(WeatherSupport.temperatureText(snapshot.current.temperature))
                        .font(.system(size: 32, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                    Text(WeatherSupport.description(code: snapshot.current.weatherCode))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                VStack(alignment: .trailing, spacing: 3) {
                    Text(snapshot.location.name)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(2)
                        .multilineTextAlignment(.trailing)
                    if let today {
                        HStack(spacing: 7) {
                            extreme("arrow.up", today.high, label: "High")
                            extreme("arrow.down", today.low, label: "Low")
                        }
                    }
                }
            }
            Divider().opacity(0.5)
            HStack(alignment: .top, spacing: 0) {
                ForEach(details(snapshot, now: now), id: \.title) { detail in
                    VStack(spacing: 2) {
                        Text(detail.value)
                            .font(.system(size: 12, weight: .semibold))
                            .monospacedDigit()
                        Text(detail.title)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .panelHeroCard(tint: tint)
    }

    private func extreme(_ symbol: String, _ value: Double, label: String) -> some View {
        HStack(spacing: 2) {
            Image(systemName: symbol).font(.system(size: 8, weight: .bold)).foregroundStyle(.tertiary)
            Text(WeatherSupport.temperatureText(value))
                .font(.system(size: 11.5, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label) \(WeatherSupport.temperatureText(value))")
    }

    private func details(_ snapshot: WeatherSnapshot, now: Date) -> [(title: String, value: String)] {
        let current = snapshot.current
        var details = [("Feels like", WeatherSupport.temperatureText(current.apparentTemperature)),
                       ("Wind", "\(Int(current.windSpeed.rounded())) \(snapshot.usesFahrenheit ? "mph" : "km/h")")]
        if let humidity = current.humidity { details.append(("Humidity", "\(Int(humidity.rounded()))%")) }
        if let sun = WeatherSupport.nextSun(snapshot, now: now) {
            var style = Date.FormatStyle(date: .omitted, time: .shortened)
            style.timeZone = snapshot.calendar.timeZone
            details.append((sun.rises ? "Sunrise" : "Sunset", sun.time.formatted(style)))
        }
        return details.map { (title: $0.0, value: $0.1) }
    }

    // MARK: Hours

    private func hoursCard(_ snapshot: WeatherSnapshot, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            PanelCardCaption(title: "Next hours", tint: captionTint)
            HStack(spacing: 0) {
                ForEach(WeatherSupport.upcomingHours(snapshot, now: now, count: 7), id: \.time) { hour in
                    VStack(spacing: 4) {
                        Text(hour.time <= now ? "Now"
                             : hour.time.formatted(Date.FormatStyle(timeZone: snapshot.calendar.timeZone).hour()))
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.secondary)
                        WeatherGlyph(code: hour.weatherCode, isDay: hour.isDay, size: 15)
                        Text(WeatherSupport.temperatureText(hour.temperature))
                            .font(.system(size: 12, weight: .semibold))
                            .monospacedDigit()
                        rain(hour.precipitationProbability)
                            .font(.system(size: 9, weight: .semibold))
                    }
                    .lineLimit(1)
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .panelCard(interactive: false)
    }

    /// A chance of rain worth planning for; a blank keeps the column's height.
    private func rain(_ chance: Double?) -> some View {
        let shown = chance.flatMap { (20...100).contains($0) ? Int($0.rounded()) : nil }
        return Text(shown.map { "\($0)%" } ?? " ")
            .monospacedDigit()
            .foregroundStyle(colorScheme == .light && !notchPresentation ? PanelPalette.deepCyan : .cyan)
            .accessibilityLabel(shown.map { "\($0)% chance of rain" } ?? "")
    }

    // MARK: Days

    private func daysCard(_ snapshot: WeatherSnapshot, now: Date) -> some View {
        let start = snapshot.calendar.startOfDay(for: now)
        let days = Array(snapshot.days.filter { $0.date >= start }.prefix(5))
        return VStack(alignment: .leading, spacing: 6) {
            PanelCardCaption(title: "Next days", tint: captionTint)
            ForEach(days, id: \.date) { day in
                HStack(spacing: 8) {
                    Text(snapshot.calendar.isDate(day.date, inSameDayAs: now) ? "Today"
                         : day.date.formatted(Date.FormatStyle(timeZone: snapshot.calendar.timeZone).weekday(.abbreviated)))
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: 42, alignment: .leading)
                    WeatherGlyph(code: day.weatherCode, isDay: true, size: 14)
                        .frame(width: 22)
                        .help(WeatherSupport.description(code: day.weatherCode))
                    rain(day.precipitationProbability)
                        .font(.system(size: 10, weight: .semibold))
                        .frame(width: 30, alignment: .leading)
                    Text(WeatherSupport.temperatureText(day.low))
                        .foregroundStyle(.secondary)
                        .frame(width: 30, alignment: .trailing)
                    WeatherRangeBar(range: WeatherSupport.range(of: day, among: days))
                    Text(WeatherSupport.temperatureText(day.high))
                        .fontWeight(.semibold)
                        .frame(width: 30, alignment: .trailing)
                }
                .font(.system(size: 12))
                .monospacedDigit()
                .frame(height: 22)
                .accessibilityElement(children: .combine)
            }
        }
        .panelCard(interactive: false)
    }

    private var captionTint: Color {
        PanelVibrance.headerTint(.weather, colorScheme: colorScheme, island: notchPresentation)
    }

    // MARK: Without a forecast

    private var emptyCard: some View {
        VStack(spacing: 8) {
            Image(systemName: isLoading ? "cloud.sun" : "cloud.sun.fill")
                .font(.system(size: 26))
                .foregroundStyle(.tertiary)
            Text(emptyTitle).font(.system(size: 12.5, weight: .semibold))
            Text(emptyDetail)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if !isLoading {
                HStack(spacing: 8) {
                    if case .failed = status { Button("Try Again") { weather.refresh(force: true) } }
                    Button("Choose a City…", action: openSettings)
                }
                .controlSize(.small)
                .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 18)
        .panelCard(interactive: false)
    }

    private var isLoading: Bool { status == .loading }

    private var emptyTitle: String {
        switch status {
        case .loading: return "Getting the forecast…"
        case .failed: return "The forecast isn't available"
        case .locationDenied: return "Location access is off"
        case .idle, .needsLocation: return "No forecast yet"
        }
    }

    private var emptyDetail: String {
        switch status {
        case .loading: return "From Open-Meteo, for \(weather.savedLocation?.name ?? "your time zone's city")."
        case .failed: return "Check your connection. Bento also tries again by itself."
        case .locationDenied, .idle, .needsLocation: return "Choose a city to see the weather there."
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 12) {
            if let snapshot {
                Text("Open-Meteo · \(snapshot.fetchedAt.formatted(date: .omitted, time: .shortened))")
                    .foregroundStyle(.tertiary)
            }
            Spacer()
            if snapshot != nil {
                Button { weather.refresh(force: true) } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .disabled(isLoading)
            }
            if context == .dropdown {
                Button(action: openSettings) { Label("Settings", systemImage: "gearshape") }
            }
        }
        .buttonStyle(.plain)
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 4)
    }

    private func openSettings() {
        SettingsRouter.shared.request(PanelSectionID.weather.settingsDestination)
        appDelegate()?.openSettingsWindow()
    }
}

/// One day's low to high on the scale of all the days shown, cool to warm.
private struct WeatherRangeBar: View {
    let range: ClosedRange<Double>
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        GeometryReader { proxy in
            Capsule()
                .fill(Color.primary.opacity(colorScheme == .light ? 0.08 : 0.12))
                .overlay(alignment: .leading) {
                    LinearGradient(colors: [PanelPalette.sky, .yellow, .orange], startPoint: .leading, endPoint: .trailing)
                        .mask(alignment: .leading) {
                            Capsule()
                                .frame(width: max(5, proxy.size.width * (range.upperBound - range.lowerBound)))
                                .offset(x: proxy.size.width * range.lowerBound)
                        }
                }
                .clipShape(Capsule())
        }
        .frame(height: 5)
        .accessibilityHidden(true)
    }
}

/// The Bento panel's Weather tab.
struct WeatherSection: View {
    var collapsible = true

    var body: some View {
        PanelSection(.weather, title: PanelSectionID.weather.title(L10n.shared.s), collapsible: collapsible) {
            WeatherView(width: PanelMetrics.contentWidth, context: .panel)
        }
    }
}
