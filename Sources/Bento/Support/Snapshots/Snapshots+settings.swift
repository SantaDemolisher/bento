// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

#if BENTO_DEVELOPMENT
import AppKit
import SwiftUI

@MainActor var snapshotOpen = false
@MainActor var snapshotTab: NotchSettingsTab?
@MainActor var snapshotModule: NotchModule?
@MainActor var snapshotTool: ScreenCaptureTool?

extension SnapshotCatalog {
    /// Every switch on, every app list filled, so conditional rows show.
    @MainActor static func prepare(_ on: Bool) {
        snapshotOpen = on
        var values: [String: Any] = [:]
        if on {
            for (key, value) in Defaults.registeredDefaults {
                if value is Bool, CFGetTypeID(value as CFTypeRef) == CFBooleanGetTypeID() { values[key] = true }
                if value is [String], key.hasSuffix("Exceptions") || key.hasSuffix("Apps") || key.hasSuffix("AppBundleIDs") {
                    values[key] = ["com.apple.finder", "com.apple.Safari", "com.apple.mail", "com.example.missing"]
                }
            }
            for key in AppFeature.availabilityDefaults.keys { values[key] = true }
            values[DefaultsKey.selectionActionsExcludedApps] = "com.apple.Safari"
            let combo = GlobalShortcut.commandBarDefault.storageValue
            values[DefaultsKey.textSnippets] = try? JSONEncoder().encode(sampleSnippets)
            values[DefaultsKey.commandBarLinks] = CommandBarLinks.encode(sampleLinks)
            values[DefaultsKey.commandBarAliases] = CommandBarPreferences.encodeAliases(
                ["feature.screenshot": "shot", "app.com.apple.Safari": "saf"])
            values[DefaultsKey.commandBarPins] = CommandBarPreferences.encodePins(["feature.screenshot", "app.com.apple.mail"])
            values[DefaultsKey.commandBarHidden] = CommandBarPreferences.encodeHidden(["feature.clipboard"])
            values[DefaultsKey.commandBarRowShortcuts] = CommandBarRowShortcuts.encode(["feature.screenshot": .commandBarDefault])
            values[DefaultsKey.commandBarFileIgnores] = CommandBarFileSearchSupport.encodeList(["node_modules", "*.o"])
            values[DefaultsKey.mouseButtonShortcuts] = ["4": combo, "3": ""]
            values[DefaultsKey.commandBarASCIILayoutEnabled] = true
        }
        UserDefaults.standard.setVolatileDomain(values, forName: UserDefaults.argumentDomain)
    }

    @MainActor static func page(_ name: String, _ height: CGFloat, width: CGFloat = 760,
                                onOnly: Bool = false,
                                _ view: @escaping @MainActor () -> some View) -> [Entry] {
        [false, true].filter { $0 || !onOnly }.flatMap { on in
            let entry = Entry("\(on ? "on" : "std")-\(name)", width: width, height: height) {
                prepare(on)
                return AnyView(view())
            }
            return [entry]
        }
    }

    static let sampleSnippets = [
        TextSnippet(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, name: "Signature", trigger: ";sig",
                    replacement: "Best,\nSam", folder: "Mail"),
        TextSnippet(id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!, name: "Date", trigger: ";d",
                    replacement: "{date:yyyy-MM-dd}", expansion: .immediate, enabled: false, showsInLibrary: false),
    ]
    static let sampleLinks = [
        CommandBarLink(id: UUID(uuidString: "00000000-0000-0000-0000-000000000003")!, name: "Search docs", kind: .link,
                       destination: "https://example.com/?q={query}"),
        CommandBarLink(id: UUID(uuidString: "00000000-0000-0000-0000-000000000004")!, name: "Build", kind: .script,
                       destination: "/bin/echo", runsWithoutArgument: true),
        CommandBarLink(id: UUID(uuidString: "00000000-0000-0000-0000-000000000005")!, name: "Projects", kind: .place,
                       destination: "/Users/Shared"),
    ]

    @MainActor static var settings: [Entry] {
        var list: [Entry] = []
        let l10n = L10n.shared
        for kind in RadialMenuItem.Kind.allCases {
            let payload = ["tool": RadialMenuTool.allCases.first?.rawValue ?? "", "url": "https://example.com",
                           "quickToggle": "darkMode", "windowLayout": "leftHalf", "delay": "1.5",
                           "shortcut": GlobalShortcut.commandBarDefault.storageValue,
                           "appleScript": "beep", "app": "com.apple.Safari"][kind.rawValue] ?? ""
            list += page("radialeditor-\(kind)", 700, width: 520, onOnly: true) {
                RadialItemEditor(text: FeatureStrings.radialMenu(l10n.language),
                                 item: RadialMenuItem(kind: kind, name: "Sample", payload: payload),
                                 isNew: false, allowsSubmenu: true, openChildren: {}, save: { _ in }, delete: {})
            }
        }
        for (index, link) in sampleLinks.enumerated() {
            list += page("linkeditor-\(index)", 600, width: 520, onOnly: true) {
                CommandBarLinkEditor(draft: link, text: FeatureStrings.commandBar(l10n.language),
                                     common: FeatureStrings.snippets(l10n.language), save: { _ in }, cancel: {})
            }
        }
        for (index, snippet) in sampleSnippets.enumerated() {
            list += page("snippeteditor-\(index)", 700, width: 560, onOnly: true) {
                SnippetEditor(text: FeatureStrings.snippets(l10n.language), snippet: snippet, isNew: index == 1,
                              others: sampleSnippets, save: { _ in }, delete: index == 0 ? {} : nil)
            }
        }
        list += page("datebuilder", 600, width: 460, onOnly: true) {
            DateVariableBuilder(text: FeatureStrings.snippets(l10n.language), cancelLabel: "Cancel",
                                locale: Locale(identifier: "en_US"), initial: nil, confirm: { _ in }, cancel: {})
        }
        for template in ScheduledTask.templates {
            list += page("schedule-\(template.action)-\(template.repeatRule)", 600, width: 520, onOnly: true) {
                ChargeScheduleEditor(task: template, backend: nil, save: { _ in })
            }
        }
        list += page("actionchooser", 900, width: 420, onOnly: true) {
            NotchActionChooser(title: "Add", selected: nil, choose: { _ in })
        }
        list += page("playground", 600, onOnly: true) {
            VStack {
                MonitorToken(symbol: "cpu", title: "CPU", included: .constant(true), options: AnyView(Text("x")), optionsSummary: "2")
                MonitorToken(symbol: "cpu", title: "CPU", included: .constant(false), available: false, large: true)
                DuplicateMenuBarReviewCard()
            }
        }
        list += page("general", 2200) { GeneralSettings() }
        for anchor in [SettingsSectionAnchor.panelConfiguration, .musicBlocking] { list += page("generaltool-\(anchor)", 1500) { GeneralToolSettings(anchor: anchor) } }
        list += page("features", 7000) { FeatureHubSettings() }
        list += page("permissions", 2600) { Form { PermissionsPortalSections(hub: FeatureStrings.hub(l10n.language)) }.formStyle(.grouped) }
        list += page("snippets", 1500) { TextSnippetsSettings() }
        for (index, tab) in NotchSettingsTab.allCases.enumerated() {
            list += page("notch-\(index)", 4200) {
                snapshotTab = tab
                return NotchSettings()
            }
        }
        for module in NotchModule.allCases {
            list += page("notchmodule-\(module.rawValue)", 2200, width: module == .music ? 1200 : 760) {
                snapshotTab = .content; snapshotModule = module
                return NotchSettings()
            }
        }
        list += page("mascot", 3200) { NotchMascotSettings() }
        list += page("radial", 2400) { RadialMenuSettings() }
        list += page("commandbar", 6000) { CommandBarSettings() }
        list += page("appshortcuts", 900) { CommandBarAppShortcutsView() }
        list += page("energy", 3600) { EnergySettings(focus: nil) }
        list += page("monitor", 4600) { MonitorSettings() }
        list += page("mouse", 6500) { MouseSettings() }
        list += page("switcher", 4600) { SwitcherSettings() }
        list += page("dock", 2800) { DockSettings() }
        list += page("debounce", 1500) { KeyboardDebounceSettings() }
        list += page("superkey", 1800) { SuperKeySettings() }
        list += page("cutpaste", 1500) { CutPasteSettings() }
        list += page("autoquit", 1800) { AutoQuitSettings() }
        list += page("quitprotection", 2400) { QuitProtectionSettings() }
        list += page("urlcleaner", 2600) { URLCleanerSettings() }
        list += page("homebrew", 2400) { HomebrewSettings() }
        list += page("appupdates", 1500) { AppUpdatesSettings() }
        list += page("clipboard", 2600) { ClipboardSettings() }
        list += page("quicktools", 4200) { QuickToolsSettings() }
        for tool in ScreenCaptureTool.allCases {
            list += page("capture-\(tool)", 4000) {
                snapshotTool = tool
                SettingsRouter.shared.request(tool.settingsDestination)
                return ScreenCaptureSettings()
            }
        }
        list += page("windowlayout", 5600) { WindowLayoutSettings() }
        list += page("shelf", 2400) { ShelfSettings() }
        list += page("shortcuts", 6500) { ShortcutsSettings() }
        list += page("advanced", 1500) { AdvancedSettings() }
        list += page("about", 900) { AboutSettings() }
        list += page("releasenotes", 1500) { ReleaseNotesSettings() }
        list += page("setup", 3200) { SetupChecklistSettings() }
        list += page("charging", 2200) { ChargingSettings() }
        list += page("whatsapp", 2800) { WhatsAppDownloadsSettings() }
        list += page("agentsessions", 1600) { Form { AgentSessionSettings() }.formStyle(.grouped) }
        list += page("autoclicker", 1200) { AutoClickerSettings() }
        list += page("codex", 700) { Form { CodexAccountsSettings() }.formStyle(.grouped) }
        list += page("claude", 700) { Form { ClaudeAccountSettings() }.formStyle(.grouped) }
        list += page("diskexclusions", 900) { DiskExclusionsList().padding() }
        list += page("updates", 400) { UpdatesView().padding() }
        list += [
            Entry("home-settings", width: 670, height: 420) {
                AnyView(HomeRoutineSettings().padding(22).frame(maxHeight: .infinity, alignment: .top))
            },
            Entry("home-routine-editor", width: 590, height: 460) {
                AnyView(HomeRoutineEditor(routine: HomeRoutine.lightsOut, snapshot: nil,
                                          previewDevices: HomeDevicePresence(checked: true, galaxyKeyboard: true,
                                                                             mouse: true, dockLight: true)) { _ in })
            },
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
            }
        ]
        for (name, phase, left) in [("waiting", HuePairingFlow.Phase.waiting, 21), ("paired", .paired, 0), ("timedout", .timedOut, 0)] {
            list += page("hue-\(name)", 420, width: 520, onOnly: true) {
                HuePairingFlow(host: "192.168.1.20", finish: {}, preview: (phase, left)).padding()
            }
        }
        list += page("home", 900) { HomeRoutineSettings().padding() }
        for action in HomeRoutine.Action.allCases {
            list += page("step-\(action.rawValue)", 460, width: 590, onOnly: true) {
                var step = HomeRoutine.Step.new(action)
                step.argument = "missing"
                return HomeRoutineEditor(routine: HomeRoutine(title: "One", steps: [step]), snapshot: nil,
                                         previewDevices: HomeDevicePresence(checked: true)) { _ in }
            }
        }
        list += page("notchagents", 1600) { Form { NotchAgentsSettingsControls() }.formStyle(.grouped) }
        list += page("panellayout", 1800) { PanelLayoutEditor() }
        return list
    }
}
#endif
