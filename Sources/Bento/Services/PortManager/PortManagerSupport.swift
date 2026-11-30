// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

struct PortManagerEntry: Identifiable, Equatable {
    let port: Int
    let protocolName: String
    let address: String
    let pid: Int32
    let processName: String
    let startedAt: UInt64?
    var id: String { "\(protocolName)-\(port)-\(pid)-\(address)" }
}

enum PortManagerSupport {
    static func browserURL(for entry: PortManagerEntry) -> URL? {
        guard entry.protocolName == "TCP", (1...65535).contains(entry.port),
              let separator = entry.address.lastIndex(of: ":") else { return nil }
        let host = String(entry.address[..<separator])
        guard !host.isEmpty else { return nil }
        var components = URLComponents()
        components.scheme = "http"
        // Wildcard binds are not destinations. Preserve the address family
        // when it is known, and a specific bind when localhost cannot reach it.
        switch host {
        case "*": components.host = "localhost"
        case "0.0.0.0": components.host = "127.0.0.1"
        case "[::]", "::": components.host = "[::1]"
        default: components.host = host
        }
        components.port = entry.port
        return components.url
    }

    /// Whether an lsof endpoint such as `*:3000` or `127.0.0.1:3000` is bound
    /// to every interface rather than one specific address. A wildcard bind
    /// accepts connections from other machines on the network unless a
    /// firewall stops them, so it is worth pointing out.
    static func listensOnAllInterfaces(_ endpoint: String) -> Bool {
        guard let separator = endpoint.lastIndex(of: ":") else { return false }
        var host = endpoint[..<separator]
        if host.hasPrefix("["), host.hasSuffix("]") {
            host = host.dropFirst().dropLast()
        }
        return host == "*" || host == "0.0.0.0" || host == "::"
    }

    static func parseLsof(_ text: String) -> [PortManagerEntry] {
        var name = ""
        var pid: Int32 = 0
        var proto: String?
        var family: String?
        var rows: [PortManagerEntry] = []
        var seen = Set<String>()
        for line in text.split(whereSeparator: \.isNewline) {
            guard let type = line.first else { continue }
            let value = String(line.dropFirst())
            switch type {
            case "p":
                pid = Int32(value) ?? 0
                name = ""
                proto = nil
                family = nil
            case "c": name = value
            case "f":
                proto = nil
                family = nil
            case "t": family = value
            case "P": proto = value
            case "n":
                guard pid > 0, let proto, !proto.isEmpty,
                      let separator = value.lastIndex(of: ":"), separator != value.startIndex,
                      let port = Int(value[value.index(after: separator)...]), (1...65535).contains(port)
                else { continue }
                // lsof uses the same wildcard text for both address families.
                let address: String
                switch (value[..<separator], family) {
                case ("*", "IPv4"): address = "0.0.0.0:\(port)"
                case ("*", "IPv6"): address = "[::]:\(port)"
                default: address = value
                }
                let entry = PortManagerEntry(port: port, protocolName: proto, address: address,
                                             pid: pid, processName: name, startedAt: nil)
                if seen.insert(entry.id).inserted {
                    rows.append(entry)
                }
            default: break
            }
        }
        return rows.sorted { $0.port == $1.port ? $0.processName < $1.processName : $0.port < $1.port }
    }
}
