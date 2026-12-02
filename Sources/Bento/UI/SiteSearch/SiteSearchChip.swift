// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import SwiftUI

extension ColorValue {
    var swiftUIColor: Color { Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha) }
}

/// The site a launcher search is narrowed to, in the site's own colour:
/// the same capsule the bar's other field chips wear.
struct SiteSearchChip: View {
    let site: LauncherSiteSearch

    var body: some View {
        let tint = site.color.swiftUIColor
        Label(site.name, systemImage: site.symbolName)
            .labelStyle(.titleAndIcon)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(tint)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(tint.opacity(0.16)))
            .transition(.scale(scale: 0.85).combined(with: .opacity))
            .accessibilityLabel(String(format: SiteSearchStrings.current.searchFormat, site.name))
    }
}
