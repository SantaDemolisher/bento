// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import Combine
import SwiftUI

/// The optional Bento clock in the menu bar (Itsycal/Dato class): a custom
/// format, and a dropdown with the month, the agenda and world clocks. The
/// weather can join it; otherwise it has an item of its own
/// (`WeatherStatusController`). Off, it owns no status item and no timer.
final class ClockStatusController: NSObject, ObservableObject, NSPopoverDelegate {
    static let shared = ClockStatusController()

    private var item: NSStatusItem?
    private var timer: Timer?
    private var popover: NSPopover?
    private var cancellables = Set<AnyCancellable>()
    private var observing = false
    private var lastPattern = ""
    private var scheduledShowsSeconds = false
    private let formatter = DateFormatter()

    private override init() {
        super.init()
    }

    private var defaults: UserDefaults { .standard }

    var isEnabled: Bool {
        AppFeature.menuBarClock.isAvailable && defaults.bool(forKey: DefaultsKey.menuBarClockEnabled)
    }

    func syncWithPreferences() {
        observeOnce()
        if isEnabled {
            install()
            render()
            scheduleTick()
        } else {
            timer?.invalidate()
            timer = nil
            popover?.close()
            if let item { NSStatusBar.system.removeStatusItem(item) }
            item = nil
        }
        WeatherService.shared.syncWithPreferences()
    }

    private func observeOnce() {
        guard !observing else { return }
        observing = true
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .debounce(for: .milliseconds(200), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                if self.isEnabled != (self.item != nil) {
                    self.syncWithPreferences()
                } else {
                    self.render()
                    if self.item != nil, self.scheduledShowsSeconds != ClockCalendarSupport.showsSeconds(self.lastPattern) {
                        self.scheduleTick()
                    }
                }
            }
            .store(in: &cancellables)
        WeatherService.shared.$snapshot
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.render() }
            .store(in: &cancellables)
        for name in [NSWorkspace.didWakeNotification, NSNotification.Name.NSSystemClockDidChange,
                     NSNotification.Name.NSSystemTimeZoneDidChange] {
            let center = name == NSWorkspace.didWakeNotification ? NSWorkspace.shared.notificationCenter : .default
            center.publisher(for: name)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in
                    self?.lastPattern = ""
                    self?.render()
                    self?.scheduleTick()
                }
                .store(in: &cancellables)
        }
    }

    private func install() {
        guard item == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = MenuBarInventory.clockName
        item.behavior = []
        if let button = item.button {
            button.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
            button.imagePosition = .imageLeading
            button.target = self
            button.action = #selector(clicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        self.item = item
    }

    func text(for date: Date = Date()) -> String {
        let pattern = ClockCalendarSupport.sanitizedPattern(defaults.string(forKey: DefaultsKey.menuBarClockFormat))
        if pattern != lastPattern {
            formatter.locale = .autoupdatingCurrent
            formatter.timeZone = .autoupdatingCurrent
            formatter.dateFormat = pattern
            lastPattern = pattern
        }
        return formatter.string(from: date)
    }

    private func render() {
        guard let button = item?.button else { return }
        let title = text()
        if button.title != title { button.title = title }
        var image: NSImage?
        var tooltip = DateFormatter.localizedString(from: Date(), dateStyle: .full, timeStyle: .short)
        if WeatherPlacement.menuBar(in: defaults) == .withClock, let weather = WeatherService.shared.usableSnapshot {
            let symbol = WeatherSupport.symbolName(code: weather.current.weatherCode, isDay: weather.current.isDay)
            image = NSImage(systemSymbolName: symbol, accessibilityDescription: WeatherSupport.description(code: weather.current.weatherCode))?
                .withSymbolConfiguration(.init(pointSize: 12, weight: .regular))
            image?.isTemplate = true
            button.title = WeatherSupport.temperatureText(weather.current.temperature) + "  " + title
            tooltip += "\n" + WeatherSupport.description(code: weather.current.weatherCode) + ", "
                + WeatherSupport.temperatureText(weather.current.temperature) + " in " + weather.location.name
        }
        button.image = image
        button.toolTip = tooltip
    }

    private func scheduleTick() {
        timer?.invalidate()
        guard item != nil else { return }
        let pattern = ClockCalendarSupport.sanitizedPattern(defaults.string(forKey: DefaultsKey.menuBarClockFormat))
        scheduledShowsSeconds = ClockCalendarSupport.showsSeconds(pattern)
        let next = ClockCalendarSupport.nextTick(after: Date(), showsSeconds: scheduledShowsSeconds)
        let timer = Timer(fire: next, interval: 0, repeats: false) { [weak self] _ in
            self?.render()
            self?.scheduleTick()
        }
        timer.tolerance = scheduledShowsSeconds ? 0.05 : 0.3
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    @objc private func clicked(_ sender: NSStatusBarButton) {
        if NSApp.currentEvent?.type == .rightMouseUp {
            let menu = NSMenu()
            menu.addItem(withTitle: "Open Calendar", action: #selector(openCalendar), keyEquivalent: "").target = self
            // Bento: notes — joined, the two still come apart from here.
            if WeatherPlacement.menuBar(in: defaults) == .withClock {
                menu.addItem(withTitle: "Separate Weather from Clock", action: #selector(separateWeather), keyEquivalent: "").target = self
                menu.addItem(.separator())
            }
            menu.addItem(withTitle: "Date & Time Settings…", action: #selector(openDateTime), keyEquivalent: "").target = self
            menu.addItem(withTitle: "Clock Settings…", action: #selector(openSettings), keyEquivalent: "").target = self
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
            return
        }
        togglePopover(from: sender)
    }

    func togglePopover(from button: NSStatusBarButton? = nil) {
        if let popover, popover.isShown {
            popover.performClose(nil)
            return
        }
        guard let anchor = button ?? item?.button else { return }
        let screenHeight = BentoSurfacePresenter.presentationScreen(for: anchor)?.visibleFrame.height ?? 900
        let popover = makePopover(maximumHeight: max(1, screenHeight - 36))
        self.popover = popover
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
    }

    func popoverDidClose(_ notification: Notification) {
        guard let closed = notification.object as? NSPopover, closed === popover else { return }
        closed.contentViewController = nil
        popover = nil
    }

    private func makePopover(maximumHeight: CGFloat) -> NSPopover {
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        let host = NSHostingController(rootView: ClockDropdownContent(maximumHeight: maximumHeight))
        host.sizingOptions = [.preferredContentSize]
        popover.contentViewController = host
        return popover
    }

    private struct ClockDropdownContent: View {
        let maximumHeight: CGFloat
        @State private var height: CGFloat?

        var body: some View {
            ScrollView {
                TodayView(width: 320, context: .dropdown)
                    .padding(12)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            }
            .frame(width: 344, height: min(height ?? maximumHeight, maximumHeight))
        }
    }

    @objc private func separateWeather() { WeatherStatusController.shared.place(.ownItem) }

    @objc private func openCalendar() { TodayCalendarService.shared.openInCalendar(nil) }

    @objc private func openDateTime() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Date-Time-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func openSettings() {
        // Bento: settingslinks — "Clock Settings…" lands on the clock section.
        SettingsRouter.shared.request(FeatureSettingsDestination(.menuBar, sectionAnchor: .menuBarClock))
        appDelegate()?.openSettingsWindow()
    }
}
