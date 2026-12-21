// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import Combine
import SwiftUI

/// The weather's own menu bar item, apart from the clock: the conditions and
/// the temperature, with the forecast in its dropdown. It has its own place
/// in the bar, so ⌘-dragging it never moves the clock. Off, it owns no item;
/// `WeatherService` refreshes only while something shows the weather.
final class WeatherStatusController: NSObject {
    static let shared = WeatherStatusController()

    private var item: NSStatusItem?
    private var cancellables = Set<AnyCancellable>()
    private var observing = false
    private lazy var dropdown: BentoSurfacePresenter = {
        let surface = BentoSurfacePresenter(id: "weather", title: "Weather",
                                            dropdownSize: CGSize(width: WeatherView.dropdownWidth, height: 0),
                                            windowSize: CGSize(width: WeatherView.dropdownWidth, height: 460))
        surface.providesOwnHeader = true
        surface.settingsDestination = PanelSectionID.weather.settingsDestination
        return surface
    }()

    private override init() { super.init() }

    var isEnabled: Bool {
        AppFeature.menuBarClock.isAvailable && WeatherPlacement.menuBar() == .ownItem
    }

    func syncWithPreferences() {
        observeOnce()
        if isEnabled {
            install()
            render()
        } else if let item {
            dropdown.close()
            NSStatusBar.system.removeStatusItem(item)
            self.item = nil
        }
        WeatherService.shared.syncIfDemandChanged()
    }

    /// Moves the weather between its own item and the clock, or out of the bar.
    func place(_ placement: WeatherPlacement.MenuBar) {
        WeatherPlacement.setMenuBar(placement)
        syncWithPreferences()
        ClockStatusController.shared.syncWithPreferences()
    }

    private func observeOnce() {
        guard !observing else { return }
        observing = true
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .debounce(for: .milliseconds(200), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.syncWithPreferences() }
            .store(in: &cancellables)
        WeatherService.shared.$snapshot
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.render() }
            .store(in: &cancellables)
        for name in [NSWorkspace.didWakeNotification, NSNotification.Name.NSSystemTimeZoneDidChange] {
            let center = name == NSWorkspace.didWakeNotification ? NSWorkspace.shared.notificationCenter : .default
            center.publisher(for: name)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in
                    self?.render()
                    WeatherService.shared.refresh()
                }
                .store(in: &cancellables)
        }
    }

    private func install() {
        guard item == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = MenuBarInventory.weatherName
        // Removed from its menu, the panel or Settings, never dragged off, so
        // the saved choice and the bar can't disagree.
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

    private func render() {
        guard let button = item?.button else { return }
        let weather = WeatherService.shared.usableSnapshot
        let conditions = weather.map { WeatherSupport.description(code: $0.current.weatherCode) } ?? "Weather"
        let symbol = weather.map { WeatherSupport.symbolName(code: $0.current.weatherCode, isDay: $0.current.isDay) } ?? "cloud.sun"
        let title = weather.map { WeatherSupport.temperatureText($0.current.temperature) } ?? "–°"
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: conditions)?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .regular))
        image?.isTemplate = true
        button.image = image
        if button.title != title { button.title = title }
        button.toolTip = weather.map { "\(conditions), \(title) in \($0.location.name)" } ?? conditions
        button.setAccessibilityLabel(button.toolTip)
    }

    @objc private func clicked(_ sender: NSStatusBarButton) {
        if NSApp.currentEvent?.type == .rightMouseUp { return showMenu(from: sender) }
        toggleDropdown()
    }

    func toggleDropdown() {
        guard let button = item?.button else { return }
        dropdown.toggle(anchor: button) { WeatherView(width: WeatherView.dropdownWidth - 24, context: .dropdown).padding(12) }
    }

    private func showMenu(from button: NSStatusBarButton) {
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector) {
            menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
        }
        add("Refresh Weather", #selector(refresh))
        add("Weather Settings…", #selector(openSettings))
        menu.addItem(.separator())
        if ClockStatusController.shared.isEnabled { add("Join Weather to Clock", #selector(joinClock)) }
        add("Remove from Menu Bar", #selector(remove))
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
    }

    @objc private func refresh() { WeatherService.shared.refresh(force: true) }
    @objc private func joinClock() { place(.withClock) }
    @objc private func remove() { place(.off) }

    @objc private func openSettings() {
        SettingsRouter.shared.request(PanelSectionID.weather.settingsDestination)
        appDelegate()?.openSettingsWindow()
    }
}
