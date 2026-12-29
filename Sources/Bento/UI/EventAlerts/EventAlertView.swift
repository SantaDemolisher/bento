// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import SwiftUI

struct EventAlertView: View {
    @ObservedObject var model: EventAlertModel
    var join: (TodayEvent) -> Void = { _ in }
    var snooze: () -> Void = {}
    var dismiss: () -> Void = {}
    /// Fixed in tests and pictures.
    var nowOverride: Date?

    private let text = EventAlertStrings.current
    private static let rows = 4

    var body: some View {
        ZStack {
            Color.black.opacity(0.62)
            // Ticks on the whole seconds of the first event's countdown.
            TimelineView(.periodic(from: (model.events.first?.start ?? .now).addingTimeInterval(-86400), by: 1)) { context in
                card(at: nowOverride ?? context.date)
            }
        }
        .ignoresSafeArea()
    }

    private func card(at now: Date) -> some View {
        VStack(spacing: 28) {
            if model.events.count == 1, let event = model.events.first {
                single(event, at: now)
            } else {
                list(at: now)
            }
            buttons
        }
        .padding(32)
        .frame(width: 520)
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Color(nsColor: .windowBackgroundColor))
            .shadow(color: .black.opacity(0.35), radius: 40, y: 16))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Color.primary.opacity(0.1)))
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }

    private func single(_ event: TodayEvent, at now: Date) -> some View {
        let countdown = event.countdown(at: now)
        return VStack(spacing: 20) {
            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    Circle().fill(Color(nsColor: event.color)).frame(width: 8, height: 8)
                    Text(event.calendarTitle).lineLimit(1)
                }
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
                Text(event.title)
                    .font(.system(size: 30, weight: .bold))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                Text(Self.details(event))
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
            }
            VStack(spacing: 0) {
                Text(countdown.label)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(countdown.value)
                    .font(.system(size: 60, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func list(at now: Date) -> some View {
        let shown = model.events.prefix(Self.rows)
        // With one call among them, the big button joins it.
        let joinsInRows = EventAlertService.usualJoin(model.events) == nil && shown.contains { $0.meeting != nil }
        return VStack(spacing: 0) {
            ForEach(Array(shown.enumerated()), id: \.element.id) { index, event in
                if index > 0 { Divider() }
                let countdown = event.countdown(at: now)
                HStack(spacing: 12) {
                    RoundedRectangle(cornerRadius: 2).fill(Color(nsColor: event.color)).frame(width: 4, height: 40)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(event.title).font(.system(size: 18, weight: .semibold))
                        Text(Self.details(event)).font(.system(size: 13)).foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 3) {
                        Text(countdown.value).font(.system(size: 18, weight: .semibold, design: .rounded)).monospacedDigit()
                        Text(countdown.label).font(.system(size: 13)).foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                    .fixedSize()
                    if joinsInRows {
                        Button(text.join) { join(event) }
                            .buttonStyle(EventAlertButtonStyle(prominent: true, height: 32))
                            .frame(width: 64)
                            .opacity(event.meeting == nil ? 0 : 1) // Keeps the times in one column.
                            .disabled(event.meeting == nil)
                            .accessibilityHidden(event.meeting == nil)
                    }
                }
                .frame(height: 72)
            }
            if model.events.count > Self.rows {
                Text("\(model.events.count - Self.rows) more").font(.system(size: 13)).foregroundStyle(.secondary)
                    .padding(.top, 8)
            }
        }
    }

    private var buttons: some View {
        let call = EventAlertService.usualJoin(model.events)
        return HStack(spacing: 12) {
            Button(text.snooze, action: snooze).buttonStyle(EventAlertButtonStyle(prominent: false))
            Button(text.dismiss, action: dismiss).buttonStyle(EventAlertButtonStyle(prominent: call == nil))
            if let call {
                Button { join(call) } label: { Label(text.join, systemImage: "video.fill") }
                    .buttonStyle(EventAlertButtonStyle(prominent: true))
            }
        }
    }

    static func details(_ event: TodayEvent) -> String {
        let start = event.start.formatted(date: .omitted, time: .shortened)
        let time = event.isDeadline ? start : start + "–" + event.end.formatted(date: .omitted, time: .shortened)
        // A call's place is its long web address.
        let place = event.meeting.map { $0.service.title } ?? event.location.replacingOccurrences(of: "\n", with: ", ")
        return place.isEmpty ? time : time + " · " + place
    }
}

/// Every button in a row is the same size.
private struct EventAlertButtonStyle: ButtonStyle {
    let prominent: Bool
    var height: CGFloat = 44

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: height > 40 ? 15 : 13, weight: .semibold))
            .lineLimit(1)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .foregroundStyle(prominent ? Color.white : Color.primary)
            .background(RoundedRectangle(cornerRadius: height / 4, style: .continuous)
                .fill(prominent ? Color.accentColor : Color.primary.opacity(0.09)))
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}
