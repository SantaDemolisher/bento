// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// The Lights Out dock topology: a Dell D6000's internal hubs. The light bar
/// draws power without enumerating. Read both halves of a USB 3 port before
/// switching it, and only switch a hub whose location, identity and dock all
/// match, so a port on anyone else's hub is never turned off.
enum HomeDockLight {
    struct Ports: Equatable, Sendable {
        let hub: String
        let number: Int
    }

    struct Hub: Equatable, Sendable {
        let location: String
        /// "vendor:product" as uhubctl prints it.
        let identity: String
    }

    struct Candidate: Equatable, Sendable {
        let hub: Hub
        let companion: Hub?
        let ports: [Int]
    }

    static let candidates: [Candidate] = [
        Candidate(hub: Hub(location: "2-1.3", identity: "05e3:0608"), companion: nil, ports: [2, 3, 4]),
        Candidate(hub: Hub(location: "2-1.2", identity: "05e3:0610"),
                  companion: Hub(location: "2-2.2", identity: "05e3:0620"), ports: [1, 4])
    ]

    /// Devices only a D6000 dock carries: its DisplayLink and Bizlink controllers.
    static let dockSignatures = ["17e9:6006", "06c4:c411"]

    static let toolPaths = ["/opt/homebrew/bin/uhubctl", "/usr/local/bin/uhubctl"]

    static func toolPath(isExecutable: (String) -> Bool = FileManager.default.isExecutableFile(atPath:)) -> String? {
        toolPaths.first(where: isExecutable)
    }

    /// uhubctl is installed and the dock's hubs are where Lights Out expects them.
    /// Bounded by uhubctl's 3-second timeout; call it off the main thread.
    static func isConnected() -> Bool {
        guard let tool = toolPath() else { return false }
        return !matchingCandidates(in: command(tool, [])).isEmpty
    }

    static func powerOffEmpty() -> [Ports] {
        guard let tool = toolPath() else { return [] }
        var switched: [Ports] = []
        for candidate in matchingCandidates(in: command(tool, [])) {
            let hubs = [candidate.hub] + [candidate.companion].compactMap { $0 }
            let states = hubs.map { (hub: $0, output: command(tool, ["-e", "-l", $0.location])) }
            // Read again just before switching: the hub must still be the expected one.
            guard states.allSatisfy({ hubIdentities(in: $0.output)[$0.hub.location] == $0.hub.identity })
            else { continue }
            for port in candidate.ports {
                guard states.allSatisfy({ isEmptyAndPowered(port, in: $0.output) }) else { continue }
                let location = Ports(hub: candidate.hub.location, number: port)
                if change(location, on: false, tool: tool) { switched.append(location) }
            }
        }
        return switched
    }

    static func powerOn(_ ports: [Ports], tool: String? = toolPath(),
                        run: (String, [String]) -> String = command) -> [Ports] {
        guard let tool, !ports.isEmpty else { return ports }
        let connected = matchingCandidates(in: run(tool, []))
        return ports.filter { port in
            guard connected.contains(where: { $0.hub.location == port.hub && $0.ports.contains(port.number) })
            else { return true }
            return !change(port, on: true, tool: tool, run: run)
        }
    }

    /// Hub location → "vendor:product", from lines such as
    /// `Current status for hub 2-1.3 [05e3:0608 USB2.0 Hub, …]`.
    static func hubIdentities(in output: String) -> [String: String] {
        var hubs: [String: String] = [:]
        for line in output.split(whereSeparator: \.isNewline) {
            guard let marker = line.range(of: "status for hub ") else { continue }
            let rest = line[marker.upperBound...]
            let words = rest.split(whereSeparator: \.isWhitespace)
            guard words.count >= 2, words[1].hasPrefix("[") else { continue }
            hubs[String(words[0])] = String(words[1].dropFirst()).lowercased()
        }
        return hubs
    }

    /// The candidates the listing shows exactly as expected, on a Mac whose
    /// listing also carries the dock itself. Anything else matches nothing.
    static func matchingCandidates(in listing: String) -> [Candidate] {
        let lowered = listing.lowercased()
        guard dockSignatures.contains(where: { lowered.contains($0) }) else { return [] }
        let hubs = hubIdentities(in: listing)
        return candidates.filter { candidate in
            ([candidate.hub] + [candidate.companion].compactMap { $0 }).allSatisfy {
                hubs[$0.location] == $0.identity
            }
        }
    }

    static func isEmptyAndPowered(_ port: Int, in output: String) -> Bool {
        let lines = output.split(whereSeparator: \.isNewline).filter {
            $0.trimmingCharacters(in: .whitespaces).hasPrefix("Port \(port):")
        }
        guard lines.count == 1, let line = lines.first else { return false }
        let words = Set(line.lowercased().split(whereSeparator: \.isWhitespace))
        return words.contains("power") && !words.contains("connect")
    }

    private static func change(_ ports: Ports, on: Bool, tool: String,
                               run: (String, [String]) -> String = command) -> Bool {
        let output = run(tool, ["-l", ports.hub, "-p", String(ports.number), "-a", on ? "on" : "off"])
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

    private static func command(_ tool: String, _ arguments: [String]) -> String {
        let result = BoundedProcessRunner.run(tool, arguments, timeout: 3, maxOutputBytes: 32_768)
        guard result.status == 0, !result.timedOut else { return "" }
        return String(decoding: result.output, as: UTF8.self)
    }
}
