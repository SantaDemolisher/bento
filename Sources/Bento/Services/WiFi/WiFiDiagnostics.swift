// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Combine
import Darwin
import Foundation

final class WiFiDiagnostics: ObservableObject {
    private static let checkOrder = ["Router", "Internet", "DNS server", "DNS lookup", "Captive portal"]

    struct Check: Identifiable, Equatable {
        let id: String
        let result: String
        let passed: Bool?
    }

    @Published private(set) var checks: [Check] = []
    @Published private(set) var running = false
    private var cancellations: [BoundedProcessCancellation] = []

    func run(link: WiFiLink) {
        guard !running else { return }
        checks = []
        running = true
        let ipv6Only = !link.addresses.isEmpty && link.addresses.allSatisfy { $0.contains(":") }
        let internet = ipv6Only ? "2606:4700:4700::1111" : "1.1.1.1"
        let resolver = Self.scopedAddress(link.dns.first, interface: link.interface)
        let probes: [(BoundedProcessCancellation) -> Check] = [
            { Self.ping("Router", address: Self.scopedAddress(link.router, interface: link.interface),
                        interface: link.interface, cancellation: $0) },
            { Self.ping("Internet", address: internet, cancellation: $0) },
            { Self.ping("DNS server", address: resolver, cancellation: $0) },
            { Self.dns(server: resolver, cancellation: $0) },
            { Self.portal(cancellation: $0) },
        ]
        cancellations = probes.map { _ in BoundedProcessCancellation() }
        let group = DispatchGroup()
        for (probe, cancellation) in zip(probes, cancellations) {
            DispatchQueue.global(qos: .utility).async(group: group) {
                let check = probe(cancellation)
                DispatchQueue.main.async {
                    guard self.cancellations.contains(where: { $0 === cancellation }) else { return }
                    self.checks = (self.checks + [check]).sorted {
                        (Self.checkOrder.firstIndex(of: $0.id) ?? 0) < (Self.checkOrder.firstIndex(of: $1.id) ?? 0)
                    }
                }
            }
        }
        let run = cancellations.first
        group.notify(queue: .main) {
            guard self.cancellations.first === run else { return }
            self.cancellations = []
            self.running = false
        }
    }

    func reset() {
        cancellations.forEach { $0.cancel() }
        cancellations = []
        running = false
        checks = []
    }

#if VORSSAINT_DEVELOPMENT
    static func snapshot() -> WiFiDiagnostics {
        let diagnostics = WiFiDiagnostics()
        diagnostics.checks = [
            .init(id: "Router", result: "1.73 ms · 192.168.1.1", passed: true),
            .init(id: "Internet", result: "12.41 ms · 1.1.1.1", passed: true),
            .init(id: "DNS server", result: "1.48 ms · 192.168.1.1", passed: true),
            .init(id: "DNS lookup", result: "8 ms · 192.168.1.1", passed: true),
            .init(id: "Captive portal", result: "No sign-in required", passed: true),
        ]
        return diagnostics
    }
#endif

    private static func scopedAddress(_ address: String?, interface: String?) -> String? {
        guard let address, let interface, address.lowercased().hasPrefix("fe80:"),
              !address.contains("%") else { return address }
        return address + "%" + interface
    }

    private static func ping(_ title: String, address: String?, interface: String? = nil,
                             cancellation: BoundedProcessCancellation) -> Check {
        guard let address else { return Check(id: title, result: "No address found", passed: nil) }
        let ipv6 = address.contains(":")
        let binding = interface.map { [ipv6 ? "-B" : "-b", $0] } ?? []
        let result = BoundedProcessRunner.run(ipv6 ? "/sbin/ping6" : "/sbin/ping",
                                              binding + ["-n", "-c", "1", address], timeout: 2,
                                              maxOutputBytes: 4096, cancellation: cancellation)
        let output = String(decoding: result.output, as: UTF8.self)
        guard result.status == 0,
              let latency = output.range(of: #"time[=<][0-9.]+ ms"#, options: .regularExpression) else {
            return Check(id: title, result: "No ping reply · \(address)", passed: nil)
        }
        return Check(id: title, result: String(output[latency].dropFirst(5)) + " · " + address, passed: true)
    }

    private static func dns(server: String?, cancellation: BoundedProcessCancellation) -> Check {
        let destination = server.map { ["@" + $0] } ?? []
        let result = BoundedProcessRunner.run("/usr/bin/dig",
                                              destination + ["example.com", "A", "+time=2", "+tries=1", "+noall", "+answer", "+stats"],
                                              timeout: 3, maxOutputBytes: 4096, cancellation: cancellation)
        let output = String(decoding: result.output, as: UTF8.self)
        guard result.status == 0,
              output.contains("\tIN\tA\t"),
              let timing = output.range(of: #"Query time: [0-9]+ msec"#, options: .regularExpression) else {
            return Check(id: "DNS lookup", result: "No answer" + (server.map { " · " + $0 } ?? ""), passed: false)
        }
        let ms = output[timing].dropFirst("Query time: ".count).dropLast("msec".count)
        return Check(id: "DNS lookup", result: ms + "ms" + (server.map { " · " + $0 } ?? ""), passed: true)
    }

    private static func portal(cancellation: BoundedProcessCancellation) -> Check {
        let result = BoundedProcessRunner.run("/usr/bin/curl", [
            "--disable", "--silent", "--max-time", "4", "--write-out", "\n%{http_code}",
            "http://captive.apple.com/hotspot-detect.html",
        ], timeout: 5, maxOutputBytes: 65_536, cancellation: cancellation)
        guard result.status == 0 else {
            return Check(id: "Captive portal", result: "Could not reach Apple’s check", passed: nil)
        }
        let output = String(decoding: result.output, as: UTF8.self)
        if output.hasSuffix("\n200"), output.contains("<BODY>Success</BODY>") {
            return Check(id: "Captive portal", result: "No sign-in required", passed: true)
        }
        return Check(id: "Captive portal", result: "Network sign-in may be required", passed: false)
    }
}
