// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import CoreGraphics
import Foundation

struct DuplicateMenuBarReview {
    enum Icon: String, CaseIterable, Identifiable {
        case wifi = "WiFi", bluetooth = "Bluetooth", sound = "Sound", battery = "Battery"
        var id: Self { self }
        var title: String { self == .wifi ? "Wi-Fi" : rawValue }
        /// macOS writes these in lowercase.
        var identifier: String { "com.apple.menuextra." + rawValue.lowercased() }
    }

    /// Apple items that can't be one of the icons above. The clock is always shown.
    private static let clock = "com.apple.menuextra.clock"
    private static let otherItems: Set<String> = [clock, "com.apple.menuextra.controlcenter",
                                                  "com.apple.menuextra.audiovideo"]

    enum Visibility { case showing, absent, unknown }
    enum Status: String {
        case showing = "Showing", disappeared = "No longer showing"
    }

    var eligible: [Icon]
    private(set) var observation: [Icon: Visibility] = [:]
    private var seen: Set<Icon> = []

    init(eligible: [Icon] = []) { self.eligible = eligible }

    static func offers(_ icon: Icon, installed: (Icon) -> Bool, visible: (Icon) -> Bool,
                       usable: (Icon) -> Bool) -> Bool {
        installed(icon) && visible(icon) && usable(icon)
    }

    static func showInOnboarding(firstRunMode: Bool, hasOnboarded: Bool) -> Bool {
        firstRunMode && !hasOnboarded
    }

    mutating func update(_ current: [Icon: Visibility]) {
        observation = current
        seen.formUnion(current.filter { $0.value == .showing }.keys)
    }

    func status(for icon: Icon) -> Status? {
        switch observation[icon] ?? .unknown {
        case .showing: return .showing
        case .absent: return seen.contains(icon) ? .disappeared : nil
        case .unknown: return nil
        }
    }

    var cannotCheck: Bool { eligible.contains { (observation[$0] ?? .unknown) == .unknown } }
    var rows: [Icon] { eligible.filter { observation[$0] == nil || status(for: $0) != nil } }
    /// Nothing to list: no replacements, or a full check found no duplicates.
    var isEmpty: Bool { rows.isEmpty && !cannotCheck }
    var hasShowingIcons: Bool { eligible.contains { observation[$0] == .showing } }

    /// Only the identifiers of some items are known for every macOS version,
    /// so an unfamiliar one could be the icon under another name. An icon is
    /// absent only if Bento recognizes everything there.
    static func visibility(of identifier: String, items: [(String?, CGRect?)],
                           menuBars: [CGRect], notches: [CGRect]) -> Visibility {
        let items = items.map { ($0.0?.lowercased(), $0.1) }
        let matches = items.filter { $0.0 == identifier }
        guard matches.count <= 1 else { return .unknown }
        let known = otherItems.union(Icon.allCases.map(\.identifier))
        let complete = items.contains { $0.0 == clock } && items.allSatisfy { item in
            item.0.map { known.contains($0) || $0.hasPrefix("live-activity-pill-") } ?? false
        }
        let notShowing = complete ? Visibility.absent : .unknown
        guard let match = matches.first else { return notShowing }
        guard let frame = match.1, !frame.isEmpty, !frame.isInfinite,
              [frame.minX, frame.minY, frame.width, frame.height].allSatisfy(\.isFinite),
              !menuBars.isEmpty else { return .unknown }
        // An item can be a point taller than the menu bar, so its middle decides.
        let inBar = menuBars.contains {
            $0.minX <= frame.minX && frame.maxX <= $0.maxX && $0.minY <= frame.midY && frame.midY <= $0.maxY
        }
        return inBar && !notches.contains { $0.intersects(frame) } ? .showing : notShowing
    }

    struct SettingsPage {
        let name: String
        /// macOS 26 renamed the page but kept its identifier.
        let url = URL(string: "x-apple.systempreferences:com.apple.ControlCenter-Settings.extension")!
        init(majorVersion: Int) { name = majorVersion >= 26 ? "Menu Bar" : "Control Center" }

        func open(using opener: (URL) -> Bool) -> String? {
            opener(url) ? nil : "Open System Settings › \(name)."
        }
    }
}
