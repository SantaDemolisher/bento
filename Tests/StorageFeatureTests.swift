// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import Carbon.HIToolbox
import Combine
import CoreAudio
import CoreGraphics
import Darwin
import Foundation
import ImageIO
import VMStatisticsCompat

enum StorageFeatureTests {
    static func run(_ suite: TestSuite) {
        BatteryHistoryStorageTests.run(suite)
        // MARK: A failed removal explains itself where it failed
        // A green tick above "some items couldn't be moved to the Trash" told
        // nobody that sandboxed app data needs Full Disk Access, and the note
        // offering the permission only ever appeared before an app was picked.
        suite.expect(UninstallerSupport.doneSymbol(hasLeftovers: false) == "checkmark.circle.fill",
               "a removal that took everything ends on a tick")
        suite.expect(UninstallerSupport.doneSymbol(hasLeftovers: true)
                != UninstallerSupport.doneSymbol(hasLeftovers: false),
               "a removal that left something behind does not end on the same mark")
        // The permission note has to be true when it appears: only sandboxed
        // container data is gated by Full Disk Access, so a failure list made
        // of ownership or identity refusals must not offer it.
        let fdaHome = "/Users/someone"
        suite.expect(UninstallerSupport.failureNeedsFullDiskAccess(
                   paths: [fdaHome + "/Library/Containers/com.vendor.editor"]),
               "a failed container is the case Full Disk Access would have changed")
        suite.expect(UninstallerSupport.failureNeedsFullDiskAccess(
                   paths: [fdaHome + "/Library/Application Support/Editor",
                           fdaHome + "/Library/Group Containers/group.com.vendor.editor",
                           fdaHome + "/Library/Caches/com.vendor.editor"]),
               "one failed container among others is enough to offer the permission")
        suite.expect(UninstallerSupport.failureNeedsFullDiskAccess(
                   paths: [fdaHome + "/Library/Application Scripts/com.vendor.editor"]),
               "application scripts sit behind the same permission as containers")
        suite.expect(!UninstallerSupport.failureNeedsFullDiskAccess(
                   paths: ["/Applications/Editor.app",
                           fdaHome + "/Library/Application Support/Editor",
                           fdaHome + "/Library/Preferences/com.vendor.editor.plist",
                           "/Library/LaunchAgents/com.vendor.editor.plist"]),
               "failures outside containers never offer a permission that would not help")
        suite.expect(!UninstallerSupport.failureNeedsFullDiskAccess(paths: []),
               "no failure, no permission note")
        // The finished state has to route through that decision and name what
        // survived, and never spell a tick of its own.
        let finished = (try? String(contentsOfFile: "Sources/Bento/UI/Uninstall/UninstallerProgress.swift",
                                    encoding: .utf8)) ?? ""
        suite.expect(finished.contains("UninstallFailureNote(items:") && !finished.contains("\"checkmark.circle.fill\""),
               "the finished uninstall names what it left behind and takes its symbol from the shared decision")
        for path in ["Sources/Bento/UI/Uninstall/UninstallerView.swift",
                     "Sources/Bento/UI/MenuPanel/PanelUninstallerView.swift",
                     "Sources/Bento/UI/CommandBar/CommandBarView.swift"] {
            let source = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
            suite.expect(source.contains("UninstallerProgress(place:"),
                   "\(path) shows the shared finished state, which names what the removal left behind")
            if path.hasSuffix("/Uninstall/UninstallerView.swift") {
                let emptyPage = source.components(separatedBy: "case .empty:").last?
                    .components(separatedBy: "case .scanning:").first ?? ""
                suite.expect(emptyPage.contains("ScrollView {") && emptyPage.contains("emptyState.frame("),
                       "the Settings uninstaller scrolls the entire empty page, including the permission buttons")
            }
        }
        let sharedUISource = (try? String(contentsOfFile: "Sources/Bento/UI/SharedUI.swift",
                                          encoding: .utf8)) ?? ""
        suite.expect(sharedUISource.contains("uninstallerFailedNeedsFDA"),
               "the failure note explains the permission the removal needed")

        // MARK: Private file store

        let privateRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("PrivateFileStoreTests-\(UUID().uuidString)", isDirectory: true)
        let privateLeaf = privateRoot.appendingPathComponent("Sub", isDirectory: true)
        suite.expect(PrivateFileStore.directoriesToTighten(from: privateLeaf, container: privateRoot)
                .map(\.lastPathComponent) == ["Sub", privateRoot.lastPathComponent],
               "tightening walks a container path up to the container itself")
        suite.expect(PrivateFileStore.directoriesToTighten(from: privateRoot, container: privateRoot)
                .map(\.lastPathComponent) == [privateRoot.lastPathComponent],
               "the container is tightened without climbing past it")
        suite.expect(PrivateFileStore.directoriesToTighten(
                from: privateLeaf,
                container: FileManager.default.temporaryDirectory
                    .appendingPathComponent(privateRoot.lastPathComponent + "-other",
                                            isDirectory: true)).count == 1,
               "a path outside the container tightens only itself, never a sibling's parents")

        // A container an earlier version created world readable, and a file
        // written into it, both end up owner-only.
        try? FileManager.default.createDirectory(at: privateRoot,
                                                 withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o755])
        let privateFile = privateLeaf.appendingPathComponent("records.json")
        let privateCreated = PrivateFileStore.createDirectory(at: privateLeaf,
                                                              container: privateRoot)
        let privateWritten = PrivateFileStore.write(Data([0x7B, 0x7D]), to: privateFile)
        func privateMode(_ url: URL) -> Int? {
            (try? FileManager.default.attributesOfItem(atPath: url.path))?[.posixPermissions]
                .flatMap { ($0 as? NSNumber)?.intValue }
        }
        suite.expect(privateCreated && privateMode(privateLeaf) == 0o700,
               "a created store directory is owner-only")
        suite.expect(privateWritten
                && privateMode(privateFile) == 0o600
                && (try? Data(contentsOf: privateFile)) == Data([0x7B, 0x7D]),
               "a stored file lands complete and owner-only")
        suite.expect(privateMode(privateRoot) == 0o700,
               "a container an earlier version left world readable is tightened on the next write")
        try? FileManager.default.removeItem(at: privateRoot)

    }
}

/// The production file handling against a file of its own.
enum BatteryHistoryStorageTests {
    struct PowerReading {
        struct Battery { var temperature: Double?; var adapterPresent: Bool }
        var chargePercent: Int?
        var systemWatts: Double?
        var battery: Battery?
        var externalConnected = false
    }

    class Fixture {
        static let retention: TimeInterval = 30 * 24 * 3600
        let fileURL: URL? = FileManager.default.temporaryDirectory.appending(path: "bento-battery-\(UUID().uuidString).json")
        var points: [BatteryHistoryPoint]?
    }

    static func run(_ suite: TestSuite) {
        let host = Host()
        guard let url = host.fileURL else { return }
        defer { try? FileManager.default.removeItem(at: url) }
        func size() -> Int { (try? Data(contentsOf: url).count) ?? 0 }
        func onDisk() -> [Int] { ((try? Data(contentsOf: url)).map(Host.decode) ?? []).map(\.charge) }
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        // The file 3.7.1 left: one list with every reading.
        let saved = (0..<500).map { BatteryHistoryPoint(time: start.addingTimeInterval(Double($0) * 300), charge: 50,
                                                        temperature: 30, systemWatts: 9, adapterConnected: true) }
        try? JSONEncoder().encode(saved).write(to: url)
        let before = size(), next = start.addingTimeInterval(500 * 300)
        host.append(PowerReading(chargePercent: 61), now: next)
        suite.expect(size() - before < 200 && onDisk() == Array(repeating: 50, count: 500) + [61],
                     "a battery reading is added to the history an earlier version saved")
        let whole = (try? Data(contentsOf: url)) ?? Data()
        suite.expect((try? JSONDecoder().decode([BatteryHistoryPoint].self, from: whole))?.count == 501,
                     "3.7.1 still reads the history after a reading is added")
        // A crash can stop the write at any byte, and costs that reading alone.
        suite.expect((before - 1..<whole.count - 2).allSatisfy { Host.decode(whole.prefix($0)).count == 500 },
                     "a reading cut short loses no other")
        try? whole.dropLast(5).write(to: url)
        host.points = nil
        host.append(PowerReading(chargePercent: 62), now: next.addingTimeInterval(300))
        suite.expect(onDisk() == Array(repeating: 50, count: 500) + [62]
                        && (try? JSONDecoder().decode([BatteryHistoryPoint].self, from: Data(contentsOf: url))) != nil,
                     "the next reading mends a list left open")
        // Moving the clock back drops the readings now ahead of it, on disk too.
        host.append(PowerReading(chargePercent: 63), now: start.addingTimeInterval(150))
        suite.expect(onDisk() == [50, 63], "readings ahead of a clock set back leave the file")
        host.append(PowerReading(chargePercent: 64), now: start.addingTimeInterval(Fixture.retention + 2 * 86_400))
        suite.expect(onDisk() == [64], "readings older than the history leave the file")
        try? FileManager.default.removeItem(at: url)
        host.append(PowerReading(chargePercent: 65), now: start.addingTimeInterval(Fixture.retention + 2 * 86_400 + 300))
        suite.expect(onDisk() == [64, 65], "a missing file is written whole again")
    }
}
