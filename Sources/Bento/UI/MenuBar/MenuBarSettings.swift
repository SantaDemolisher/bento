// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import SwiftUI

/// Settings › Menu Bar: hiding and arranging items, the clock, Today and
/// weather.
struct MenuBarSettings: View {
    @ObservedObject private var manager = MenuBarManager.shared
    @ObservedObject private var weather = WeatherService.shared
    @ObservedObject private var calendarService = TodayCalendarService.shared
    @ObservedObject private var features = FeatureRuntime.shared

    @AppStorage(DefaultsKey.menuBarManagerEnabled) private var managerEnabled = false
    @AppStorage(DefaultsKey.menuBarRevealOnHover) private var revealOnHover = false
    @AppStorage(DefaultsKey.menuBarRevealOnScroll) private var revealOnScroll = true
    @AppStorage(DefaultsKey.menuBarRevealOnEmptyClick) private var revealOnClick = true
    @AppStorage(DefaultsKey.menuBarAutoRehideSeconds) private var rehideSeconds = 10
    @AppStorage(DefaultsKey.menuBarNotchStrategy) private var notchStrategy = MenuBarNotchStrategy.automatic.rawValue
    @AppStorage(DefaultsKey.menuBarShowDividers) private var showDividers = true
    @AppStorage(DefaultsKey.menuBarRevealShortcutEnabled) private var shortcutEnabled = false

    @AppStorage(DefaultsKey.menuBarClockEnabled) private var clockEnabled = false
    @AppStorage(DefaultsKey.menuBarClockFormat) private var clockFormat = ClockCalendarSupport.defaultPattern
    // Bento: notes — `WeatherPlacement` turns these into one choice each.
    @AppStorage(DefaultsKey.menuBarClockShowsWeather) private var clockShowsWeather = false
    @AppStorage(DefaultsKey.menuBarWeatherEnabled) private var weatherItem = false
    @AppStorage(DefaultsKey.panelShowWeather) private var weatherTab = true
    @AppStorage(DefaultsKey.panelTodayShowsWeather) private var weatherJoinsToday = false
    @AppStorage(DefaultsKey.todayShowsWeekNumbers) private var showWeekNumbers = true
    @AppStorage(DefaultsKey.todayISOWeekNumbers) private var isoWeeks = true
    @AppStorage(DefaultsKey.todayWorldClocks) private var worldClocksRaw = ""
    @AppStorage(DefaultsKey.todayShowsWeather) private var showsWeather = true
    @AppStorage(DefaultsKey.weatherUnit) private var weatherUnit = "auto"
    @AppStorage(DefaultsKey.weatherUsesCurrentLocation) private var usesCurrentLocation = false

    @State private var zoneQuery = ""
    @State private var cityQuery = ""
    @State private var pendingLayout: (String, [String: Double])?
    @State private var spacingChoice: MenuBarItemSpacing = MenuBarInventory.currentSpacing() ?? .system
    @State private var confirmSpacing = false

    var body: some View {
        Form {
            MenuBarOwnItemsSection(items: manager.items)
            if AppFeature.menuBarManager.isAvailable {
                if MenuBarHidingSupport.isSupported() {
                    hidingSection
                    if managerEnabled { itemsSection }
                } else {
                    nativeHidingSection // Bento: refine
                }
                spacingSection
                appleItemsSection
            }
            if AppFeature.menuBarClock.isAvailable {
                // Bento: settingslinks — landing targets for the clock and Today.
                clockSection.settingsFormSectionAnchor(.menuBarClock)
                todaySection.settingsFormSectionAnchor(.menuBarToday)
                weatherSection.settingsFormSectionAnchor(.menuBarWeather)
                EventAlertSettings() // Bento: event-alerts
            }
        }
        .formStyle(.grouped)
        .onAppear {
            manager.refreshItems()
            calendarService.refreshAccess()
        }
        .alert("Rewrite the menu bar layout?", isPresented: Binding(get: { pendingLayout != nil },
                                                                     set: { if !$0 { pendingLayout = nil } })) {
            Button("Copy Commands") {
                if let pendingLayout {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(MenuBarInventory.layoutCommands(positions: pendingLayout.1), forType: .string)
                }
            }
            Button("Rewrite and Restart Menu Bar") {
                if let pendingLayout { MenuBarInventory.applyLayout(positions: pendingLayout.1) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { manager.refreshItems() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Without Accessibility, Bento moves “\(pendingLayout?.0 ?? "")” by rewriting the positions macOS keeps for every menu bar item, then restarts the menu bar (about a second; nothing quits). Allow Accessibility to drag items instead.")
        }
    }

    // MARK: Hiding

    private var hidingSection: some View {
        Section {
            Toggle(isOn: $managerEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Hide menu bar items")
                    Text("Adds a ‹ chevron next to the Bento icon. ⌘-drag icons to the left of the │ divider to hide them, past the dashed ┊ divider to always hide them. ⌥-click the chevron to show everything.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .onChange(of: managerEnabled) { _, _ in manager.syncWithPreferences() }

            Group {
                Toggle("Show hidden items when the pointer rests on the menu bar", isOn: $revealOnHover)
                Toggle("Show or hide them by scrolling on the menu bar", isOn: $revealOnScroll)
                Toggle(isOn: $revealOnClick) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Show them by clicking an empty part of the menu bar")
                        if !MenuBarInventory.accessibilityTrusted {
                            Text("Works on the space the folded divider covers; Accessibility extends it to the whole bar.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                Picker("Hide again", selection: $rehideSeconds) {
                    ForEach(MenuBarRevealPolicy.rehideChoices, id: \.self) { seconds in
                        Text(seconds == 0 ? "Never" : seconds < 60 ? "After \(seconds) seconds" : "After 1 minute").tag(seconds)
                    }
                }
                Picker("On a display with a notch", selection: $notchStrategy) {
                    Text("Use the Bento Bar when items would hide under the notch")
                        .tag(MenuBarNotchStrategy.automatic.rawValue)
                    Text("Always show hidden items in the Bento Bar").tag(MenuBarNotchStrategy.bentoBar.rawValue)
                    Text("Always expand in the menu bar").tag(MenuBarNotchStrategy.inline.rawValue)
                }
                Toggle("Show the dividers while items are shown", isOn: $showDividers)
                Toggle("Keyboard shortcut to show and hide items", isOn: $shortcutEnabled)
                if shortcutEnabled {
                    ShortcutPreferenceRow(role: .menuBarReveal, isEnabled: shortcutEnabled) {
                        manager.syncWithPreferences()
                    }
                }
                HStack {
                    Text("Search every menu bar item")
                    Spacer()
                    Button("Search…") { manager.showSearch() }
                        .disabled(!manager.isRunning)
                }
            }
            .disabled(!managerEnabled)
        } header: {
            Text("Hidden items")
        }
    }

    // macOS 27 no longer lets a status item push others off the bar.
    private var nativeHidingSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Label("Hiding with Bento's dividers isn't supported on this version of macOS",
                      systemImage: "info.circle")
                    .font(.body.weight(.medium))
                Text("macOS now arranges the menu bar itself and no longer lets an item push others out of sight. Choose which apps appear in System Settings › Menu Bar › Allow in the Menu Bar. Every item stays reachable from Bento's search and the launcher.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Text("Choose items in the menu bar")
                Spacer()
                Button("Open Menu Bar Settings…") {
                    NSWorkspace.shared.open(MenuBarHidingSupport.systemMenuBarSettingsURL)
                }
            }
            HStack {
                Text("Search every menu bar item")
                Spacer()
                Button("Search…") { manager.showSearch() }
            }
        } header: {
            Text("Hidden items")
        }
    }

    // MARK: Items

    private var itemsSection: some View {
        Section {
            if let problem = manager.layoutProblem {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(problem.message)
                        .font(.callout)
                    Spacer()
                    Button("Place Next to Bento") {
                        pendingLayout = ("the chevron and dividers", MenuBarManager.repairPositions())
                    }
                }
            }
            accessibilityRow
            let groups: [(String, [MenuBarItemInfo])] = [
                ("Visible", manager.items.filter { $0.section == .visible && !$0.underNotch }),
                ("Under the notch (unreachable)", manager.items.filter { $0.underNotch }),
                ("Hidden", manager.items.filter { $0.section == .hidden }),
                ("Always hidden", manager.items.filter { $0.section == .alwaysHidden }),
            ]
            if manager.items.isEmpty {
                Text("Bento could not read the menu bar layout yet. It appears after the first rearrangement.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            ForEach(groups.filter { !$0.1.isEmpty }, id: \.0) { title, items in
                VStack(alignment: .leading, spacing: 4) {
                    Text(title.uppercased())
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(title.hasPrefix("Under") ? Color.orange : Color.secondary)
                    ForEach(items) { item in itemRow(item) }
                }
            }
            HStack {
                Spacer()
                Button("Refresh") { manager.refreshItems() }
                    .controlSize(.small)
            }
        } header: {
            Text("Items, right to left")
        } footer: {
            Text("Read from the layout macOS keeps (com.apple.MenuBarAgent on macOS 27). Items of apps that are not running are left out.")
        }
    }

    @ViewBuilder
    private var accessibilityRow: some View {
        if !MenuBarInventory.accessibilityTrusted {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "hand.raised.fill")
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Accessibility lets Bento open items from the search and the Bento Bar, and move them for you.")
                        .font(.callout)
                    Text("Hiding works without it: ⌘-drag icons across the dividers yourself.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Allow…") {
                    Permissions.shared.requestAccessibility()
                    Permissions.shared.openAccessibilitySettings()
                }
            }
        }
    }

    private func itemRow(_ item: MenuBarItemInfo) -> some View {
        HStack(spacing: 8) {
            BentoBarIcon(item: item, size: 16)
                .frame(width: 20)
            Text(item.name)
                .lineLimit(1)
            if item.isBento {
                Text("Bento").font(.caption2).foregroundStyle(.secondary)
            }
            Spacer()
            Menu {
                ForEach(MenuBarLayoutSupport.Section.allCases, id: \.self) { section in
                    Button(sectionTitle(section)) { move(item, to: section) }
                        .disabled(section == item.section)
                }
                Divider()
                Button("Open") { manager.activate(item) }
            } label: {
                Text(sectionTitle(item.section))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
    }

    private func sectionTitle(_ section: MenuBarLayoutSupport.Section) -> String {
        switch section {
        case .visible: return "Visible"
        case .hidden: return "Hidden"
        case .alwaysHidden: return "Always hidden"
        }
    }

    private func move(_ item: MenuBarItemInfo, to section: MenuBarLayoutSupport.Section) {
        if manager.move(item, to: section) { return }
        // No Accessibility: plan positions next to the matching divider.
        let entries = MenuBarInventory.rawEntries()
        let own = MenuBarInventory.ownBundleID
        let anchorName: String
        switch section {
        case .visible: anchorName = MenuBarInventory.chevronName
        case .hidden: anchorName = MenuBarInventory.hiddenDividerName
        case .alwaysHidden: anchorName = MenuBarInventory.alwaysHiddenDividerName
        }
        let anchor = MenuBarLayoutSupport.makeKey(owner: own, itemName: anchorName)
        let positions = MenuBarLayoutSupport.moving(item.key, nextTo: anchor, leftOfAnchor: true, in: entries)
        pendingLayout = (item.name, positions)
    }

    // MARK: Spacing

    private var spacingSection: some View {
        Section {
            Picker("Space between icons", selection: $spacingChoice) {
                ForEach(MenuBarItemSpacing.allCases, id: \.self) { choice in
                    Text(choice.title).tag(choice)
                }
            }
            HStack {
                Text(spacingCaption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Apply…") { confirmSpacing = true }
                    .disabled(spacingChoice == MenuBarInventory.currentSpacing())
            }
        } header: {
            Text("Spacing")
        }
        .alert("Change the spacing of every menu bar icon?", isPresented: $confirmSpacing) {
            Button("Apply and Restart Menu Bar") { MenuBarInventory.applySpacing(spacingChoice) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Bento writes NSStatusItemSpacing and NSStatusItemSelectionPadding for this Mac and restarts the menu bar. Other apps' icons take the new spacing when they relaunch (or after you sign out and in). Choose “macOS default” to undo.")
        }
    }

    private var spacingCaption: String {
        let width = MenuBarInventory.freeWidthRightOfNotch()
        let extra = spacingChoice.extraItems(in: width)
        if width > 0, extra > 0 { return "About \(extra) more icons fit beside the notch." }
        return "Applies to every app's icons, not just Bento's."
    }

    // MARK: Apple's items

    private var appleItemsSection: some View {
        Section {
            Text("Bento's panel covers everyday Wi-Fi, Bluetooth, Sound and Battery controls, so you can turn off Apple's items for those. Keep Apple's Focus item to switch Focus modes, its Sound item for AirPlay speakers and AirPods listening modes, and its Battery item for Low Power Mode if you haven't set up Bento's helper. Turn items off in System Settings › Menu Bar (or Control Center on older macOS)"
                 + (MenuBarHidingSupport.isSupported() ? ", or hide them with the chevron." : "."))
                .font(.callout)
            HStack {
                Spacer()
                Button("Open Menu Bar Settings") {
                    NSWorkspace.shared.open(MenuBarHidingSupport.systemMenuBarSettingsURL)
                }
            }
        } header: {
            Text("Apple's menu bar items")
        }
    }

    // MARK: Clock

    private var clockSection: some View {
        Section {
            Toggle("Show a Bento clock in the menu bar", isOn: $clockEnabled)
                .onChange(of: clockEnabled) { _, _ in ClockStatusController.shared.syncWithPreferences() }
            Group {
                Picker("Format", selection: presetBinding) {
                    ForEach(ClockCalendarSupport.presets, id: \.pattern) { preset in
                        Text(sample(preset.pattern)).tag(preset.pattern)
                    }
                    Text("Custom").tag("custom")
                }
                LabeledContent("Custom pattern") {
                    TextField("", text: $clockFormat, prompt: Text(ClockCalendarSupport.defaultPattern))
                        .font(.system(.body, design: .monospaced))
                        .multilineTextAlignment(.trailing)
                        .labelsHidden()
                }
                Text("Unicode date pattern: EEE weekday, d day, MMM month, H/h hour, mm minutes, ss seconds, a AM/PM, w week. Text in 'quotes' is shown as is.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Toggle(isOn: Binding(get: { weatherInMenuBar.wrappedValue == .withClock },
                                     set: { weatherInMenuBar.wrappedValue = $0 ? .withClock : .off })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Join the weather to the clock")
                        Text(weatherItem ? "The weather has its own menu bar item now. Joining them moves it back next to the time."
                             : "One item with the temperature next to the time. To move them separately, give the weather its own item under Weather.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Text("To avoid two clocks, set Apple's clock to analog in System Settings › Menu Bar (Control Center on older macOS) › Clock Options. macOS always shows its clock, and clicking it opens Notification Center.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .disabled(!clockEnabled)
        } header: {
            Text("Clock")
        }
    }

    private var presetBinding: Binding<String> {
        Binding(get: {
            ClockCalendarSupport.presets.contains { $0.pattern == clockFormat } ? clockFormat : "custom"
        }, set: { value in
            if value != "custom" { clockFormat = value }
        })
    }

    private func sample(_ pattern: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = .current
        formatter.dateFormat = pattern
        return formatter.string(from: Date())
    }

    // MARK: Today

    private var todaySection: some View {
        Section {
            Toggle("Show week numbers", isOn: $showWeekNumbers)
            Toggle("ISO 8601 week numbers (week 1 holds the first Thursday)", isOn: $isoWeeks)
                .disabled(!showWeekNumbers)
            calendarAccessRow
            ReminderSettingsRows() // Bento: reminders
            VStack(alignment: .leading, spacing: 6) {
                Text("World clocks")
                ForEach(ClockCalendarSupport.decodeWorldClocks(worldClocksRaw)) { clock in
                    HStack {
                        Text(clock.label)
                        Text(clock.identifier).foregroundStyle(.secondary).font(.caption)
                        Spacer()
                        Button {
                            var clocks = ClockCalendarSupport.decodeWorldClocks(worldClocksRaw)
                            clocks.removeAll { $0 == clock }
                            worldClocksRaw = ClockCalendarSupport.encodeWorldClocks(clocks)
                        } label: {
                            Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                TextField("Add a city or time zone (Tokyo, London, PST…)", text: $zoneQuery)
                ForEach(ClockCalendarSupport.searchTimeZones(zoneQuery), id: \.self) { identifier in
                    Button {
                        var clocks = ClockCalendarSupport.decodeWorldClocks(worldClocksRaw)
                        clocks.append(.init(label: ClockCalendarSupport.cityName(identifier), identifier: identifier))
                        worldClocksRaw = ClockCalendarSupport.encodeWorldClocks(clocks)
                        zoneQuery = ""
                    } label: {
                        HStack {
                            Image(systemName: "plus.circle")
                            Text(ClockCalendarSupport.cityName(identifier))
                            Text(identifier).foregroundStyle(.secondary).font(.caption)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        } header: {
            Text("Today (clock dropdown and panel tab)")
        }
    }

    @ViewBuilder
    private var calendarAccessRow: some View {
        switch calendarService.access {
        case .granted:
            Label("Calendar events are shown and new ones go to your default calendar.", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .font(.caption)
        case .notDetermined:
            HStack {
                Text("Show your calendar events and add new ones by typing.")
                Spacer()
                Button("Allow Calendar Access") { calendarService.requestAccess() }
            }
        case .denied:
            HStack {
                Text("Calendar access is off for Bento.")
                Spacer()
                Button("Open Privacy Settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
        }
    }

    // MARK: Weather

    private var weatherInMenuBar: Binding<WeatherPlacement.MenuBar> {
        Binding(get: { WeatherPlacement.menuBar(ownItem: weatherItem, clock: clockEnabled, joined: clockShowsWeather) },
                set: { WeatherStatusController.shared.place($0) })
    }

    private var weatherInPanel: Binding<WeatherPlacement.Panel> {
        Binding(get: { WeatherPlacement.panel(ownTab: weatherTab, joined: weatherJoinsToday) },
                set: { WeatherPlacement.setPanel($0) })
    }

    private var weatherSection: some View {
        Section {
            Picker(selection: weatherInMenuBar) {
                Text("Not shown").tag(WeatherPlacement.MenuBar.off)
                Text("Its own item").tag(WeatherPlacement.MenuBar.ownItem)
                if clockEnabled { Text("Joined to the clock").tag(WeatherPlacement.MenuBar.withClock) }
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("In the menu bar")
                    if weatherInMenuBar.wrappedValue == .ownItem {
                        Text("⌘-drag it to move it. The clock stays where it is.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Picker("In Bento's panel", selection: weatherInPanel) {
                Text("Not shown").tag(WeatherPlacement.Panel.off)
                Text("Its own tab").tag(WeatherPlacement.Panel.ownTab)
                Text("Joined to Today").tag(WeatherPlacement.Panel.withToday)
            }
            Toggle(isOn: $showsWeather) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Also show it with the calendar")
                    Text(weatherItem ? "In the Dynamic Island's calendar. The clock's dropdown leaves it to the weather's own item."
                         : "In the clock's dropdown and the Dynamic Island's calendar.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Picker("Units", selection: $weatherUnit) {
                Text("Automatic").tag("auto")
                Text("Celsius").tag("celsius")
                Text("Fahrenheit").tag("fahrenheit")
            }
            .onChange(of: weatherUnit) { _, _ in weather.refresh(force: true) }
            HStack {
                Text("Location")
                Spacer()
                Text(usesCurrentLocation ? "Current location" : (weather.savedLocation?.name ?? "Not set"))
                    .foregroundStyle(.secondary)
                Button("Use Current Location") { weather.useCurrentLocation() }
                    .controlSize(.small)
            }
            if weather.status == .locationDenied {
                Text("Location access is off for Bento; type a city instead.")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            TextField("Type a city", text: $cityQuery)
                .onSubmit { weather.search(cityQuery) }
                .onChange(of: cityQuery) { _, value in
                    weather.search(value.count >= 3 ? value : "")
                }
            ForEach(Array(weather.searchResults.enumerated()), id: \.offset) { _, place in
                Button {
                    weather.setLocation(place)
                    cityQuery = ""
                } label: {
                    HStack {
                        Image(systemName: "mappin.circle")
                        Text(place.name)
                        Spacer()
                        Text(place.latitude.formatted(.number.precision(.fractionLength(2))) + ", " + place.longitude.formatted(.number.precision(.fractionLength(2))))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
            }
            if case .failed(let message) = weather.status {
                Text("Last update failed: \(message)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Weather")
        } footer: {
            Text("Network: forecasts come from Open-Meteo (api.open-meteo.com, no account or key) at most every 30 minutes while weather is shown, with your location rounded to about 1 km. City names (yours, or your time zone's city until you pick one) are looked up on geocoding-api.open-meteo.com.")
        }
    }
}
