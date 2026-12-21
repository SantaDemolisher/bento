// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

#if BENTO_DEVELOPMENT
import AppKit
import SwiftUI

/// ws/notes views for `--render-snapshots`. Only ws/notes edits this file.
extension SnapshotCatalog {
    @MainActor static var notes: [Entry] {
        [
            Entry("notes-weather-dropdown", width: WeatherView.dropdownWidth, height: 470) {
                AnyView(NotesSnapshotFixtures.weather(context: .dropdown, width: WeatherView.dropdownWidth - 24)
                    .padding(12).frame(maxHeight: .infinity, alignment: .top))
            },
            Entry("notes-weather-tab", width: PanelMetrics.panelWidth, height: 470) {
                AnyView(PanelSection(.weather, title: "Weather", collapsible: false) {
                    NotesSnapshotFixtures.weather(context: .panel, width: PanelMetrics.contentWidth)
                }
                .padding(12).frame(maxHeight: .infinity, alignment: .top))
            },
            Entry("notes-weather-empty", width: WeatherView.dropdownWidth, height: 400) {
                AnyView(VStack(spacing: 14) {
                    WeatherView(width: 320, context: .dropdown, nowOverride: MenubarSnapshotFixtures.now,
                                statusOverride: .failed("offline"))
                    WeatherView(width: 320, context: .dropdown, nowOverride: MenubarSnapshotFixtures.now,
                                statusOverride: .loading)
                }
                .padding(12).frame(maxHeight: .infinity, alignment: .top))
            },
            Entry("notes-overview-separate", width: PanelMetrics.panelWidth + 16, height: 640) {
                AnyView(MenuPanelView(overviewFixture: RefineSnapshotFixtures.rows,
                                      navigationFixture: [.overview, .today, .weather, .focus, .mixer, .wifi, .bluetooth,
                                                          .power, .home, .system, .utilities])
                    .padding(8))
            },
        ]
    }
}

@MainActor
enum NotesSnapshotFixtures {
    static func weather(context: WeatherView.Context, width: CGFloat) -> WeatherView {
        WeatherView(width: width, context: context, nowOverride: MenubarSnapshotFixtures.now, snapshotOverride: forecast)
    }

    static var forecast: WeatherSnapshot {
        var snapshot = MenubarSnapshotFixtures.weather
        let chances: [Double?] = [70, 5, 25, 60, 10]
        for index in snapshot.days.indices {
            snapshot.days[index].precipitationProbability = chances[index % chances.count]
            snapshot.days[index].sunrise = MenubarSnapshotFixtures.at(index, 6, 58)
            snapshot.days[index].sunset = MenubarSnapshotFixtures.at(index, 16, 31)
        }
        return snapshot
    }
}
#endif
