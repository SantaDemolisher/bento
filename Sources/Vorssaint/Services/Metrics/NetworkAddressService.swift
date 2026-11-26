// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Combine
import Darwin
import Foundation
import SystemConfiguration

/// View-owned. Every reading comes from the local interface list, so no
/// request leaves the machine and there is no provider to name.
final class NetworkAddressService: ObservableObject {
    @Published private(set) var localAddresses: [String] = []

    func refreshLocalAddresses() {
        let addresses = Self.readLocalAddresses()
        guard addresses != localAddresses else { return }
        localAddresses = addresses
    }

    func cancel() {
        localAddresses = []
    }

    static func includesLocalAddress(name: String, flags: UInt32, family: Int32) -> Bool {
        family == AF_INET && flags & UInt32(IFF_UP | IFF_RUNNING) == UInt32(IFF_UP | IFF_RUNNING)
            && MetricFormat.includeNetworkInterface(name)
    }

    static func readLocalAddresses() -> [String] {
        let names = connectionNames()
        return Set(readAddresses(where: includesLocalAddress).map { address in
            names[address.name].map { "\(address.ip) (\($0))" } ?? address.ip
        }).sorted()
    }

    static func interfaceAddresses(named interface: String) -> [String] {
        let addresses = readAddresses { name, flags, family in
            name == interface && flags & UInt32(IFF_UP | IFF_RUNNING) == UInt32(IFF_UP | IFF_RUNNING)
                && (family == AF_INET || family == AF_INET6)
        }
        return Array(Set(addresses.map(\.ip))).sorted {
            let leftRank = addressRank($0)
            let rightRank = addressRank($1)
            return leftRank == rightRank ? $0 < $1 : leftRank < rightRank
        }
    }

    private static func addressRank(_ ip: String) -> Int {
        if ip.hasPrefix("fe80:") { return 2 }
        return ip.contains(":") ? 1 : 0
    }

    private static func readAddresses(where includes: (String, UInt32, Int32) -> Bool)
        -> [(name: String, ip: String)] {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return [] }
        defer { freeifaddrs(first) }
        var addresses: [(name: String, ip: String)] = []
        var current = first
        while let entry = current?.pointee {
            defer { current = entry.ifa_next }
            guard let address = entry.ifa_addr else { continue }
            let name = String(cString: entry.ifa_name)
            guard includes(name, entry.ifa_flags,
                                       Int32(address.pointee.sa_family)) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count),
                              nil, 0, NI_NUMERICHOST) == 0 else { continue }
            addresses.append((name, String(cString: host)))
        }
        return addresses
    }

    /// The system's own name per interface ("Wi-Fi", "Ethernet"), keyed by BSD
    /// name. An interface the system has no name for keeps no tag.
    private static func connectionNames() -> [String: String] {
        var names: [String: String] = [:]
        for interface in SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] ?? [] {
            guard let bsd = SCNetworkInterfaceGetBSDName(interface) as String?,
                  let display = SCNetworkInterfaceGetLocalizedDisplayName(interface) as String?
            else { continue }
            names[bsd] = display
        }
        return names
    }
}

/// Bento: livefix — what an "IP" row shows. IPv4 leads; one global IPv6
/// follows on its own line; link-local IPv6 ("fe80::…%en0") only shows when
/// there is nothing else, and never with its scope suffix, which is what
/// wrapped the Wi-Fi card across lines.
enum NetworkAddressDisplay {
    static func lines(_ addresses: [String]) -> [String] {
        let cleaned = addresses.map { address -> String in
            guard let scope = address.firstIndex(of: "%") else { return address }
            return String(address[..<scope])
        }
        var seen = Set<String>()
        let unique = cleaned.filter { !$0.isEmpty && seen.insert($0).inserted }
        let ipv4 = unique.filter { !$0.contains(":") }
        let ipv6 = unique.filter { $0.contains(":") }
        let linkLocal = ipv6.filter { $0.lowercased().hasPrefix("fe80:") }
        let global = ipv6.filter { !$0.lowercased().hasPrefix("fe80:") }
        let lines = ipv4 + global.prefix(1)
        return lines.isEmpty ? Array(linkLocal.prefix(1)) : lines
    }
}
