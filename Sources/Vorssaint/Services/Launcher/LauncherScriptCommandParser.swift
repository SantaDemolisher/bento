// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// Raycast Script Commands, read from folders the person adds in Settings.
/// The metadata (`# @raycast.title`, `mode`, `argument1…3`, `icon`,
/// `packageName`, `refreshTime`, `needsConfirmation`, `currentDirectoryPath`,
/// `description`) is read the same way Raycast reads it, so an existing
/// script folder works unchanged.
struct LauncherScriptCommand: Equatable {
    enum Mode: String, Equatable { case silent, compact, fullOutput, inline }

    struct Argument: Equatable {
        let placeholder: String
        let isOptional: Bool
        let isSecure: Bool
    }

    let path: String
    let title: String
    let mode: Mode
    let packageName: String?
    let icon: String?
    let arguments: [Argument]
    let refreshSeconds: TimeInterval?
    let needsConfirmation: Bool
    let currentDirectory: String?
    let description: String?
}

enum LauncherScriptCommandParser {
    /// Nil unless the file declares at least a title and a mode.
    static func parse(_ contents: String, path: String) -> LauncherScriptCommand? {
        var fields: [String: String] = [:]
        for raw in contents.split(whereSeparator: \.isNewline).prefix(80) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard let marker = line.range(of: "@raycast.") else { continue }
            let prefix = line[..<marker.lowerBound].trimmingCharacters(in: .whitespaces)
            guard ["#", "//", "--", ";", "%", "'", "*", "/*"].contains(prefix) || prefix.isEmpty else { continue }
            let rest = line[marker.upperBound...]
            guard let space = rest.firstIndex(where: { $0 == " " || $0 == "\t" }) else { continue }
            let key = String(rest[..<space])
            let value = rest[space...].trimmingCharacters(in: .whitespaces)
            if fields[key] == nil { fields[key] = value }
        }
        guard let title = fields["title"], !title.isEmpty,
              let mode = fields["mode"].flatMap(LauncherScriptCommand.Mode.init(rawValue:)) else { return nil }
        let arguments = (1...3).compactMap { index in fields["argument\(index)"].flatMap(argument) }
        return LauncherScriptCommand(
            path: path, title: title, mode: mode,
            packageName: fields["packageName"], icon: fields["icon"],
            arguments: arguments,
            refreshSeconds: fields["refreshTime"].flatMap(duration),
            needsConfirmation: fields["needsConfirmation"] == "true",
            currentDirectory: fields["currentDirectoryPath"],
            description: fields["description"])
    }

    /// `{ "type": "text", "placeholder": "Query", "optional": true }`
    static func argument(_ json: String) -> LauncherScriptCommand.Argument? {
        guard let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let type = (object["type"] as? String) ?? "text"
        return LauncherScriptCommand.Argument(
            placeholder: (object["placeholder"] as? String) ?? "Argument",
            isOptional: (object["optional"] as? Bool) ?? false,
            isSecure: type == "password" || (object["secure"] as? Bool) == true)
    }

    /// "10s", "5m", "1h", "1d"; Raycast's floor for inline refresh is 10 s.
    static func duration(_ text: String) -> TimeInterval? {
        let trimmed = text.trimmingCharacters(in: .whitespaces).lowercased()
        guard let unit = trimmed.last, let value = Double(trimmed.dropLast()) else { return nil }
        let seconds: Double
        switch unit {
        case "s": seconds = value
        case "m": seconds = value * 60
        case "h": seconds = value * 3600
        case "d": seconds = value * 86_400
        default: return nil
        }
        return max(10, seconds)
    }

    /// How to run a file that may not be executable, by its extension.
    static func launch(for path: String) -> (executable: String, arguments: [String]) {
        switch (path as NSString).pathExtension.lowercased() {
        case "sh", "bash": return ("/bin/bash", [path])
        case "zsh": return ("/bin/zsh", [path])
        case "py": return ("/usr/bin/env", ["python3", path])
        case "rb": return ("/usr/bin/env", ["ruby", path])
        case "js": return ("/usr/bin/env", ["node", path])
        case "swift": return ("/usr/bin/env", ["swift", path])
        case "applescript", "scpt": return ("/usr/bin/osascript", [path])
        case "php": return ("/usr/bin/env", ["php", path])
        default: return (path, [])
        }
    }

    /// Terminal colour codes have no place in a text view.
    static func strippingANSI(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{1B}\\[[0-9;?]*[ -/]*[@-~]", with: "", options: .regularExpression)
    }

    /// The last non-empty line, which is what compact, silent and inline show.
    static func lastLine(_ text: String) -> String {
        strippingANSI(text).split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .last(where: { !$0.isEmpty }) ?? ""
    }
}
