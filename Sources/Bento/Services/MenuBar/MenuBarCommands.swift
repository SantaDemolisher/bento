// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit

/// Launcher (Command Bar) rows for ws/menubar: reveal and search the menu
/// bar, open any menu bar item by name, Today, and the weather as an answer.
enum MenuBarCommands {
    static func entries() -> [CommandBarEntry] {
        var entries: [CommandBarEntry] = []
        let area = FeatureStrings.menuBar(L10n.shared.language).pageTitle
        let manager = MenuBarManager.shared

        if AppFeature.menuBarManager.isAvailable {
            entries.append(CommandBarEntry(
                id: "menubar.own",
                title: "Tidy My Menu Bar",
                subtitle: area,
                keywords: "menu bar bento icons remove unpin declutter clean narrow",
                icon: .symbol("menubar.rectangle"),
                run: { _ in later {
                    SettingsRouter.shared.request(AppFeature.menuBarManager.settingsDestination)
                    appDelegate()?.openSettingsWindow()
                } }))
            if manager.isRunning {
                entries.append(CommandBarEntry(
                    id: "menubar.toggleHidden",
                    title: manager.state.showsHidden ? "Hide Menu Bar Items" : "Show Hidden Menu Bar Items",
                    subtitle: area,
                    keywords: "menu bar hidden icons chevron reveal bartender ice",
                    icon: .symbol("chevron.compact.left"),
                    isActive: manager.state.showsHidden,
                    run: { _ in later { manager.handle(.chevronClick) } }))
                entries.append(CommandBarEntry(
                    id: "menubar.showAll",
                    title: "Show All Menu Bar Items",
                    subtitle: area,
                    keywords: "menu bar always hidden icons",
                    icon: .symbol("menubar.dock.rectangle"),
                    run: { _ in later { manager.handle(.search) } }))
            }
            // Bento: refine — search works without the dividers too (macOS 27+).
            if manager.isRunning || !MenuBarHidingSupport.isSupported() {
                entries.append(CommandBarEntry(
                    id: "menubar.search",
                    title: "Search Menu Bar Items",
                    subtitle: area,
                    keywords: "menu bar find icon item",
                    icon: .symbol("magnifyingglass"),
                    run: { _ in later { manager.showSearch() } }))
            }
            if !MenuBarHidingSupport.isSupported() {
                entries.append(CommandBarEntry(
                    id: "menubar.allowInMenuBar",
                    title: "Choose Menu Bar Items",
                    subtitle: area,
                    keywords: "menu bar hide icons allow in the menu bar declutter bartender ice",
                    icon: .symbol("menubar.rectangle"),
                    run: { _ in later { NSWorkspace.shared.open(MenuBarHidingSupport.systemMenuBarSettingsURL) } }))
            }
            // Every live item, opened by name ("tailscale" → its menu).
            for item in MenuBarCommandItems.shared.current where !item.isBento {
                entries.append(CommandBarEntry(
                    id: "menubar.item.\(item.key)",
                    title: item.name,
                    subtitle: "Menu bar item" + (item.section == .visible && !item.underNotch ? "" : " · hidden"),
                    keywords: "menu bar extra status item \(item.owner)",
                    icon: item.symbolName.map { .symbol($0) } ?? .symbol("menubar.rectangle"),
                    trouble: MenuBarInventory.accessibilityTrusted ? nil : .needsPermission,
                    countsUsage: true,
                    run: { _ in later { manager.activate(item) } }))
            }
        }

        if AppFeature.menuBarClock.isAvailable {
            entries.append(CommandBarEntry(
                id: "menubar.today",
                title: "Today",
                subtitle: area,
                keywords: "calendar agenda schedule events clock date week number my schedule",
                icon: .symbol("calendar"),
                run: { _ in later { openToday() } }))
            if let weather = WeatherService.shared.usableSnapshot {
                let text = WeatherSupport.temperatureText(weather.current.temperature) + " "
                    + WeatherSupport.description(code: weather.current.weatherCode)
                entries.append(CommandBarEntry(
                    id: "menubar.weather",
                    title: "Weather in \(weather.location.name)",
                    subtitle: area,
                    keywords: "weather forecast temperature rain",
                    icon: .symbol(WeatherSupport.symbolName(code: weather.current.weatherCode, isDay: weather.current.isDay)),
                    answerValue: text,
                    run: { _ in later { openWeather() } }))
            } else {
                // Weather is only requested while it's showing, so there may be
                // nothing recent here. Opening it gets it.
                entries.append(CommandBarEntry(
                    id: "menubar.weather",
                    title: "Weather",
                    subtitle: area,
                    keywords: "weather forecast temperature rain",
                    icon: .symbol("cloud.sun"),
                    run: { _ in later { openWeather() } }))
            }
            // Bento: notes — the weather by itself or joined to the clock.
            let placement = WeatherPlacement.menuBar()
            entries.append(pinEntry(.weather, isPinned: placement == .ownItem, area: area,
                                    keywords: "weather forecast temperature", toAdd: "separate split from clock"))
            if ClockStatusController.shared.isEnabled, placement != .withClock {
                entries.append(CommandBarEntry(
                    id: "menubar.weather.join",
                    title: "Join Weather to Clock",
                    subtitle: area,
                    keywords: "menu bar weather clock combine together one item",
                    icon: .symbol("cloud.sun"),
                    run: { _ in later { WeatherStatusController.shared.place(.withClock) } }))
            }
            entries += EventAlertCommands.entries(area: area) // Bento: event-alerts
        }
        // Bento: notes
        if AppFeature.scratchpad.isAvailable {
            entries.append(pinEntry(.scratchpad, isPinned: MenuBarPins.shared.isPinned(.scratchpad), area: area,
                                    keywords: "notes note pad scratchpad quick thoughts icon"))
        }
        return entries
    }

    /// Bento: notes — adds an item to the menu bar, or removes it.
    /// The words that ask for the one thing it doesn't do now are left out.
    private static func pinEntry(_ pin: MenuBarPin, isPinned: Bool, area: String, keywords: String,
                                 toAdd: String = "") -> CommandBarEntry {
        let title = MenuBarPins.shared.title(pin)
        return CommandBarEntry(
            id: "menubar.pin.\(pin.id)",
            title: isPinned ? "Remove \(title) from Menu Bar" : "Add \(title) to Menu Bar",
            subtitle: area,
            keywords: "menu bar " + keywords + (isPinned ? "" : " pin " + toAdd),
            icon: .symbol(isPinned ? "pin.slash" : "pin"),
            isActive: isPinned,
            run: { _ in later { MenuBarPins.shared.set(pin, pinned: !isPinned) } })
    }

    /// Bento: notes — the weather where it lives: its own item's dropdown,
    /// the clock's when it is joined there, else its tab. Off everywhere, it
    /// opens the settings that turn it on.
    static func openWeather() {
        switch WeatherPlacement.menuBar() {
        case .ownItem: return WeatherStatusController.shared.toggleDropdown()
        case .withClock where WeatherPlacement.clockDropdownShowsForecast():
            return ClockStatusController.shared.togglePopover()
        case .withClock, .off: break
        }
        switch WeatherPlacement.panel() {
        case .ownTab where PanelLayout.isVisibleInPanel(.weather): appDelegate()?.openPanel(focusing: .weather)
        case .withToday where PanelLayout.isVisibleInPanel(.today): appDelegate()?.openPanel(focusing: .today)
        default:
            SettingsRouter.shared.request(PanelSectionID.weather.settingsDestination)
            appDelegate()?.openSettingsWindow()
        }
    }

    /// The clock's dropdown when the clock is shown, else the panel's Today tab.
    static func openToday() {
        if ClockStatusController.shared.isEnabled {
            ClockStatusController.shared.togglePopover()
        } else if PanelLayout.isVisibleInPanel(.today) {
            appDelegate()?.openPanel(focusing: .today)
        }
    }

    private static func later(_ work: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }
}
