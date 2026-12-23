// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

#if BENTO_DEVELOPMENT
import AppKit
import SwiftUI

/// ws/compact views for `--render-snapshots`. Only ws/compact edits this file.
/// Each entry shows only the listed tabs, so the navigation can be judged at
/// several sizes; nothing here writes preferences.
extension SnapshotCatalog {
    @MainActor static var compact: [Entry] {
        [
            panel("compact-nav-starter",
                  [.overview, .power, .wifi, .bluetooth, .mixer, .system, .utilities]),
            panel("compact-nav-five", [.overview, .power, .wifi, .system, .utilities]),
            panel("compact-nav-owner-new",
                  [.overview, .today, .mixer, .wifi, .bluetooth, .power, .brightness, .home, .system,
                   .network, .disk, .fanControl, .utilities, .wallpaper]),
            panel("compact-nav-full",
                  [.overview, .today, .focus, .keepAwake, .mixer, .wifi, .bluetooth, .power, .brightness,
                   .home, .utilities, .controls, .toggles, .wallpaper, .system, .network, .disk, .fanControl]),
            // Groups of three, four, two and four.
            panel("compact-nav-thirteen",
                  [.overview, .today, .weather, .mixer, .wifi, .bluetooth, .power, .home, .utilities,
                   .system, .network, .disk, .fanControl]),
            // Four whole groups of four: they keep their own rows.
            panel("compact-nav-grouped",
                  [.overview, .today, .focus, .keepAwake, .mixer, .wifi, .bluetooth, .power,
                   .utilities, .controls, .toggles, .wallpaper, .system, .network, .disk, .fanControl]),
        ]
    }

    @MainActor private static func panel(_ name: String, _ shown: [PanelSectionID]) -> Entry {
        Entry(name, width: PanelMetrics.panelWidth + 16, height: 640) {
            AnyView(MenuPanelView(overviewFixture: RefineSnapshotFixtures.rows, navigationFixture: shown)
                .padding(8))
        }
    }
}
#endif
