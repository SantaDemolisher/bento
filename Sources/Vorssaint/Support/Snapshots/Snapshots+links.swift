// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

#if VORSSAINT_DEVELOPMENT
import AppKit
import SwiftUI

/// ws/settingslinks views for `--render-snapshots`. Only ws/settingslinks edits this file.
extension SnapshotCatalog {
    @MainActor static var links: [Entry] {
        [
            Entry("links-surface-header", width: 420, height: 120) {
                AnyView(SettingsLinkSnapshotFixtures.header)
            },
        ]
    }
}

@MainActor
enum SettingsLinkSnapshotFixtures {
    /// The slim header a surface without its own gets, with its new gear.
    static var header: some View {
        let context = BentoSurfaceContext(style: .dropdown, popOut: {}, dockBack: nil, close: {}, openSettings: {})
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("Recall").font(.headline)
                Spacer()
                BentoSurfaceSettingsButton()
                BentoPopOutButton()
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)
            .padding(.bottom, 6)
            Divider()
            Spacer()
        }
        .environment(\.bentoSurface, context)
        .panelGlassSurface()
    }
}
#endif
