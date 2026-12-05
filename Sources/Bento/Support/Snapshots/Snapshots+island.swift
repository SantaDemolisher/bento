// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

#if BENTO_DEVELOPMENT
import SwiftUI

extension SnapshotCatalog {
    @MainActor static var island: [Entry] {
        [
            Entry("island-controls", width: 760, height: 318) {
                UserDefaults.standard.register(defaults: Defaults.registeredDefaults)
                UserDefaults.standard.register(defaults: AppFeature.availabilityDefaults)
                UserDefaults.standard.register(defaults: [
                    AppFeature.keepAwake.availabilityKey: true,
                    AppFeature.notchCalendar.availabilityKey: true,
                    AppFeature.notchTimer.availabilityKey: true,
                ])
                var geometry = islandGeometry
                geometry.sectionsButtonInRow = true
                return islandSnapshot(.snapshot(geometry: geometry, modules: islandModules))
            },
            Entry("island-sections", width: 760, height: 350) {
                islandSnapshot(.snapshot(geometry: islandGeometry, modules: islandModules, sections: true))
            },
            Entry("island-connection", width: 680, height: 76) {
                let notice = NotchNotice(event: .accessory, title: "Connected", detail: "Studio Headphones",
                                        symbol: "headphones")
                return islandSnapshot(.snapshot(geometry: islandGeometry, notice: notice))
            },
            Entry("island-notification", width: 680, height: 76) {
                let content = NotchNotificationContent(app: "Calendar", title: "Design review", subtitle: "",
                                                       body: "Starts in 10 minutes in the second-floor meeting room.")
                let notice = NotchNotice(event: .systemNotification, title: content.compactTitle,
                                        detail: content.compactDetail, symbol: "calendar", notification: content)
                return islandSnapshot(.snapshot(geometry: islandGeometry, notice: notice))
            },
            Entry("island-song", width: 680, height: 76) {
                var base = islandGeometry
                base.compactSideRoom = 220
                let geometry = base.compactMusicGeometry
                let song = RadialNowPlayingSnapshot(title: "Last Train to the Coast", artist: "Meridian",
                                                  album: nil, artworkData: nil, appBundleIdentifier: nil, appPID: nil)
                let playback = NotchPlayback(track: song, isPlaying: true, elapsed: 48, duration: 204,
                                             rate: 1, sampledAt: Date(), canSeek: true)
                let wing = NotchMusicStripLayout.namedWing(title: song.title, artist: song.artist,
                                                           geometry: geometry, room: 220)
                let snapshot = NotchCompactMusicSnapshot(playback: playback, artwork: nil,
                                                         tint: nil, geometry: geometry, namedWing: wing)
                let size = CGSize(width: geometry.compactActivityCameraGap + 2 * (wing ?? geometry.compactActivityWingWidth),
                                  height: geometry.stripHeight)
                return islandStage(size: size, geometry: geometry) {
                    NotchMusicStrip(service: .snapshot(geometry: base), snapshot: snapshot)
                }
            },
        ]
    }

    private static var islandGeometry: NotchGeometry {
        NotchGeometry(screen: CGRect(x: 0, y: 0, width: 1470, height: 956),
                      safeAreaTop: 32, cameraWidth: 180, layout: .spacious, menuBarHeight: 32)
    }

    private static let islandModules: [NotchModule] = [
        .controls, .music, .calendar, .timer, .files, .clipboard, .captures, .system
    ]

    @MainActor private static func islandSnapshot(_ service: NotchService) -> AnyView {
        islandStage(size: service.surfaceSize, geometry: service.geometry) {
            NotchView(service: service)
        }
    }

    @MainActor private static func islandStage(size: CGSize, geometry: NotchGeometry,
                                              @ViewBuilder content: () -> some View) -> AnyView {
        return AnyView(
            ZStack(alignment: .top) {
                Rectangle().fill(.primary.opacity(0.08)).frame(height: geometry.menuBarHeight)
                content()
                    .frame(width: size.width, height: size.height)
                    .foregroundStyle(.white)
                    .background(NotchShape.island(height: size.height, geometry: geometry).fill(.black))
                    .environment(\.notchSettingsPreview, true)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        )
    }
}
#endif
