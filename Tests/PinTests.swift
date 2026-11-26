// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import CoreGraphics
import Foundation

/// Bento: pin — drag-to-pin mapping, persistence through the existing
/// preferences, and the menu bar drop zone across displays.
enum PinTests {
    static func run(_ suite: TestSuite) {
        mapping(suite)
        aiUsage(suite)
        store(suite)
        dropZone(suite)
        temperatureUnits(suite)
    }

    private static func mapping(_ suite: TestSuite) {
        suite.expect(PinTestsSupport.overview("battery") == .metric("battery")
                     && PinTestsSupport.overview("wifi") == .metric("wifi")
                     && PinTestsSupport.overview("bluetooth") == .metric("peripheralBattery")
                     && PinTestsSupport.overview("today") == .clock,
                     "Overview rows with a readout map to their menu bar pin")
        suite.expect(["sound", "nowPlaying", "focus", "keepAwake", "nope"].allSatisfy { PinTestsSupport.overview($0) == nil },
                     "rows without a readout are not draggable")
        suite.expect(MenuBarPinSupport.primaryPin(forSection: "power") == .metric("battery")
                     && MenuBarPinSupport.primaryPin(forSection: "system") == .metric("cpu")
                     && MenuBarPinSupport.primaryPin(forSection: "network") == .metric("network")
                     && MenuBarPinSupport.primaryPin(forSection: "disk") == .metric("diskUsage")
                     && MenuBarPinSupport.primaryPin(forSection: "fanControl") == .metric("fanSpeed")
                     && MenuBarPinSupport.primaryPin(forSection: "today") == .clock,
                     "each tab chip pins its leading readout")
        suite.expect(MenuBarPinSupport.primaryPin(forSection: "system") { $0 != .metric("cpu") } == .metric("cpuTemperature"),
                     "a tab whose first readout is unavailable pins the next one")
        suite.expect(["overview", "mixer", "focus", "keepAwake", "utilities", "home"].allSatisfy {
                         MenuBarPinSupport.pins(forSection: $0).isEmpty
                     }, "tabs without a readout offer nothing to pin")
        let metrics = MenuBarPinSupport.pins(forSection: "system") + MenuBarPinSupport.pins(forSection: "power")
            + MenuBarPinSupport.pins(forSection: "disk") + MenuBarPinSupport.pins(forSection: "network")
            + MenuBarPinSupport.pins(forSection: "wifi") + MenuBarPinSupport.pins(forSection: "bluetooth")
            + MenuBarPinSupport.pins(forSection: "fanControl")
        let raws = metrics.compactMap { pin -> String? in if case .metric(let raw) = pin { return raw }; return nil }
        suite.expect(Set(raws) == Set(Defaults.defaultMenuBarMetricOrder),
                     "every menu bar metric is pinnable from exactly the tabs that show it")
        suite.expect(raws.count == Set(raws).count, "no metric belongs to two tabs")
    }

    private static func aiUsage(_ suite: TestSuite) {
        typealias AI = MenuBarPinSupport.AIUsage
        suite.expect(MenuBarPinSupport.aiUsageValue(current: "off", adding: .codex) == "codex"
                     && MenuBarPinSupport.aiUsageValue(current: "codex", adding: .claude) == "both"
                     && MenuBarPinSupport.aiUsageValue(current: "claude", adding: .both) == "both"
                     && MenuBarPinSupport.aiUsageValue(current: "garbage", adding: .claude) == "claude",
                     "pinning AI Usage merges providers into one item")
        suite.expect(MenuBarPinSupport.aiUsageValue(current: "both", removing: .codex) == "claude"
                     && MenuBarPinSupport.aiUsageValue(current: "claude", removing: .claude) == "off"
                     && MenuBarPinSupport.aiUsageValue(current: "both", removing: .both) == "off"
                     && MenuBarPinSupport.aiUsageValue(current: "codex", removing: .claude) == "codex",
                     "unpinning AI Usage removes only that provider")
        suite.expect(MenuBarPinSupport.aiUsageIsPinned(current: "both", .claude)
                     && !MenuBarPinSupport.aiUsageIsPinned(current: "codex", .both)
                     && !MenuBarPinSupport.aiUsageIsPinned(current: "off", .codex),
                     "AI Usage is pinned only when all its providers are")
    }

    private static func store(_ suite: TestSuite) {
        let domain = "com.sachinmitra.bento.tests.pin.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        let keys = ["battery": DefaultsKey.menuBarBattery, "wifi": DefaultsKey.menuBarWiFi,
                    "cpuTemperature": DefaultsKey.menuBarCPUTemperature]
        let store = MenuBarPinSupport.Store(defaults: defaults, metricKey: { keys[$0] })
        suite.expect(store.set(.metric("battery"), pinned: true) && defaults.bool(forKey: DefaultsKey.menuBarBattery)
                     && store.isPinned(.metric("battery")),
                     "pinning a metric writes the key Settings › Monitor toggles")
        store.set(.metric("battery"), pinned: false)
        suite.expect(!defaults.bool(forKey: DefaultsKey.menuBarBattery) && !store.isPinned(.metric("battery")),
                     "unpinning a metric clears the same key")
        suite.expect(!store.set(.metric("unknown"), pinned: true), "an unknown metric writes nothing")
        store.set(.clock, pinned: true)
        suite.expect(defaults.bool(forKey: DefaultsKey.menuBarClockEnabled) && store.isPinned(.clock),
                     "the clock pins through menuBarClockEnabled")
        store.set(.aiUsage(.codex), pinned: true)
        store.set(.aiUsage(.claude), pinned: true)
        suite.expect(defaults.string(forKey: DefaultsKey.agentUsagePin) == "both" && store.aiUsage == .both,
                     "AI Usage pins through agentUsage.pin")
        store.set(.aiUsage(.both), pinned: false)
        suite.expect(defaults.string(forKey: DefaultsKey.agentUsagePin) == "off" && store.aiUsage == nil,
                     "unpinning AI Usage turns its item off")
        defaults.set(true, forKey: DefaultsKey.menuBarWiFi)
        suite.expect(store.isPinned(.metric("wifi")), "a pin set in Settings reads back as pinned")
    }

    private static func dropZone(_ suite: TestSuite) {
        typealias Screen = MenuBarPinSupport.Screen
        // Built-in notched display 1512×982 at the origin; its bar is 37 pt.
        let builtIn = Screen(frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                             visibleFrame: CGRect(x: 0, y: 0, width: 1512, height: 945), safeAreaTop: 37)
        // External 2560×1440 to the left and higher up, plain 24 pt bar.
        let external = Screen(frame: CGRect(x: -2560, y: 200, width: 2560, height: 1440),
                              visibleFrame: CGRect(x: -2560, y: 200, width: 2560, height: 1416))
        // A display stacked above, menu bar auto-hidden (no reserved space).
        let above = Screen(frame: CGRect(x: 0, y: 982, width: 1920, height: 1080),
                           visibleFrame: CGRect(x: 0, y: 982, width: 1920, height: 1080))
        let screens = [builtIn, external, above]
        func drop(_ x: CGFloat, _ y: CGFloat) -> Bool {
            MenuBarPinSupport.isMenuBarDrop(CGPoint(x: x, y: y), screens: screens, thickness: 24)
        }
        suite.expect(MenuBarPinSupport.menuBarHeight(on: builtIn, thickness: 24) == 37,
                     "a notched display's bar is as tall as the notch")
        suite.expect(MenuBarPinSupport.menuBarHeight(on: external, thickness: 24) == 24
                     && MenuBarPinSupport.menuBarHeight(on: above, thickness: 24) == 24,
                     "other displays use the system bar thickness")
        suite.expect(drop(1300, 981) && drop(1300, 950) && drop(1300, 982),
                     "the whole notched bar on the built-in display accepts a drop")
        suite.expect(!drop(1300, 900) && !drop(1300, 940),
                     "the desktop under the bar does not pin")
        suite.expect(drop(-1200, 1639) && drop(-10, 1620) && !drop(-1200, 1600),
                     "an external display's own bar accepts a drop, at its own height")
        suite.expect(drop(500, 2061) && !drop(500, 2020), "a display stacked above has its bar at its top")
        suite.expect(!drop(1700, 981), "a point beside every display is not a drop")
        let bottomDock = Screen(frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                                visibleFrame: CGRect(x: 0, y: 80, width: 1440, height: 795))
        suite.expect(MenuBarPinSupport.menuBarHeight(on: bottomDock, thickness: 24) == 25,
                     "a bottom Dock does not change the bar's height")
    }
}

extension PinTests {
    /// Every temperature formatter in both units, plus editing in °F and
    /// weather cached in the other unit.
    static func temperatureUnits(_ suite: TestSuite) {
        let samples: [(celsius: Double, fahrenheit: String, celsiusText: String)] = [
            (-40, "-40 °F", "-40 °C"), (0, "32 °F", "0 °C"), (37, "99 °F", "37 °C"),
            (45, "113 °F", "45 °C"), (100, "212 °F", "100 °C"),
        ]
        for sample in samples {
            suite.expect(MetricFormat.temperature(sample.celsius, unit: .fahrenheit) == sample.fahrenheit
                         && MetricFormat.temperature(sample.celsius, unit: .celsius) == sample.celsiusText,
                         "\(sample.celsius) °C formats as \(sample.fahrenheit) and \(sample.celsiusText)")
            let compactF = String(sample.fahrenheit.dropLast(3)) + "°"
            let compactC = String(sample.celsiusText.dropLast(3)) + "°"
            suite.expect(MetricFormat.temperatureCompact(sample.celsius, unit: .fahrenheit) == compactF
                         && MetricFormat.temperatureCompact(sample.celsius, unit: .celsius) == compactC,
                         "the menu bar's compact \(sample.celsius) °C follows the unit")
            for unit in [TemperatureUnit.celsius, .fahrenheit] {
                suite.expect(abs(unit.celsius(fromDisplay: unit.display(sample.celsius)) - sample.celsius) < 1e-9,
                             "\(unit.rawValue) round-trips \(sample.celsius) °C")
            }
        }
        suite.expect(MetricFormat.temperatureUnitSuffix(.fahrenheit) == "°F"
                     && MetricFormat.temperatureUnitSuffix(.celsius) == "°C", "unit suffixes")

        let domain = "com.sachinmitra.bento.tests.pin-units.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        defaults.set("fahrenheit", forKey: DefaultsKey.temperatureUnit)
        suite.expect(TemperatureUnit.current(defaults) == .fahrenheit, "the chosen unit is read from Settings")
        defaults.set("celsius", forKey: DefaultsKey.temperatureUnit)
        suite.expect(TemperatureUnit.current(defaults) == .celsius, "switching to Celsius is read back")
        defaults.set("kelvin", forKey: DefaultsKey.temperatureUnit)
        suite.expect(TemperatureUnit.current(defaults) == .localeDefault(), "an unknown unit falls back to the region")

        // Heat protection: 25...50 °C stored, edited in whole °F.
        let heat = 25...50
        suite.expect(TemperatureUnit.fahrenheit.displayRange(heat) == 77...122
                     && TemperatureUnit.celsius.displayRange(heat) == heat,
                     "the heat limit's slider spans 77–122 °F")
        suite.expect(TemperatureUnit.fahrenheit.storedCelsius(fromDisplay: 104, in: heat) == 40
                     && TemperatureUnit.fahrenheit.storedCelsius(fromDisplay: 200, in: heat) == 50
                     && TemperatureUnit.fahrenheit.storedCelsius(fromDisplay: 0, in: heat) == 25
                     && TemperatureUnit.celsius.storedCelsius(fromDisplay: 41, in: heat) == 41,
                     "a °F pick is stored as whole °C inside the limits")
        suite.expect((77...122).allSatisfy { value in
                         let stored = TemperatureUnit.fahrenheit.storedCelsius(fromDisplay: Double(value), in: heat)
                         return abs(TemperatureUnit.fahrenheit.display(Double(stored)) - Double(value)) <= 1
                     }, "every °F pick lands within a degree of what is stored")

        // Weather cached in °C while the person wants °F (and back).
        let location = WeatherLocation(name: "Test", latitude: 40, longitude: -74)
        let celsiusSnapshot = WeatherSnapshot(
            location: location, fetchedAt: Date(),
            current: .init(temperature: 10, apparentTemperature: 0, weatherCode: 1, isDay: true, windSpeed: 16.09344,
                           humidity: 50),
            hours: [.init(time: Date(), temperature: 20, weatherCode: 1, precipitationProbability: nil, isDay: true)],
            days: [.init(date: Date(), weatherCode: 1, high: 30, low: -10, precipitationProbability: nil,
                         sunrise: nil, sunset: nil)],
            usesFahrenheit: false)
        let inF = WeatherSupport.converted(celsiusSnapshot, fahrenheit: true)
        suite.expect(inF.usesFahrenheit && inF.current.temperature == 50 && inF.current.apparentTemperature == 32
                     && abs(inF.current.windSpeed - 10) < 1e-9 && inF.hours[0].temperature == 68
                     && inF.days[0].high == 86 && inF.days[0].low == 14,
                     "a Celsius forecast shows in Fahrenheit without waiting for a refetch")
        suite.expect(WeatherSupport.temperatureText(inF.current.temperature) == "50°"
                     && WeatherSupport.converted(inF, fahrenheit: false).days == celsiusSnapshot.days
                     && abs(WeatherSupport.converted(inF, fahrenheit: false).current.windSpeed - 16.09344) < 1e-9
                     && WeatherSupport.converted(celsiusSnapshot, fahrenheit: false) == celsiusSnapshot,
                     "converting back is lossless and a matching unit is untouched")
    }
}

private enum PinTestsSupport {
    static func overview(_ id: String) -> MenuBarPin? { MenuBarPinSupport.pin(forOverviewRow: id) }
}
