// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// Bento: livefix — fixes for bugs seen in the installed app.
enum LivefixTests {
    static func run(_ suite: TestSuite) {
        addressDisplay(suite)
        bluetoothList(suite)
        fanTelemetry(suite)
    }

    private static func addressDisplay(_ suite: TestSuite) {
        let wifi = ["192.168.1.169", "2600:4040:1a2b:3c4d:5e6f:7a8b:9c0d:1e2f",
                    "2600:4040:1a2b:3c4d::99", "fe80::1c2d:3e4f:5a6b:7c8d%en0"]
        suite.expect(NetworkAddressDisplay.lines(wifi) == ["192.168.1.169", "2600:4040:1a2b:3c4d:5e6f:7a8b:9c0d:1e2f"],
                     "the IP row shows IPv4 first and a single global IPv6, without link-local")
        suite.expect(NetworkAddressDisplay.lines(["192.168.1.169", "fe80::1%en0"]) == ["192.168.1.169"],
                     "a link-local IPv6 is hidden when an IPv4 address exists")
        suite.expect(NetworkAddressDisplay.lines(["fe80::1c2d:3e4f%en0"]) == ["fe80::1c2d:3e4f"],
                     "a lone link-local address still shows, without its scope suffix")
        suite.expect(NetworkAddressDisplay.lines([]).isEmpty, "no addresses leave the row out")
        suite.expect(NetworkAddressDisplay.lines(["10.0.0.2", "10.0.0.2"]) == ["10.0.0.2"],
                     "duplicate addresses collapse")
    }

    private static func bluetoothList(_ suite: TestSuite) {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func device(_ id: Int, connected: Bool = false, daysAgo: Double? = nil) -> BluetoothPanelDevice {
            BluetoothPanelDevice(id: "02:00:00:00:00:\(id)", name: "Device \(id)", symbol: "headphones",
                                 connected: connected,
                                 lastUsed: daysAgo.map { now.addingTimeInterval(-$0 * 86_400) })
        }
        // 17 paired, 2 connected, most years old, like the owner's Mac.
        var paired = [device(10, connected: true), device(11, connected: true)]
        paired += (20..<35).map { device($0, daysAgo: Double(($0 - 20) * 90)) }
        paired.swapAt(2, 9)
        let folded = BluetoothDeviceListPolicy.visible(paired, showAll: false)
        suite.expect(folded.devices.count == 2 + BluetoothDeviceListPolicy.recentLimit,
                     "the folded list shows connected devices plus the recent few")
        suite.expect(folded.hiddenCount == 17 - folded.devices.count, "the rest are counted for Show all")
        suite.expect(folded.devices.prefix(2).allSatisfy(\.connected), "connected devices lead the list")
        suite.expect(folded.devices.dropFirst(2).map(\.id) == ["02:00:00:00:00:20", "02:00:00:00:00:21", "02:00:00:00:00:22"],
                     "disconnected devices follow newest first")
        let all = BluetoothDeviceListPolicy.visible(paired, showAll: true)
        suite.expect(all.devices.count == 17 && all.hiddenCount == 0, "Show all lists every paired device")
        suite.expect(all.devices.last?.id == "02:00:00:00:00:34", "the oldest device ends the full list")

        let pinned = BluetoothDeviceListPolicy.visible(paired, showAll: false, pinned: ["02:00:00:00:00:34"])
        suite.expect(pinned.devices.contains { $0.id == "02:00:00:00:00:34" },
                     "a device being connected stays visible while folded")

        let undated = [device(1), device(2, daysAgo: 3), device(3)]
        suite.expect(BluetoothDeviceListPolicy.ordered(undated).map(\.id)
                        == ["02:00:00:00:00:2", "02:00:00:00:00:1", "02:00:00:00:00:3"],
                     "devices without a date keep their order after dated ones")
        let small = [device(1, connected: true), device(2, daysAgo: 1), device(3, daysAgo: 2),
                     device(4, daysAgo: 3), device(5, daysAgo: 4)]
        suite.expect(BluetoothDeviceListPolicy.visible(small, showAll: false).hiddenCount == 0,
                     "folding a single device saves nothing, so a list one over the limit shows whole")
    }

    private static func fanTelemetry(_ suite: TestSuite) {
        suite.expect(FanControlPolicy.localTelemetryMayFill(accessEnabled: true, helperAnswered: false),
                     "an enabled helper that has not answered yet leaves the panel to local readings")
        suite.expect(!FanControlPolicy.localTelemetryMayFill(accessEnabled: true, helperAnswered: true),
                     "once the helper answers, its snapshot is never replaced by local readings")
        suite.expect(FanControlPolicy.localTelemetryMayFill(accessEnabled: false, helperAnswered: false),
                     "without the helper the local probe still fills the panel")
        suite.expect(FanControlPolicy.requestTimeout > 0 && FanControlPolicy.requestTimeout < 10,
                     "a lost status reply frees the request slot within a few polls")
    }
}
