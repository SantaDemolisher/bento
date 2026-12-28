// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import SwiftUI

/// The bar as its own window shows it. It says how tall it is in the pass
/// that works that out, so the window takes the new size before anything is
/// laid out in it. Left to the window's constraints, every key laid the whole
/// bar out twice.
struct CommandBarPanelContent: View {
    var presentation: CommandBarPresentation?
    let resized: (CGFloat) -> Void

    var body: some View {
        CommandBarView(presentation: presentation)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { resized($0) }
            .frame(maxHeight: .infinity, alignment: .top)
    }

    /// The window's content, which never sizes the window by itself.
    static func host(presentation: CommandBarPresentation? = nil,
                     resized: @escaping (CGFloat) -> Void) -> NSHostingController<CommandBarPanelContent> {
        let host = NSHostingController(rootView: CommandBarPanelContent(presentation: presentation, resized: resized))
        host.sizingOptions = []
        return host
    }
}
