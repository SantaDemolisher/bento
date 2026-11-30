// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

#if VORSSAINT_DEVELOPMENT
import SwiftUI

extension SnapshotCatalog {
    @MainActor static var bugmenu: [Entry] {
        [Entry("bugmenu-crowded-agent-strip", width: 300, height: 56) {
            AnyView(HStack(spacing: 0) {
                NotchAgentGlyphRow(providers: AgentProvider.allCases, height: 28, availableWidth: 38)
                    .padding(.leading, 6)
                    .frame(width: 44, alignment: .leading)
                Color.clear.frame(width: 185)
                Text("12:34").font(.system(size: 11).monospacedDigit()).foregroundStyle(.white)
                    .frame(width: 44)
            }
            .frame(height: 28)
            .background(.black, in: RoundedRectangle(cornerRadius: 10)))
        }]
    }
}
#endif
