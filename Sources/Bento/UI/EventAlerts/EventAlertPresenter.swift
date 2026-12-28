// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import SwiftUI

final class EventAlertModel: ObservableObject {
    @Published var events: [TodayEvent] = []
}

/// One panel on every display, all with the same card. Watches the displays
/// only while an alert is up.
final class EventAlertPresenter {
    static let shared = EventAlertPresenter()

    private let model = EventAlertModel()
    private var panels: [EventAlertPanel] = []
    private var screenObserver: NSObjectProtocol?
    private var takingKeys: DispatchWorkItem?
    private var changedAt: TimeInterval = 0

    /// How long keys are ignored, and how long the keyboard must be quiet
    /// before the card takes them from the app someone is typing in.
    static let keyDelay: TimeInterval = 1

    /// How much longer to leave the keyboard alone; zero once the card may have it.
    static func keyWait(shownFor: TimeInterval, sinceLastKey: TimeInterval) -> TimeInterval {
        max(0, keyDelay - min(shownFor, sinceLastKey))
    }

    func show(_ events: [TodayEvent]) {
        guard !events.isEmpty else { return hide() }
        // A key pressed for the card as it was must not answer the one it became.
        if !Set(events.map(\.id)).isSubset(of: model.events.map(\.id)) {
            changedAt = ProcessInfo.processInfo.systemUptime
            NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
                .announcement: events.map(\.title).joined(separator: ", "),
                .priority: NSAccessibilityPriorityLevel.high.rawValue])
        }
        if model.events != events { model.events = events }
        if screenObserver == nil {
            screenObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in
                EventAlertService.shared.displaysChanged()
            }
        }
        // With no display for a moment, as when a lid closes, there is nothing
        // to cover; the next change of displays brings the card back.
        let (kept, missing) = Self.match(panels.map(\.frame), to: NSScreen.screens.map(\.frame))
        for (index, panel) in panels.enumerated() where !kept.contains(index) { panel.orderOut(nil) }
        panels = kept.map { panels[$0] } + missing.map { EventAlertPanel(frame: $0, model: model, onKey: answer) }
        for panel in panels where !panel.isVisible { panel.appear() }
        if !panels.contains(where: \.isKeyWindow) { takeKeysWhenQuiet() }
    }

    /// Which panels stay, and the displays that still need one.
    static func match(_ panels: [NSRect], to screens: [NSRect]) -> (kept: [Int], missing: [NSRect]) {
        var kept: [Int] = []
        var missing: [NSRect] = []
        for screen in screens {
            if let index = panels.indices.first(where: { panels[$0] == screen && !kept.contains($0) }) {
                kept.append(index)
            } else {
                missing.append(screen)
            }
        }
        return (kept, missing)
    }

    private func hide() {
        takingKeys?.cancel()
        takingKeys = nil
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        screenObserver = nil
        panels.forEach { $0.orderOut(nil) }
        panels = []
        model.events = []
    }

    /// Typing goes on in the app underneath until it pauses.
    private func takeKeysWhenQuiet() {
        takingKeys?.cancel()
        let wait = Self.keyWait(shownFor: ProcessInfo.processInfo.systemUptime - changedAt,
                                sinceLastKey: CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown))
        guard wait > 0 else {
            let mouse = NSEvent.mouseLocation
            (panels.first { NSMouseInRect(mouse, $0.frame, false) } ?? panels.first)?.makeKey()
            return
        }
        let work = DispatchWorkItem { [weak self] in self?.takeKeysWhenQuiet() }
        takingKeys = work
        DispatchQueue.main.asyncAfter(deadline: .now() + wait + 0.01, execute: work)
    }

    private func answer(_ key: EventAlertPanel.Key) {
        guard ProcessInfo.processInfo.systemUptime - changedAt >= Self.keyDelay else { return }
        if key == .confirm, let call = EventAlertService.usualJoin(model.events) {
            EventAlertService.shared.join(call)
        } else {
            EventAlertService.shared.dismiss()
        }
    }
}

final class EventAlertPanel: OverlayPanel {
    enum Key { case confirm, cancel }

    private final class Host: NSHostingView<EventAlertView> {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    private let onKey: (Key) -> Void

    init(frame: NSRect, model: EventAlertModel, onKey: @escaping (Key) -> Void) {
        self.onKey = onKey
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        // Above the menu bar and full-screen apps.
        level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()))
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let service = EventAlertService.shared
        let host = Host(rootView: EventAlertView(model: model, join: service.join, snooze: service.snooze,
                                                 dismiss: service.dismiss))
        host.sizingOptions = []
        contentView = host
        setFrame(frame, display: false)
    }

    override var canBecomeKey: Bool { true }

    func appear() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return orderFrontRegardless() }
        alphaValue = 0
        orderFrontRegardless()
        NSAnimationContext.runAnimationGroup {
            $0.duration = 0.25
            animator().alphaValue = 1
        }
    }

    static func key(for code: UInt16) -> Key? {
        switch code {
        case 53: return .cancel
        case 36, 76: return .confirm
        default: return nil
        }
    }

    override func sendEvent(_ event: NSEvent) {
        guard event.type == .keyDown else { return super.sendEvent(event) }
        if let key = Self.key(for: event.keyCode) {
            if !event.isARepeat { onKey(key) }
        } else if event.keyCode == 48 || event.keyCode == 49 {
            super.sendEvent(event) // Tab and Space move between the buttons and press them.
        }
    }
}
