// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

#if BENTO_DEVELOPMENT
import AppKit
import SwiftUI

/// Views the offscreen renderer can draw. Each workstream lists its own entries
/// in `Snapshots+<ws>.swift`, so parallel branches never edit the same list.
enum SnapshotCatalog {
    struct Entry {
        let name: String
        let size: CGSize
        let make: @MainActor () -> AnyView

        init(_ name: String, width: CGFloat, height: CGFloat,
             _ make: @escaping @MainActor () -> AnyView) {
            self.name = name
            self.size = CGSize(width: width, height: height)
            self.make = make
        }
    }

    /// Each workstream appends `+ <ws>` here for its own `Snapshots+<ws>.swift`.
    @MainActor static var all: [Entry] {
        base + settings
    }

    /// Proves the renderer itself works.
    @MainActor static var base: [Entry] {
        [
            Entry("base-sample", width: 320, height: 120) {
                AnyView(
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Bento", systemImage: "square.grid.2x2.fill").font(.headline)
                        Text("Offscreen snapshot renderer").foregroundStyle(.secondary)
                    }
                    .padding(20)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                )
            },
        ]
    }
}

/// Dev-only: `BentoDeveloper --render-snapshots <dir> [name-filter]` draws every
/// catalog entry into `<dir>/<name>-light.png` and `<name>-dark.png` without
/// showing a window, so UI can be checked while the screen is locked or asleep.
/// Materials, vibrancy and Liquid Glass draw flat offscreen: judge layout, type,
/// spacing, colour and states, not translucency.
enum SnapshotRenderer {
    static let flag = "--render-snapshots"

    static func isRequested(by arguments: [String]) -> Bool {
        arguments.contains(flag)
    }

    @MainActor
    static func runAndExit(arguments: [String]) -> Never {
        guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else {
            FileHandle.standardError.write(Data("SNAPSHOTS: \(flag) needs an output directory\n".utf8))
            exit(EXIT_FAILURE)
        }
        let directory = URL(fileURLWithPath: arguments[index + 1], isDirectory: true)
        let filter = index + 2 < arguments.count ? arguments[index + 2] : nil
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        if filter == "?" { SnapshotCatalog.all.forEach { print($0.name) }; exit(0) }
        var written = 0
        var failed = 0
        for entry in SnapshotCatalog.all where filter.map({ entry.name == $0 }) ?? true {
            for (suffix, name) in [("light", NSAppearance.Name.aqua), ("dark", NSAppearance.Name.darkAqua)] {
                let url = directory.appendingPathComponent("\(entry.name)-\(suffix).png")
                if let appearance = NSAppearance(named: name), render(entry, appearance: appearance, to: url) {
                    written += 1
                    print("SNAPSHOT: \(url.path)")
                } else {
                    failed += 1
                    print("SNAPSHOT FAILED: \(entry.name) (\(suffix))")
                }
            }
        }
        print("SNAPSHOTS: \(written) written, \(failed) failed")
        exit(failed == 0 ? EXIT_SUCCESS : EXIT_FAILURE)
    }

    @MainActor
    static func render(_ entry: SnapshotCatalog.Entry, appearance: NSAppearance, to url: URL) -> Bool {
        let root = entry.make()
            .frame(width: entry.size.width, height: entry.size.height)
            .background(Color(nsColor: .windowBackgroundColor))
            // Bento: polish — draw controls as in the active window people
            // see, not greyed out like a window in the background.
            .environment(\.controlActiveState, .key)
        let host = NSHostingView(rootView: root)
        host.frame = CGRect(origin: .zero, size: entry.size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.appearance = appearance
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        // Let onAppear work, async state and images settle before drawing.
        RunLoop.main.run(until: Date().addingTimeInterval(0.25))
        host.layoutSubtreeIfNeeded()
        let tree = accessibilityLines(host, 0).joined(separator: "\n")
        try? tree.write(to: url.deletingPathExtension().appendingPathExtension("txt"), atomically: true, encoding: .utf8)

        // Bento: BENTO_SNAPSHOT_SCALE=2 renders Retina images (README screenshots).
        let scale = Double(ProcessInfo.processInfo.environment["BENTO_SNAPSHOT_SCALE"] ?? "") ?? 1
        let retina = scale > 1 ? NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(host.bounds.width * scale),
            pixelsHigh: Int(host.bounds.height * scale), bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) : nil
        retina?.size = host.bounds.size
        guard let bitmap = retina ?? host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return false }
        appearance.performAsCurrentDrawingAppearance {
            host.cacheDisplay(in: host.bounds, to: bitmap)
        }
        window.close()
        guard let data = bitmap.representation(using: .png, properties: [:]) else { return false }
        return (try? data.write(to: url)) != nil
    }

    @MainActor static func children(_ object: NSObject) -> [NSObject] {
        ((object as? NSAccessibilityProtocol)?.accessibilityChildren() as? [NSObject]) ?? []
    }

    @MainActor static func accessibilityLines(_ object: NSObject, _ depth: Int) -> [String] {
        guard depth < 40, let ax = object as? NSAccessibilityProtocol else { return [] }
        let line = String(repeating: " ", count: depth) + [
            ax.accessibilityRole()?.rawValue, ax.accessibilityLabel(), ax.accessibilityTitle(),
            ax.accessibilityValue().map { "\($0)".hasPrefix("<") ? "" : "\($0)" }, ax.accessibilityHelp(),
            ax.isAccessibilityEnabled() ? nil : "disabled",
            ax.isAccessibilitySelected() ? "selected" : nil,
            ax.accessibilityIdentifier().flatMap { $0.contains("NSHosting") ? nil : $0 },
        ].compactMap { $0 }.joined(separator: " | ")
        return [line] + children(object).flatMap { accessibilityLines($0, depth + 1) }
    }
}
#endif
