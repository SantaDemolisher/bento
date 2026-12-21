// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

#if BENTO_DEVELOPMENT
import SwiftUI

/// ws/home views for `--render-snapshots`. Only ws/home edits this file.
extension SnapshotCatalog {
    @MainActor static var home: [Entry] {
        [
            Entry("home-settings", width: 670, height: 420) {
                AnyView(HomeRoutineSettings().padding(22).frame(maxHeight: .infinity, alignment: .top))
            },
            Entry("home-routine-editor", width: 590, height: 460) {
                AnyView(HomeRoutineEditor(routine: HomeRoutine.lightsOut, snapshot: nil,
                                          previewDevices: HomeDevicePresence(checked: true, galaxyKeyboard: true,
                                                                             mouse: true, dockLight: true)) { _ in })
            },
            // Bento: automation — a routine whose mouse and dock aren't connected.
            Entry("home-routine-missing-device", width: 590, height: 460) {
                AnyView(HomeRoutineEditor(routine: HomeRoutine.lightsOut, snapshot: nil,
                                          previewDevices: HomeDevicePresence(checked: true,
                                                                             macKeyboardBacklight: true)) { _ in })
            },
            Entry("home-routine-automation", width: 590, height: 460) {
                var shortcut = HomeRoutine.Step.new(.shortcut)
                shortcut.argument = "Goodnight Scene"
                var webhook = HomeRoutine.Step.new(.webhook)
                webhook.argument = "https://homeassistant.local:8123/api/webhook/lights-out"
                webhook.body = #"{"room": "office"}"#
                return AnyView(HomeRoutineEditor(routine: HomeRoutine(title: "Goodnight", steps: [shortcut, webhook]),
                                                 snapshot: nil, previewDevices: HomeDevicePresence(checked: true),
                                                 previewShortcuts: ["Goodnight Scene", "Office Lights On"]) { _ in })
            },
            Entry("home-routine-automation-more", width: 590, height: 460) {
                var script = HomeRoutine.Step.new(.script)
                script.argument = "curl -fsS http://nas.local/sleep"
                var link = HomeRoutine.Step.new(.openURL)
                link.argument = "home://"
                var badHook = HomeRoutine.Step.new(.webhook)
                badHook.method = HomeWebhook.Method.get.rawValue
                badHook.argument = "ftp://example.com/hook"
                let steps = [HomeRoutine.Step.new(.wait), badHook, script, link]
                return AnyView(HomeRoutineEditor(routine: HomeRoutine(title: "Goodnight", steps: steps),
                                                 snapshot: nil, previewDevices: HomeDevicePresence(checked: true),
                                                 previewShortcuts: []) { _ in })
            },
            // Bento: cues — playlist buttons, the Alexa step and the dock light test.
            Entry("home-playlist-sheet", width: 440, height: 330) {
                AnyView(HomePlaylistSheet(link: "https://open.spotify.com/playlist/37i9dQZF1DWZqd5JICZI0u",
                                          name: "Wind Down") { _ in })
            },
            Entry("home-playlist-sheet-problem", width: 440, height: 350) {
                AnyView(HomePlaylistSheet(link: "https://", name: "") { _ in })
            },
            Entry("home-routine-cues", width: 590, height: 460) {
                var music = HomeRoutine.Step.new(.playMusic)
                music.argument = "https://open.spotify.com/playlist/37i9dQZF1DWZqd5JICZI0u"
                var alexa = HomeRoutine.Step.new(.askAlexa)
                alexa.argument = "play rain sounds"
                return AnyView(HomeRoutineEditor(routine: HomeRoutine(title: "Wind Down", steps: [music, alexa]),
                                                 snapshot: nil, previewDevices: HomeDevicePresence(checked: true)) { _ in })
            },
            Entry("home-dock-light-test", width: 520, height: 330) {
                AnyView(VStack(alignment: .leading, spacing: 18) {
                    HomeDockLightTest()
                    HomeDockLightTest(phase: .asking)
                    HomeDockLightTest(phase: .works)
                    HomeDockLightTest(phase: .stayedOn)
                    HomeDockLightTest(phase: .unavailable)
                }.padding(22).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading))
            },
            Entry("home-night-switch", width: 590, height: 460) {
                AnyView(HomeRoutineEditor(routine: HomeRoutine.template(.nightSwitch), snapshot: nil) { _ in })
            },
            Entry("home-hue-room", width: 560, height: 145) {
                let fixture = Data(#"""
                [
                  {"type":"room","id":"room","metadata":{"name":"Living Room"},"services":[{"rid":"lights","rtype":"grouped_light"}]},
                  {"type":"grouped_light","id":"lights","on":{"on":true},"dimming":{"brightness":62}},
                  {"type":"scene","id":"scene","metadata":{"name":"Evening"},"group":{"rid":"room","rtype":"room"}}
                ]
                """#.utf8)
                let resources = (try? JSONDecoder().decode([HueResource].self, from: fixture)) ?? []
                let snapshot = HueSnapshot(resources: resources)
                return AnyView(SettingsCard {
                    if let room = snapshot.rooms.first {
                        HueRoomControls(room: room, light: snapshot.light(for: room),
                                        scenes: snapshot.scenes, supportsColor: true)
                    }
                }.padding(22).frame(maxHeight: .infinity, alignment: .top))
            },
            Entry("home-autoclicker", width: 650, height: 430) {
                AnyView(AutoClickerSettings().padding(22).frame(maxHeight: .infinity, alignment: .top))
            },
            Entry("home-display-controls", width: 640, height: 220) {
                let mode = DisplayModeChoice(width: 2560, height: 1440, pixelWidth: 5120, pixelHeight: 2880, refreshHz: 60)
                let native = DisplayModeChoice(width: 3840, height: 2160, pixelWidth: 3840, pixelHeight: 2160, refreshHz: 60)
                let display = BrightnessDisplay(id: 0, name: "External Display", isBuiltIn: false,
                                                method: .software, isActive: true, brightness: 0.65, readable: true)
                return AnyView(SettingsCard(title: display.name) {
                    DisplayExtrasControls(display: display, example: .init(
                        current: mode, modes: [mode, native],
                        presets: [DisplayPreset(name: "Evening", brightness: 0.55, mode: mode)]))
                }.padding(22).frame(maxHeight: .infinity, alignment: .top))
            },
            Entry("home-radial-triggers", width: 620, height: 180) {
                AnyView(SettingsCard(title: "Profile Triggers") {
                    RadialAppTriggerControls(applicationID: .constant("com.apple.finder"),
                                             swipe: .constant(.up), behavior: .constant(.sequence))
                }.padding(22).frame(maxHeight: .infinity, alignment: .top))
            },
            Entry("home-radial-applescript", width: 620, height: 230) {
                AnyView(SettingsCard(title: "AppleScript") {
                    RadialAppleScriptEditor(source: .constant("tell application \"Finder\"\n    activate\nend tell"))
                }.padding(22).frame(maxHeight: .infinity, alignment: .top))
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
