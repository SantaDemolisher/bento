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
            pad("notes-pad-dropdown", NotesSnapshotFixtures.plan),
            pad("notes-pad-long", NotesSnapshotFixtures.recipe),
            pad("notes-pad-empty", ""),
            Entry("notes-pad-floating", width: 380, height: 420) {
                ScratchpadService.shared.showForSnapshot(NotesSnapshotFixtures.pads(NotesSnapshotFixtures.plan))
                return AnyView(ScratchpadView())
            },
            Entry("notes-pad-island", width: 420, height: 320) {
                AnyView(VStack(spacing: 6) {
                    ScratchpadFormatBar(style: .island).frame(height: 28)
                    PlainTextEditor(text: .constant(NotesSnapshotFixtures.recipe), textColor: .white,
                                    textContainerInset: NSSize(width: 6, height: 6), rendersMarkdown: true)
                        .modifier(NotchControlSurface(cornerRadius: 12, interactive: false))
                }
                .padding(12).background(.black).environment(\.colorScheme, .dark))
            },
        ]
    }

    @MainActor private static func pad(_ name: String, _ text: String) -> Entry {
        let size = ScratchpadView.dropdownSize
        return Entry(name, width: size.width, height: size.height) {
            ScratchpadService.shared.showForSnapshot(NotesSnapshotFixtures.pads(text))
            return AnyView(ScratchpadView(host: .dropdown, dropdownEditor: NotesSnapshotFixtures.editor))
        }
    }
}

@MainActor
enum NotesSnapshotFixtures {
    /// Kept for the whole run, since the view only borrows it.
    static let editor = ScratchpadStatusController.Editor()

    static func pads(_ text: String) -> ScratchpadDocument {
        var document = ScratchpadDocument.initial(defaultName: "Scratchpad", text: text)
        for name in ["Groceries", "Ideas"] {
            document.pads.append(ScratchpadPad(id: UUID(), name: name, text: "", modifiedAt: nil))
        }
        document.pads[0].name = "Launch week"
        return document
    }

    static let plan = """
    # Launch week
    Ship on **Thursday**, keep it *quiet* until <u>noon</u>.

    ## To do
    - [x] Record the demo
    - [ ] Send Mira the ~~old~~ new screenshots before the call so she can check the wording
    - [ ] Update the [press page](https://example.com/press)

    1. Freeze the branch
    2. Run `make release`
       - watch the build
         - then the logs
    3. Post the notes

    > Slow is smooth, and smooth is fast.
    """

    static let recipe = """
    ### Sourdough
    - 500 g flour
    - 350 g water, *lukewarm*
      - or 330 g for an **open** crumb
    - 10 g salt

    ```swift
    let hydration = 350.0 / 500
    print(hydration)
    ```

    ---
    > Fold every 30 minutes.
    > - [ ] first fold
    > - [x] second fold

    See https://example.com/bread or ask **Jo**
    """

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
