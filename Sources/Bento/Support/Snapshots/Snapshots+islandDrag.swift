// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

#if BENTO_DEVELOPMENT
import SwiftUI

extension SnapshotCatalog {
    @MainActor static var islandDrag: [Entry] {
        [false, true].map { media in
            Entry(media ? "island-drag-image" : "island-drag-folder", width: 400, height: 110) {
                let geometry = NotchGeometry(screen: CGRect(x: 0, y: 0, width: 1470, height: 956),
                                             safeAreaTop: 32, cameraWidth: 180)
                let service = NotchService.snapshot(geometry: geometry, modules: [.files], dropHint: true, mediaDrop: media)
                return AnyView(NotchView(service: service)
                    .frame(width: service.surfaceSize.width, height: service.surfaceSize.height)
                    .background(NotchShape.island(height: service.surfaceSize.height, geometry: geometry).fill(.black))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top))
            }
        }
    }
}
#endif
