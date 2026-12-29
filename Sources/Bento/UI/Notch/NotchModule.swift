// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import SwiftUI

/// The island's sections. Raw values are saved in its order and its hidden list.
enum NotchModule: String, CaseIterable, Identifiable, PanelOrderItem {
    case controls, mixer, music, clipboard, captures, files, system, tools, calendar, notifications, timer, camera,
         downloads, scratchpad, agents, watch
    var id: String { rawValue }

    private static let entries = Dictionary(uniqueKeysWithValues: allCases.map { ($0, $0.written) })
    private var entry: Entry { Self.entries[self]! }

    var title: String { entry.title }
    var symbol: String { entry.symbol }
    /// Stable across ordering; every destination has a direct key.
    var shortcutKey: String { entry.key }
    /// A color per section, like the icons of System Settings, so a long list
    /// can be scanned by eye.
    var settingsTint: Color { entry.tint }
    var settingsGlyph: Color { self == .scratchpad ? .black.opacity(0.75) : .white }

    func isAvailable(in defaults: UserDefaults = .standard) -> Bool {
        entry.features.isEmpty || entry.features.contains { $0.isAvailable(in: defaults) }
    }

    private struct Entry {
        let title, symbol, key: String
        let tint: Color
        /// Any one of these installed makes the section available; none means it always is.
        let features: [AppFeature]

        init(_ title: String, _ symbol: String, _ key: String, _ tint: Color, _ features: [AppFeature] = []) {
            (self.title, self.symbol, self.key, self.tint, self.features) = (title, symbol, key, tint, features)
        }
    }

    private var written: Entry {
        let text = FeatureStrings.notch, activities = FeatureStrings.notchActivities
        return switch self {
        case .controls: Entry(text.controls, "slider.horizontal.3", "c", .blue)
        // A speaker reads as sound at a glance; faders beside the settings
        // gear looked like a second settings button.
        case .mixer: Entry(L10n.s.mixerSection, "speaker.wave.2", "v", .purple, [.mixer])
        case .music: Entry(FeatureStrings.radialMenu.mediaNowPlaying, "music.note", "m", .pink)
        case .clipboard: Entry(FeatureStrings.clipboard.title, "doc.on.clipboard", "b", .brown, [.clipboardHistory])
        case .captures: Entry(FeatureStrings.recentCaptures.title, "camera.viewfinder", "s", .indigo,
                              [.screenshot, .screenRecorder, .screenOCR, .colorPicker])
        case .files: Entry(text.files, "tray.full", "f", .cyan, [.shelf])
        case .system: Entry(text.system, "gauge.with.dots.needle.50percent", "i", .green,
                            [.monitorCPU, .monitorGPU, .monitorMemory, .monitorNetwork, .monitorDisk, .monitorPower,
                             .fanControl, .connectedDevices])
        // The quick panel's own mark; the grid belongs to the sections button.
        case .tools: Entry(text.tools, AppFeature.quickLauncher.symbolName, "t", .gray, [.quickLauncher])
        case .calendar: Entry(FeatureStrings.notchCalendar.title, "calendar", "a", .red, [.notchCalendar])
        case .notifications: Entry(FeatureStrings.notchNotifications.title, "bell", "n", .orange, [.notchNotifications])
        case .timer: Entry(activities.timer, "timer", "r", .mint, [.notchTimer])
        case .camera: Entry(activities.camera, "web.camera", "w", .teal, [.cameraPreview])
        case .downloads: Entry(FeatureStrings.notchFiles.downloadsTitle, "arrow.down.circle", "d", .blue,
                               [.notchDownloads])
        case .scratchpad: Entry(FeatureStrings.scratchpad.pageTitle, "note.text", "p", .yellow, [.scratchpad])
        case .agents: Entry(FeatureStrings.notchAgents.title, "sparkles", "g",
                            Color(red: 0.85, green: 0.47, blue: 0.34), [.notchAgents])
        case .watch: Entry(FeatureStrings.notchWatch.title, "eye", "o", .purple, [.notchWatch])
        }
    }
}
