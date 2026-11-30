// SPDX-License-Identifier: GPL-3.0-or-later

import ColorSync
import CoreGraphics
import Foundation

struct DisplayModeChoice: Codable, Hashable, Identifiable {
    let width: Int
    let height: Int
    let pixelWidth: Int
    let pixelHeight: Int
    let refreshHz: Double

    var id: Self { self }
    var isHiDPI: Bool { pixelWidth > width && pixelHeight > height }

    var title: String {
        var parts = ["\(width) × \(height)"]
        if isHiDPI { parts.append("HiDPI") }
        if refreshHz > 0, refreshHz.isFinite {
            parts.append(refreshHz.formatted(.number.precision(.fractionLength(0...2))) + " Hz")
        }
        return parts.joined(separator: " · ")
    }
}

struct DisplayPreset: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    let brightness: Double
    let mode: DisplayModeChoice?

    static func decode(_ data: Data?) -> [String: [DisplayPreset]] {
        guard let data, let presets = try? JSONDecoder().decode([String: SavedPresets].self, from: data)
        else { return [:] }
        return presets.mapValues(\.values)
    }

    /// A saved record that no longer decodes should leave the other displays'
    /// presets readable when the settings UI next edits this dictionary.
    private struct SavedPresets: Decodable {
        let values: [DisplayPreset]

        init(from decoder: Decoder) {
            guard var records = try? decoder.unkeyedContainer() else {
                values = []
                return
            }
            var valid: [DisplayPreset] = []
            var ids = Set<UUID>()
            while !records.isAtEnd, valid.count < 20 {
                guard let record = try? records.superDecoder() else { break }
                guard let preset = try? DisplayPreset(from: record),
                      !preset.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      preset.brightness.isFinite, (0...1).contains(preset.brightness),
                      ids.insert(preset.id).inserted else { continue }
                valid.append(preset)
            }
            values = valid
        }
    }
}

enum DisplayModeSupport {
    static func identity(_ id: CGDirectDisplayID) -> String? {
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return nil }
        return CFUUIDCreateString(nil, uuid) as String
    }

    static func choice(_ mode: CGDisplayMode) -> DisplayModeChoice {
        DisplayModeChoice(width: mode.width, height: mode.height,
                          pixelWidth: mode.pixelWidth, pixelHeight: mode.pixelHeight,
                          refreshHz: (mode.refreshRate * 100).rounded() / 100)
    }

    static func modes(_ display: CGDirectDisplayID) -> [DisplayModeChoice] {
        available(display).map { $0.key }.sorted {
            ($0.width, $0.height, $0.isHiDPI ? 0 : 1, -$0.refreshHz, $0.pixelWidth, $0.pixelHeight)
                < ($1.width, $1.height, $1.isHiDPI ? 0 : 1, -$1.refreshHz, $1.pixelWidth, $1.pixelHeight)
        }
    }

    static func mode(_ choice: DisplayModeChoice, on display: CGDirectDisplayID) -> CGDisplayMode? {
        available(display)[choice]
    }

    private static func available(_ display: CGDirectDisplayID) -> [DisplayModeChoice: CGDisplayMode] {
        let options = [kCGDisplayShowDuplicateLowResolutionModes as String: true] as CFDictionary
        let modes = CGDisplayCopyAllDisplayModes(display, options) as? [CGDisplayMode] ?? []
        var result: [DisplayModeChoice: CGDisplayMode] = [:]
        if let current = CGDisplayCopyDisplayMode(display) { result[choice(current)] = current }
        for mode in modes where mode.isUsableForDesktopGUI() {
            let key = choice(mode)
            if result[key] == nil { result[key] = mode }
        }
        return result
    }

    static func overlayOpacity(_ brightness: Double) -> Double {
        guard brightness.isFinite else { return 0 }
        // Always leave a readable image, so a software-only screen can be
        // brought back using the same slider.
        return min(0.88, max(0, 1 - brightness))
    }
}
