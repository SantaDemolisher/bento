// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import CoreGraphics
import Foundation

struct DuplicateMenuBarReview {
    enum Icon: String, CaseIterable, Identifiable {
        case wifi = "WiFi", bluetooth = "Bluetooth", sound = "Sound", battery = "Battery"
        var id: Self { self }
        var title: String { self == .wifi ? "Wi-Fi" : rawValue }
        var identifier: String { "com.apple.menuextra." + rawValue }
    }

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

    static func showInOnboarding(firstRunMode: Bool, hasOnboarded: Bool, eligible: [Icon]) -> Bool {
        firstRunMode && !hasOnboarded && !eligible.isEmpty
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
    var hasShowingIcons: Bool { eligible.contains { observation[$0] == .showing } }

    static func visibility(of identifier: String, items: [(String?, CGRect?)],
                           menuBars: [CGRect], notches: [CGRect]) -> Visibility {
        let matches = items.filter { $0.0 == identifier }
        guard !items.contains(where: { $0.0 == nil }), matches.count <= 1 else { return .unknown }
        guard let match = matches.first else { return .absent }
        guard let frame = match.1, !frame.isEmpty, !frame.isInfinite,
              [frame.minX, frame.minY, frame.width, frame.height].allSatisfy(\.isFinite),
              !menuBars.isEmpty else { return .unknown }
        return menuBars.contains { $0.contains(frame) } && !notches.contains { $0.intersects(frame) }
            ? .showing : .absent
    }

    struct SettingsPage {
        let name: String
        let url: URL
        init(majorVersion: Int) {
            let modern = majorVersion >= 26
            name = modern ? "Menu Bar" : "Control Center"
            let pane = modern ? "MenuBar" : "ControlCenter"
            url = URL(string: "x-apple.systempreferences:com.apple.\(pane)-Settings.extension")!
        }

        func open(using opener: (URL) -> Bool) -> String? {
            opener(url) ? nil : "Open System Settings › \(name)."
        }
    }
}
