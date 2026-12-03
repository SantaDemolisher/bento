// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

/// The closed island while an agent works: its mark on one side of the
/// camera, one reading the person chose on the other. The wings are as wide
/// as the reading, and both sit at the ends, where the island shows.
struct NotchAgentStrip: View {
    @ObservedObject var service: NotchService
    /// Where the island draws it: its own strip as of the last update, or
    /// another display's when the island shows on every display.
    var displayGeometry: NotchGeometry? = nil
    @ObservedObject private var usage = AgentUsageService.shared
    // Bento: agent-sessions
    @ObservedObject private var sessions = AgentSessionCenter.shared
    @ObservedObject private var l10n = L10n.shared
    @AppStorage(DefaultsKey.notchAgentsReadout) private var readout = NotchAgentReadout.elapsed.rawValue
    @AppStorage(DefaultsKey.notchAgentsLimitDisplay) private var display = NotchAgentLimitDisplay.remaining.rawValue
    @AppStorage(DefaultsKey.notchAgentsLimitFocus) private var focus = NotchAgentLimitFocus.mostUsed.rawValue

    private func working(_ live: [AgentLiveSession]) -> [AgentMarkSource] {
        // The session list leaves out subagents and delegated children, and
        // knows the app each session runs in.
        if !sessions.strip.marks.isEmpty { return sessions.strip.marks }
        return AgentProvider.allCases.filter { provider in live.contains { $0.provider == provider } }
            .map { AgentMarkSource(provider: $0) }
    }

    var body: some View {
        // The last agent stopping empties the list before the strip has left.
        NotchStripHold(usage.snapshot.live, shows: !usage.snapshot.live.isEmpty || !sessions.strip.isEmpty) {
            strip(live: $0)
        }
    }

    @ViewBuilder private func strip(live: [AgentLiveSession]) -> some View {
        // Resolve layout once per presentation update. The timeline captures
        // these values, so ticking the clock never remeasures the island or
        // walks the preferences for every font, inset and frame.
        let geometry = displayGeometry ?? service.compactActivityGeometry
        let working = working(live)
        let tint = working.first?.provider.tint ?? .white
        let iconSize = NotchTimerSupport.stripAgentMarkSize(height: geometry.compactActivityContentHeight, working: working.count)
        let textSize = NotchAgentSupport.stripTextSize(height: geometry.compactActivityContentHeight)
        let iconInset = !geometry.compactActivityUsesFooter
            ? geometry.compactActivityEdgeInset(boxHeight: iconSize + 4, radius: (iconSize + 4) / 2) : 0
        let textInset = !geometry.compactActivityUsesFooter
            ? geometry.compactActivityEdgeInset(boxHeight: textSize * 0.72, radius: 0) : 0
        HStack(spacing: 0) {
            Button { service.openActivity(.agents) } label: {
                HStack(spacing: 1) {
                    if geometry.compactActivityWingWidth >= 28 {
                        // More sessions than marks: say how many, beside them.
                        let counted = sessions.strip.sessions > max(1, working.count)
                        HStack(spacing: 3) {
                            NotchAgentGlyphRow(marks: working, height: geometry.compactActivityContentHeight,
                                              availableWidth: geometry.compactActivityWingWidth - iconInset
                                                - (counted ? NotchAgentSessionCount.width : 0))
                            if counted { NotchAgentSessionCount(count: sessions.strip.sessions) }
                        }
                    }
                }
                .padding(.leading, iconInset)
                .frame(width: geometry.compactActivityWingWidth, height: geometry.compactActivityContentHeight,
                       alignment: .leading)
                .contentShape(Rectangle())
            }
            Color.clear.frame(width: geometry.compactActivityCameraGap)
            Button { service.openActivity(.agents) } label: {
                Group {
                    if sessions.strip.needsYou > 0 {
                        NotchAgentNeedsYouBadge(count: sessions.strip.needsYou, height: textSize)
                    } else if geometry.compactActivityWingWidth >= 42 {
                        NotchAgentReadoutTimeline(readout: NotchAgentReadout(rawValue: readout) ?? .elapsed) { date in
                            let text = reading(at: date, live: live)
                            Text(text)
                                .font(.system(size: textSize, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(tint)
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                                // A reading that gains a digit, like an hour
                                // passing, needs wider wings; the service
                                // measures the same reading.
                                .onChange(of: NotchAgentSupport.readingShape(text)) { _, _ in
                                    DispatchQueue.main.async { service.refreshPresentation() }
                                }
                        }
                    }
                }
                .padding(.trailing, textInset)
                .frame(width: geometry.compactActivityWingWidth, height: geometry.compactActivityContentHeight,
                       alignment: .trailing)
                .contentShape(Rectangle())
            }
        }
        .frame(height: geometry.compactActivityContentHeight)
        .padding(.horizontal, geometry.compactActivityHorizontalPadding)
        .padding(.top, geometry.compactActivityTopPadding)
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(working.map(\.displayName).joined(separator: ", "))
        .accessibilityValue(sessions.strip.needsYou > 0
            ? AgentSessionStrings.language(l10n.language).needsYou + " \(sessions.strip.needsYou)"
            : reading(at: Date(), live: live))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { service.openActivity(.agents) }
        .accessibilityHint(FeatureStrings.notch(l10n.language).open)
    }

    private func reading(at now: Date, live: [AgentLiveSession]) -> String {
        var snapshot = usage.snapshot
        snapshot.live = live
        return NotchAgentSupport.stripReading(snapshot, readout: NotchAgentReadout(rawValue: readout) ?? .elapsed,
                                              display: NotchAgentLimitDisplay(rawValue: display) ?? .remaining,
                                              focus: NotchAgentLimitFocus(rawValue: focus) ?? .mostUsed, now: now,
                                              sessionsSince: sessions.strip.earliest)
    }
}

// Bento: agent-sessions
/// How many sessions run, on the corner of the agents' marks.
struct NotchAgentSessionCount: View {
    let count: Int
    /// The room the count takes beside the marks, spacing included.
    static let width: CGFloat = 16

    var body: some View {
        Text("\(count)")
            .font(.system(size: 9, weight: .semibold).monospacedDigit())
            .foregroundStyle(.white.opacity(0.85))
            .padding(.horizontal, 3.5)
            .frame(minWidth: 13, minHeight: 13)
            .background(.white.opacity(0.16), in: Capsule(style: .continuous))
            .accessibilityHidden(true)
    }
}

/// The closed island's sign that sessions wait on the person, in place of
/// the reading until they are answered.
struct NotchAgentNeedsYouBadge: View {
    let count: Int
    let height: CGFloat

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "hand.raised.fill")
                .font(.system(size: max(8, height * 0.62), weight: .semibold))
            Text("\(count)")
                .font(.system(size: max(9, height * 0.72), weight: .bold).monospacedDigit())
        }
        .foregroundStyle(.black)
        .padding(.horizontal, 6)
        .frame(height: max(14, height + 2))
        .background(Color.orange, in: Capsule(style: .continuous))
        .accessibilityHidden(true)
    }
}

struct NotchAgentGlyphRow: View {
    let marks: [AgentMarkSource]
    let height: CGFloat
    let availableWidth: CGFloat

    init(marks: [AgentMarkSource], height: CGFloat, availableWidth: CGFloat) {
        self.marks = marks
        self.height = height
        self.availableWidth = availableWidth
    }

    init(providers: [AgentProvider], height: CGFloat, availableWidth: CGFloat) {
        self.init(marks: providers.map { AgentMarkSource(provider: $0) }, height: height, availableWidth: availableWidth)
    }

    var body: some View {
        let side = NotchTimerSupport.stripAgentMarkSize(height: height, working: marks.count, availableWidth: availableWidth)
        if side < 8, marks.count > 1, let first = marks.first {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 2) {
                    NotchAgentGlyph(source: first, size: 11)
                    Text("+\(marks.count - 1)")
                }
                Text("×\(marks.count)")
            }
            .font(.system(size: 10, weight: .semibold).monospacedDigit())
            .foregroundStyle(.white)
            .frame(width: max(0, availableWidth), alignment: .leading)
        } else {
            HStack(spacing: 1) {
                ForEach(marks) { NotchAgentGlyph(source: $0, size: side) }
            }
        }
    }
}

/// Keep the original one-second cadence for time-dependent readings, but
/// install no clock at all for values updated by the observed usage snapshot.
struct NotchAgentReadoutTimeline<Content: View>: View {
    let readout: NotchAgentReadout
    @ViewBuilder var content: (Date) -> Content

    var body: some View {
        if readout.advancesWithClock {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                content(context.date)
            }
        } else {
            content(.now)
        }
    }
}

/// The resting island's wings: the chosen allowance, by default the one
/// closest to running out, as a ring and a number, or today's API value when
/// no allowance is known.
struct NotchAgentRestingWing: View {
    let leading: Bool
    @ObservedObject private var usage = AgentUsageService.shared
    @AppStorage(DefaultsKey.notchAgentsLimitDisplay) private var display = NotchAgentLimitDisplay.remaining.rawValue
    @AppStorage(DefaultsKey.notchAgentsLimitFocus) private var focus = NotchAgentLimitFocus.mostUsed.rawValue

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            content(now: context.date)
        }
    }

    @ViewBuilder private func content(now: Date) -> some View {
        let snapshot = usage.snapshot
        let limit = NotchAgentSupport.restingLimit(snapshot, focus: NotchAgentLimitFocus(rawValue: focus) ?? .mostUsed, now: now)
        let used = display == NotchAgentLimitDisplay.used.rawValue
        if let limit {
            let tint = agentLimitTint(limit.provider, usedFraction: limit.window.usedFraction)
            if leading {
                NotchAgentRing(value: used ? limit.window.usedFraction : limit.window.remainingFraction,
                               tint: tint, lineWidth: 2)
                    .frame(width: 11, height: 11)
            } else {
                Text(AgentFormat.percent(used ? limit.window.usedFraction : limit.window.remainingFraction))
                    .font(.system(size: 9, weight: .medium))
                    .monospacedDigit()
                    .lineLimit(1)
            }
        } else if let provider = AgentProvider.allCases.first(where: snapshot.seen.contains) {
            if leading {
                NotchAgentMark(provider: provider, size: 10)
            } else {
                Text(AgentFormat.cost(snapshot, for: .today))
                    .font(.system(size: 9, weight: .medium))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
        }
    }
}
