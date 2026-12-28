// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

#if BENTO_DEVELOPMENT
import SwiftUI

/// The closed capsule in each kind of menu bar, including the ones this Mac
/// is not set to show: the see-through bar without Reduce Transparency is
/// stood in for by a wallpaper with the bar's tint over it.
extension SnapshotCatalog {
    @MainActor static var islandBar: [Entry] {
        [
            Entry("islandbar-before", width: 640, height: 200) { bars(blends: false) },
            Entry("islandbar-after", width: 640, height: 200) { bars(blends: true) },
        ]
    }

    private static let geometry = NotchGeometry(screen: CGRect(x: 0, y: 0, width: 2560, height: 1440), safeAreaTop: 0,
                                                cameraWidth: 0, layout: .spacious, menuBarHeight: 30, silhouette: .capsule)

    @MainActor private static func bars(blends: Bool) -> AnyView {
        let dusk = LinearGradient(colors: [.indigo, .purple, .orange], startPoint: .leading, endPoint: .trailing)
        let day = LinearGradient(colors: [.cyan.opacity(0.5), .white, .yellow.opacity(0.4)], startPoint: .leading, endPoint: .trailing)
        return AnyView(VStack(spacing: 0) {
            bar(Color(white: 0.125), blends: blends, dark: true)
            bar(dusk.overlay(.black.opacity(0.25)), blends: blends, dark: true)
            bar(Color(white: 0.93), blends: blends, dark: false)
            bar(day.overlay(.white.opacity(0.25)), blends: blends, dark: false)
        })
    }

    /// Empty, with a notice, and empty under the pointer.
    @MainActor private static func bar(_ backing: some View, blends: Bool, dark: Bool) -> some View {
        let notice = NotchNotice(event: .timer, title: "14:32", detail: "Focus", symbol: "timer")
        let service = NotchService.snapshot(geometry: geometry, notice: notice)
        let rest = geometry.restingSize(showsContent: false), size = service.capsuleNoticeSurface(notice)
        func look(_ isEmpty: Bool, _ hovered: Bool) -> NotchRestingLook {
            blends ? .resolve(surroundings: .filledBar, isEmpty: isEmpty, hovered: hovered, floats: true,
                              darkBar: dark, increasedContrast: false) : .solid
        }
        return VStack(spacing: 0) {
            HStack(spacing: 30) {
                capsule(look(true, false), size: rest)
                capsule(look(false, false), size: size)
                    .overlay { NotchCapsuleNoticeView(notice: notice, geometry: geometry, size: size) }
                capsule(look(true, true), size: rest)
            }
            .frame(maxWidth: .infinity).frame(height: 30).background(backing)
            Color(white: 0.97).frame(height: 20)
        }
    }

    private static func capsule(_ look: NotchRestingLook, size: CGSize) -> some View {
        NotchShape.island(height: size.height, geometry: geometry)
            .fill(Color(white: look.fill.white, opacity: look.fill.alpha))
            .frame(width: size.width, height: size.height)
    }
}
#endif
