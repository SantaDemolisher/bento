// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

#if VORSSAINT_DEVELOPMENT
import SwiftUI

/// ws/polish views for `--render-snapshots`: the pages the final design pass
/// added (Set Up Bento, About).
extension SnapshotCatalog {
    @MainActor static var polish: [Entry] {
        [
            Entry("polish-setup", width: 700, height: 1500) {
                AnyView(SetupChecklistSettings())
            },
            Entry("polish-about", width: 700, height: 460) {
                AnyView(AboutSettings())
            },
        ]
    }
}
#endif
