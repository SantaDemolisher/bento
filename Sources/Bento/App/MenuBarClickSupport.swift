// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit

/// What a click on one of Bento's status items landed on.
enum MenuBarClickTarget: Equatable {
    case icon
    case countdown
    case metric(MenuBarMetric)
    /// A panel tab pinned as its own menu bar icon.
    case section(PanelSectionID)

    /// No mark means the icon.
    init(mark: String?) {
        switch mark {
        case MenuBarClickSupport.countdownMark: self = .countdown
        default: self = mark.flatMap(MenuBarMetric.init(rawValue:)).map(Self.metric) ?? .icon
        }
    }
}

/// Decides where a click in the menu bar goes, and when it closes the panel.
enum MenuBarClickSupport {
    static let countdownMark = "keepAwakeCountdown"

    /// The Keep Awake countdown as the main item's title shows it.
    static func countdown(_ text: String) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [MenuBarTitleHitTest.mark: countdownMark])
    }

    /// `visibleSections` are the tabs the panel shows, in order.
    static func destination(for target: MenuBarClickTarget,
                            visibleSections: [PanelSectionID]) -> MenuPanelFocusTarget {
        switch target {
        case .metric(let metric):
            guard let section = section(for: metric), visibleSections.contains(section) else {
                return .metric(metric.detailKind)
            }
            return .section(section)
        case .countdown where visibleSections.contains(.keepAwake):
            return .section(.keepAwake)
        case .section(let section) where visibleSections.contains(section):
            return .section(section)
        case .icon, .countdown, .section:
            let section = visibleSections.contains(.overview) ? .overview : visibleSections.first
            return section.map(MenuPanelFocusTarget.section) ?? .normal
        }
    }

    /// The tab with a metric's controls, or nil for one whose own detail page
    /// says more than its tab does.
    private static func section(for metric: MenuBarMetric) -> PanelSectionID? {
        switch metric {
        case .battery, .batteryTime, .batteryTemperature: return .power
        case .wifi: return .wifi
        case .peripheralBattery: return .bluetooth
        case .fanSpeed: return .fanControl
        case .cpu, .cpuTemperature, .gpu, .gpuTemperature, .memory, .network, .diskUsage, .diskActivity,
             .power, .connectedDevices:
            return nil
        }
    }

    /// Clicking the same thing twice closes the panel, even if another tab is
    /// showing by then. A panel that a click didn't open has no last click, so
    /// the first click always goes where it says.
    static func closesPanel(isOpen: Bool, lastClick: MenuBarClickTarget?, click: MenuBarClickTarget) -> Bool {
        isOpen && click == lastClick
    }
}
