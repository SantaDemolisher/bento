// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

#if VORSSAINT_DEVELOPMENT
import SwiftUI

/// ws/home views for `--render-snapshots`. Only ws/home edits this file.
extension SnapshotCatalog {
    @MainActor static var home: [Entry] {
        [
            Entry("home-settings", width: 670, height: 420) {
                AnyView(HomeRoutineSettings().padding(22).frame(maxHeight: .infinity, alignment: .top))
            },
            Entry("home-routine-editor", width: 590, height: 460) {
                AnyView(HomeRoutineEditor(routine: HomeRoutine.lightsOut, snapshot: nil) { _ in })
            },
            Entry("home-autoclicker", width: 650, height: 415) {
                AnyView(AutoClickerSettings().padding(22).frame(maxHeight: .infinity, alignment: .top))
            },
            Entry("home-panel", width: 390, height: 160) {
                UserDefaults.standard.register(defaults: [
                    AppFeature.homeRoutines.availabilityKey: true,
                    AppFeature.autoClicker.availabilityKey: true
                ])
                return AnyView(HomeSection(collapsible: false).padding(12).frame(maxHeight: .infinity, alignment: .top))
            }
        ]
    }
}
#endif
