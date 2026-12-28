// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import CoreGraphics
import Foundation

/// Bento: pin — something in the panel that can live in the menu bar.
enum MenuBarPin: Hashable {
    /// A `MenuBarMetric` raw value; its `defaultsKey` is the switch.
    case metric(String)
    /// AI Usage's own status item (`agentUsage.pin`).
    case aiUsage(MenuBarPinSupport.AIUsage)
    /// The Bento clock (`menuBarClockEnabled`).
    case clock
    /// A panel tab's own icon, which opens that tab under it
    /// (`menuBarPinnedSections`, a `PanelSectionID` raw value).
    case section(String)
    // Bento: notes
    /// The weather's own item (`menuBarWeatherEnabled`).
    case weather
    /// The Scratchpad's icon, which drops the pad down (`scratchpadMenuBarIcon`).
    case scratchpad

    var id: String {
        switch self {
        case .metric(let raw): return "metric." + raw
        case .aiUsage(let provider): return "aiUsage." + provider.rawValue
        case .clock: return "clock"
        case .section(let raw): return "section." + raw
        case .weather: return "weather"
        case .scratchpad: return "scratchpad"
        }
    }
}

/// Bento: pin — pure decisions behind drag-to-pin: which panel item maps to which readout, how AI
/// Usage's single preference merges providers, and where the menu bar is on every display.
enum MenuBarPinSupport {
    /// AI Usage pins one status item showing Codex, Claude, both, or whichever is closest to its limit.
    enum AIUsage: String, CaseIterable {
        case codex, claude, both, closest

        var providers: Set<String> {
            switch self {
            case .codex: return ["codex"]
            case .claude: return ["claude"]
            case .both, .closest: return ["codex", "claude"]
            }
        }
    }

    // MARK: Mapping

    /// The readout an Overview row stands for, or nil for a row without one (sound, focus, keep
    /// awake, Bluetooth), which pins its tab instead.
    static func pin(forOverviewRow id: String) -> MenuBarPin? {
        switch id {
        case "today": return .clock
        case "weather": return .weather
        case "battery": return .metric("battery")
        case "wifi": return .metric("wifi")
        default: return nil
        }
    }

    /// What dragging or right-clicking an Overview row offers: its readout,
    /// if it has one, then the tab it opens.
    static func pins(forOverviewRow id: String, section: String) -> [MenuBarPin] {
        [pin(forOverviewRow: id)].compactMap { $0 } + [sectionPin(section)].compactMap { $0 }
    }

    /// The tab's own menu bar icon. Overview has none: Bento's icon opens it.
    static func sectionPin(_ raw: String) -> MenuBarPin? {
        raw == "overview" || raw.isEmpty ? nil : .section(raw)
    }

    /// Everything a tab (by `PanelSectionID` raw value) can pin: its own
    /// icon first, which a drag of its chip pins, then its readouts.
    static func pins(forSection raw: String) -> [MenuBarPin] {
        [sectionPin(raw)].compactMap { $0 } + readouts(forSection: raw)
    }

    /// The live readings a tab can add to the menu bar.
    static func readouts(forSection raw: String) -> [MenuBarPin] {
        switch raw {
        case "today": return [.clock]
        case "weather": return [.weather]
        case "power": return ["battery", "batteryTime", "batteryTemperature", "power"].map(MenuBarPin.metric)
        case "wifi": return [.metric("wifi")]
        case "bluetooth": return [.metric("peripheralBattery")]
        case "system":
            return ["cpu", "cpuTemperature", "gpu", "gpuTemperature", "memory", "connectedDevices"].map(MenuBarPin.metric)
        case "network": return [.metric("network")]
        case "disk": return ["diskUsage", "diskActivity"].map(MenuBarPin.metric)
        case "fanControl": return [.metric("fanSpeed")]
        default: return []
        }
    }

    /// What a drag of the tab's chip pins: the first of its pins that
    /// `isOffered` (tab shown, feature installed, hardware present).
    static func primaryPin(forSection raw: String, isOffered: (MenuBarPin) -> Bool = { _ in true }) -> MenuBarPin? {
        pins(forSection: raw).first(where: isOffered)
    }

    // MARK: AI Usage

    /// `agentUsage.pin` after pinning `adding`: providers merge, so pinning
    /// Claude while Codex is pinned shows both.
    static func aiUsageValue(current: String, adding: AIUsage) -> String {
        if adding == .closest { return adding.rawValue }
        // What already covers it, such as the closest one, stays as chosen.
        if aiUsageIsPinned(current: current, adding) { return current }
        return value(for: providers(current).union(adding.providers))
    }

    /// `agentUsage.pin` after unpinning `removing`.
    static func aiUsageValue(current: String, removing: AIUsage) -> String {
        value(for: providers(current).subtracting(removing.providers))
    }

    /// Whether every provider of `pin` is in the current preference.
    static func aiUsageIsPinned(current: String, _ pin: AIUsage) -> Bool {
        let current = providers(current)
        return !current.isEmpty && pin.providers.isSubset(of: current)
    }

    private static func providers(_ raw: String) -> Set<String> {
        AIUsage(rawValue: raw)?.providers ?? []
    }

    private static func value(for providers: Set<String>) -> String {
        switch (providers.contains("codex"), providers.contains("claude")) {
        case (true, true): return AIUsage.both.rawValue
        case (true, false): return AIUsage.codex.rawValue
        case (false, true): return AIUsage.claude.rawValue
        case (false, false): return "off"
        }
    }

    static func visibleAIUsage(_ pin: AIUsage, enabled: Set<String>) -> AIUsage? {
        pin.providers.isSubset(of: enabled) ? pin : AIUsage(rawValue: value(for: pin.providers.intersection(enabled)))
    }

    // MARK: Persistence

    /// Reads and writes pins through the existing preferences. `metricKey`
    /// maps a metric raw value to its defaults key (`MenuBarMetric.defaultsKey`).
    struct Store {
        let defaults: UserDefaults
        let metricKey: (String) -> String?

        func isPinned(_ pin: MenuBarPin) -> Bool {
            switch pin {
            case .metric(let raw):
                guard let key = metricKey(raw) else { return false }
                return defaults.bool(forKey: key)
            case .aiUsage(let provider):
                return MenuBarPinSupport.aiUsageIsPinned(current: aiValue, provider)
            case .clock:
                return defaults.bool(forKey: DefaultsKey.menuBarClockEnabled)
            case .section(let raw):
                return sections.contains(raw)
            // Bento: notes
            case .weather:
                return defaults.bool(forKey: DefaultsKey.menuBarWeatherEnabled)
            case .scratchpad:
                return defaults.bool(forKey: DefaultsKey.scratchpadMenuBarIcon)
            }
        }

        /// Pins or unpins; false when the pin has no preference to write.
        @discardableResult
        func set(_ pin: MenuBarPin, pinned: Bool) -> Bool {
            switch pin {
            case .metric(let raw):
                guard let key = metricKey(raw) else { return false }
                defaults.set(pinned, forKey: key)
            case .aiUsage(let provider):
                let next = pinned ? MenuBarPinSupport.aiUsageValue(current: aiValue, adding: provider)
                    : MenuBarPinSupport.aiUsageValue(current: aiValue, removing: provider)
                defaults.set(next, forKey: DefaultsKey.agentUsagePin)
            case .clock:
                defaults.set(pinned, forKey: DefaultsKey.menuBarClockEnabled)
            case .section(let raw):
                guard sectionPin(raw) != nil else { return false }
                let next = MenuBarPinSupport.sections(sections, setting: raw, pinned: pinned)
                if next != sections { defaults.set(next, forKey: DefaultsKey.menuBarPinnedSections) }
            // Bento: notes
            case .weather:
                // Its own item takes the weather out of the clock; unpinning
                // leaves a joined clock alone.
                if pinned {
                    WeatherPlacement.setMenuBar(.ownItem, in: defaults)
                } else {
                    defaults.set(false, forKey: DefaultsKey.menuBarWeatherEnabled)
                }
            case .scratchpad:
                defaults.set(pinned, forKey: DefaultsKey.scratchpadMenuBarIcon)
            }
            return true
        }

        /// Pinned tabs in bar order, without blanks or repeats.
        var sections: [String] {
            MenuBarPinSupport.sanitizedSections(defaults.array(forKey: DefaultsKey.menuBarPinnedSections) ?? [])
        }

        /// The AI Usage pin as one entry (Codex, Claude or both), if any.
        var aiUsage: AIUsage? {
            AIUsage(rawValue: aiValue)
        }

        private var aiValue: String {
            defaults.string(forKey: DefaultsKey.agentUsagePin) ?? "off"
        }
    }

    // MARK: Sections

    /// The pinned tab list after pinning `raw` (appended; one already
    /// pinned keeps its place) or unpinning it.
    static func sections(_ current: [String], setting raw: String, pinned: Bool) -> [String] {
        if pinned { return current.contains(raw) ? current : current + [raw] }
        return current.filter { $0 != raw }
    }

    /// A saved list as strings, in order, without blanks, repeats or Overview.
    static func sanitizedSections(_ raw: [Any]) -> [String] {
        var seen = Set<String>()
        return raw.compactMap { $0 as? String }.filter { sectionPin($0) != nil && seen.insert($0).inserted }
    }

    // MARK: Drop zone

    /// One display as the drop test sees it, in global (AppKit) coordinates.
    struct Screen: Equatable {
        let frame: CGRect
        let visibleFrame: CGRect
        /// `safeAreaInsets.top`: the notch's height on a notched built-in display.
        var safeAreaTop: CGFloat = 0
    }

    /// Forgiveness under the bar, so a drop on its lower edge still counts.
    static let dropSlack: CGFloat = 4

    /// Height of the menu bar strip on `screen`: the system bar thickness,
    /// raised to the notch on notched displays and to the space the bar
    /// actually reserves (`frame.maxY - visibleFrame.maxY`) when it shows.
    static func menuBarHeight(on screen: Screen, thickness: CGFloat) -> CGFloat {
        let reserved = screen.frame.maxY - screen.visibleFrame.maxY
        // A Dock on top is impossible; anything over 64 pt is not a menu bar.
        let usable = reserved <= 64 ? reserved : 0
        return max(thickness, screen.safeAreaTop, usable)
    }

    /// Whether a drag that ended at `point` (global, bottom-left origin)
    /// landed on any display's menu bar.
    static func isMenuBarDrop(_ point: CGPoint, screens: [Screen], thickness: CGFloat) -> Bool {
        screens.contains { screen in
            let height = menuBarHeight(on: screen, thickness: thickness) + dropSlack
            return point.x >= screen.frame.minX && point.x <= screen.frame.maxX
                && point.y <= screen.frame.maxY && point.y >= screen.frame.maxY - height
        }
    }
}
