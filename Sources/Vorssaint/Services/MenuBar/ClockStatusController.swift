// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import Combine
import SwiftUI

/// The optional Bento clock in the menu bar (Itsycal/Dato class): a custom
/// format, an optional weather glyph, and a dropdown with the month, the
/// agenda, world clocks and the forecast. Off, it owns no status item and no
/// timer.
final class ClockStatusController: NSObject, ObservableObject {
    static let shared = ClockStatusController()

    private var item: NSStatusItem?
    private var timer: Timer?
    private var popover: NSPopover?
    private var cancellables = Set<AnyCancellable>()
    private var observing = false
    private var lastPattern = ""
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
                if self.isEnabled != (self.item != nil) { self.syncWithPreferences() } else { self.render() }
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
                    self?.render()
                    self?.scheduleTick()
                    WeatherService.shared.refresh()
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
            formatter.locale = .current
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
        if defaults.bool(forKey: DefaultsKey.menuBarClockShowsWeather), let weather = WeatherService.shared.usableSnapshot {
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
        let next = ClockCalendarSupport.nextTick(after: Date(), showsSeconds: ClockCalendarSupport.showsSeconds(pattern))
        let timer = Timer(fire: next, interval: 0, repeats: false) { [weak self] _ in
            self?.render()
            self?.scheduleTick()
        }
        timer.tolerance = ClockCalendarSupport.showsSeconds(pattern) ? 0.05 : 0.3
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    @objc private func clicked(_ sender: NSStatusBarButton) {
        if NSApp.currentEvent?.type == .rightMouseUp {
            let menu = NSMenu()
            menu.addItem(withTitle: "Open Calendar", action: #selector(openCalendar), keyEquivalent: "").target = self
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
        let popover = self.popover ?? makePopover()
        self.popover = popover
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
        WeatherService.shared.refresh()
    }

    private func makePopover() -> NSPopover {
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        let host = NSHostingController(rootView: TodayView(width: 320, context: .dropdown)
            .padding(12)
            .frame(width: 344))
        host.sizingOptions = [.preferredContentSize]
        popover.contentViewController = host
        return popover
    }

    @objc private func openCalendar() { TodayCalendarService.shared.openInCalendar(nil) }

    @objc private func openDateTime() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Date-Time-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func openSettings() {
        SettingsRouter.shared.page = .menuBar
        appDelegate()?.openSettingsWindow()
    }
}
