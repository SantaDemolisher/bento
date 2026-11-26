// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// The Lights Out dock topology. The light bar draws power without
/// enumerating. Read both halves of a USB 3 port before switching it.
enum HomeDockLight {
    struct Ports: Equatable, Sendable {
        let hub: String
        let number: Int
    }

    private static let candidates: [(hub: String, companion: String?, ports: [Int])] = [
        ("2-1.3", nil, [2, 3, 4]),
        ("2-1.2", "2-2.2", [1, 4])
    ]

    static func powerOffEmpty() -> [Ports] {
        var switched: [Ports] = []
        for candidate in candidates {
            let hubs = [candidate.hub] + [candidate.companion].compactMap { $0 }
            let states = hubs.map { command(["-e", "-l", $0]) }
            for port in candidate.ports {
                guard states.allSatisfy({ isEmptyAndPowered(port, in: $0) }) else { continue }
                let location = Ports(hub: candidate.hub, number: port)
                if change(location, on: false) { switched.append(location) }
            }
        }
        return switched
    }

    static func powerOn(_ ports: [Ports]) -> [Ports] {
        ports.filter { !change($0, on: true) }
    }

    static func isEmptyAndPowered(_ port: Int, in output: String) -> Bool {
        let lines = output.split(whereSeparator: \.isNewline).filter {
            $0.trimmingCharacters(in: .whitespaces).hasPrefix("Port \(port):")
        }
        guard lines.count == 1, let line = lines.first else { return false }
        let words = Set(line.lowercased().split(whereSeparator: \.isWhitespace))
        return words.contains("power") && !words.contains("connect")
    }

    private static func change(_ ports: Ports, on: Bool) -> Bool {
        let output = command(["-l", ports.hub, "-p", String(ports.number), "-a", on ? "on" : "off"])
        guard let newStatus = output.range(of: "New status", options: [.caseInsensitive, .backwards]) else { return false }
        let final = String(output[newStatus.lowerBound...])
        if on {
            return final.split(whereSeparator: \.isNewline).contains {
                $0.contains("Port \(ports.number):") && $0.split(whereSeparator: \.isWhitespace).contains("power")
            }
        }
        return final.split(whereSeparator: \.isNewline).contains {
            $0.contains("Port \(ports.number):") && $0.split(whereSeparator: \.isWhitespace).contains("off")
        }
    }

    private static func command(_ arguments: [String]) -> String {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/opt/homebrew/bin/uhubctl")
        process.arguments = arguments
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return "" }
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return process.terminationStatus == 0 ? String(decoding: output, as: UTF8.self) : ""
    }
}
