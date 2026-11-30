// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// The hidden/always-hidden sections of the menu bar manager as a small state
/// machine. The manager feeds it events (a click on the chevron, the pointer
/// resting on the bar, a scroll, the hotkey, a timer) and applies the result;
/// nothing here touches AppKit.
enum MenuBarRevealState: String, Equatable {
    /// Hidden and always-hidden items are pushed off the bar.
    case collapsed
    /// Hidden items show; always-hidden ones stay out.
    case revealed
    /// Everything shows (Option-click, or the search reveal).
    case revealedAll

    var showsHidden: Bool { self != .collapsed }
    var showsAlwaysHidden: Bool { self == .revealedAll }
}

enum MenuBarRevealEvent: Equatable {
    case chevronClick
    case chevronOptionClick
    case hotkey
    case hover
    case scrollReveal
    case scrollHide
    case emptyBarClick
    case search
    case rehide
}

/// How to bring hidden items into view on a display with a notch.
enum MenuBarNotchStrategy: String, CaseIterable, Equatable {
    /// Expand in place; whatever lands under the notch is out of reach.
    case inline
    /// Expand in place when it fits, otherwise show the Bento Bar below the
    /// menu bar.
    case automatic
    /// Always show hidden items in the Bento Bar.
    case bentoBar
}

enum MenuBarRevealPolicy {
    /// Length of a divider that pushes everything left of it off screen.
    /// Wider than any arrangement of displays macOS can attach.
    static let collapsedDividerLength: Double = 10_000
    /// Visible width of a divider while its section shows.
    static let expandedDividerLength: Double = 14

    static func next(_ state: MenuBarRevealState, on event: MenuBarRevealEvent) -> MenuBarRevealState {
        switch event {
        case .chevronClick, .hotkey, .emptyBarClick:
            return state == .collapsed ? .revealed : .collapsed
        case .chevronOptionClick:
            return state == .revealedAll ? .collapsed : .revealedAll
        case .hover, .scrollReveal:
            return state == .collapsed ? .revealed : state
        case .search:
            return .revealedAll
        case .scrollHide, .rehide:
            return .collapsed
        }
    }

    /// Lengths of (hidden divider, always-hidden divider) for a state.
    static func dividerLengths(for state: MenuBarRevealState) -> (hidden: Double, alwaysHidden: Double) {
        switch state {
        case .collapsed: return (collapsedDividerLength, collapsedDividerLength)
        case .revealed: return (expandedDividerLength, collapsedDividerLength)
        case .revealedAll: return (expandedDividerLength, expandedDividerLength)
        }
    }

    /// Whether a revealed bar should fold back now.
    /// - `autoRehideAfter`: seconds after the reveal (nil: never by timer).
    /// - A menu that is open (an item's dropdown) always holds the reveal,
    ///   as does the pointer resting on the bar.
    static func shouldRehide(state: MenuBarRevealState,
                             revealedAt: Date?,
                             now: Date,
                             autoRehideAfter: TimeInterval?,
                             pointerInBar: Bool,
                             menuOpen: Bool,
                             pointerLeftBarAt: Date?) -> Bool {
        guard state != .collapsed, let revealedAt else { return false }
        guard !menuOpen, !pointerInBar else { return false }
        guard let autoRehideAfter else { return false }
        let since = max(revealedAt, pointerLeftBarAt ?? revealedAt)
        return now.timeIntervalSince(since) >= autoRehideAfter
    }

    /// Whether the Bento Bar should stand in for an inline reveal.
    static func usesBentoBar(strategy: MenuBarNotchStrategy, screenHasNotch: Bool,
                             hiddenWidth: Double, freeWidthRightOfNotch: Double) -> Bool {
        switch strategy {
        case .inline: return false
        case .bentoBar: return true
        case .automatic: return screenHasNotch && hiddenWidth > freeWidthRightOfNotch
        }
    }

    /// Rehide delays offered in Settings, in seconds; 0 means never.
    static let rehideChoices: [Int] = [3, 5, 10, 15, 30, 60, 0]

    static func sanitizedRehideDelay(_ seconds: Int) -> Int {
        rehideChoices.contains(seconds) ? seconds : 10
    }

    /// The pointer counts as "on the bar" inside the top band of the screen
    /// that holds it, excluding the app menus on the left.
    static func pointerIsInStatusBand(pointerX: Double, pointerYFromTop: Double,
                                      barHeight: Double, appMenusEndX: Double) -> Bool {
        pointerYFromTop >= 0 && pointerYFromTop <= barHeight + 1 && pointerX > appMenusEndX
    }
}

/// How the Bento panel's tab strip wraps (docs/PANEL.md): one row up to
/// `maxPerRow` tabs, then rows split evenly so no icon gets narrower than a
/// usable hit target.
enum PanelTabStripSupport {
    static func tabsPerRow(_ count: Int, maxPerRow: Int = 10) -> Int {
        guard count > maxPerRow else { return max(count, 1) }
        let rows = (count + maxPerRow - 1) / maxPerRow
        return (count + rows - 1) / rows
    }
}

/// Arrangements of Bento's own manager items that would defeat it.
enum MenuBarLayoutProblem: Equatable {
    /// The chevron sits left of its divider: folding would hide the chevron.
    case chevronInsideHidden
    /// The always-hidden divider sits right of the hidden one.
    case dividersSwapped
    /// The chevron would land under the notch of the built-in display.
    case chevronUnderNotch

    /// Positions are points from the right end of the bar (nil: unknown).
    static func check(chevron: Double?, hidden: Double?, alwaysHidden: Double?,
                      notchFreeWidth: Double) -> MenuBarLayoutProblem? {
        if let chevron, let hidden, chevron > hidden { return .chevronInsideHidden }
        if let hidden, let alwaysHidden, alwaysHidden < hidden { return .dividersSwapped }
        if let chevron, notchFreeWidth > 0, chevron + 20 > notchFreeWidth { return .chevronUnderNotch }
        return nil
    }

    var message: String {
        switch self {
        case .chevronInsideHidden:
            return "The ‹ chevron is left of its │ divider, so hiding is paused. ⌘-drag the chevron to the right of the divider, or place both next to the Bento icon."
        case .dividersSwapped:
            return "The dashed ┊ divider is right of the │ divider. ⌘-drag it farther left."
        case .chevronUnderNotch:
            return "The ‹ chevron sits under the notch on the built-in display. Place it next to the Bento icon, or use the shortcut."
        }
    }
}

/// Bento: refine — whether Bento can hide other menu bar items. Hiding works
/// by growing a divider item so it pushes the items left of it off the bar;
/// from macOS 27 MenuBarAgent lays items out itself and a wide item no longer
/// pushes anything (verified on 27.2: a 5000 pt divider, every item still
/// shown). There, macOS's own Settings › Menu Bar › "Allow in the Menu Bar"
/// list is the way to remove items.
enum MenuBarHidingSupport {
    static func isSupported(majorVersion: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion) -> Bool {
        majorVersion < 27
    }

    /// System Settings › Menu Bar, with the "Allow in the Menu Bar" list.
    static let systemMenuBarSettingsURL = URL(string: "x-apple.systempreferences:com.apple.ControlCenter-Settings.extension")!
}
