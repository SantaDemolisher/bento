// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import Carbon.HIToolbox
import SwiftUI
@testable import Bento

/// The switcher's own view, drawn into a bitmap: the search field has a strip
/// of its own above the windows, whatever the panel shows.
enum SwitcherSearchChipTests {
    static func run(_ suite: TestSuite) {
        MainActor.assumeIsolated {
            chipChecks(suite)
            contrastChecks(suite)
            hintChecks(suite)
        }
    }

    private static let modes: [(name: String, settings: [String: Any])] = [
        ("icons with previews", [DefaultsKey.switcherIconRowMode: true, DefaultsKey.switcherSimpleMode: false]),
        ("simple icons", [DefaultsKey.switcherIconRowMode: true, DefaultsKey.switcherSimpleMode: true]),
        ("cards", [DefaultsKey.switcherIconRowMode: false, DefaultsKey.switcherSimpleMode: false]),
    ]

    @MainActor private static func rig(_ settings: [String: Any], _ body: @MainActor (SwitcherRig) -> Void) {
        SwitcherRig.use({ desktop in
            desktop.addApp(10, "Editor", windows: [1, 2])
            desktop.addApp(20, "Browser", windows: [3, 4])
            desktop.frontmost = 10
            desktop.defaults.set(true, forKey: DefaultsKey.switcherSearchPinEnabled)
            settings.forEach { desktop.defaults.set($1, forKey: $0) }
        }) { rig in
            rig.open(.switcherDefault)
            rig.desktop.advance(by: 1)
            MainActor.assumeIsolated { body(rig) }
        }
    }

    /// The panel as drawn, and its scroll view, both with y from the top.
    @MainActor private static func draw(_ rig: SwitcherRig) -> (bitmap: NSBitmapImageRep, cards: CGRect?) {
        let size = rig.panel.size
        let host = NSHostingView(rootView: SwitcherView().environmentObject(rig.switcher)
            // Whatever this Mac is set to.
            .environment(\._accessibilityReduceTransparency, false)
            .frame(width: size.width, height: size.height))
        host.appearance = NSAppearance(named: .aqua)
        host.frame = CGRect(origin: .zero, size: size)
        for _ in 0..<2 {
            host.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        func scrollView(in view: NSView) -> NSScrollView? {
            view as? NSScrollView ?? view.subviews.lazy.compactMap(scrollView).first
        }
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
                                      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        bitmap.size = size
        host.cacheDisplay(in: host.bounds, to: bitmap)
        return (bitmap, scrollView(in: host).map { host.convert($0.bounds, from: $0) })
    }

    /// The runs of rows that something opaque enough to be a surface covers.
    private static func bands(_ bitmap: NSBitmapImageRep) -> [ClosedRange<Int>] {
        var bands: [ClosedRange<Int>] = []
        for y in 0..<bitmap.pixelsHigh {
            // Shadows stay far below this.
            let isCovered = stride(from: 4, to: bitmap.pixelsWide - 4, by: 2).contains {
                (bitmap.colorAt(x: $0, y: y)?.alphaComponent ?? 0) > 0.5
            }
            guard isCovered else { continue }
            if let last = bands.last, last.upperBound == y - 1 { bands[bands.count - 1] = last.lowerBound...y }
            else { bands.append(y...y) }
        }
        return bands
    }

    @MainActor private static func chipChecks(_ suite: TestSuite) {
        let key = DefaultsKey.switcherPreviewSize
        defer { UserDefaults.standard.removeObject(forKey: key) }
        let chip = Int(SwitcherSearchLayout.edgeInset)
            ... Int(SwitcherSearchLayout.edgeInset + SwitcherSearchLayout.chipHeight) - 1
        let start = CGFloat(chip.upperBound + 1) + SwitcherSearchLayout.contentGap
        for size in Defaults.allowedPreviewSizes {
            UserDefaults.standard.set(size, forKey: key)
            for (mode, settings) in modes {
                for hints in [false, true] {
                    rig(settings.merging([DefaultsKey.switcherShowShortcutHints: hints]) { $1 }) { rig in
                        let plain = rig.panel.size
                        @MainActor func check(_ state: String, searches: Bool = true) {
                            let name = "\(mode) at \(size), hints \(hints), \(state)"
                            let (bitmap, cards) = draw(rig)
                            let bands = bands(bitmap)
                            if mode == "cards" {
                                suite.expect(cards.map { $0.minY >= (searches ? start : 0) - 0.5
                                                 && $0.maxY <= rig.panel.size.height } == true,
                                             "\(name): the cards stay below the search: \(String(describing: cards))")
                            } else {
                                suite.expect((bands.first == chip) == searches && bands.count > (searches ? 1 : 0),
                                             "\(name): the search field is \(searches ? "drawn whole" : "absent"): "
                                                 + "\(bands)")
                                let content = bands.dropFirst(searches ? 1 : 0)
                                suite.expect(CGFloat(content.first?.lowerBound ?? 0) >= (searches ? start : 0) - 0.5
                                                && (content.last?.upperBound ?? .max) < bitmap.pixelsHigh - 1,
                                             "\(name): the windows keep their distance from it: \(bands)")
                            }
                        }
                        check("no search", searches: false)
                        rig.key(kVK_ANSI_E, "e")
                        suite.expect(rig.panel.size.height > plain.height, "\(mode): typing makes room for the search")
                        check("a search")
                        rig.key(kVK_Delete)
                        rig.key(kVK_ANSI_S, "s")
                        check("a pinned search")
                        for _ in 0..<64 { rig.key(kVK_ANSI_E, "e", flags: []) }
                        // The empty panel is one flat colour, so the field shows as a change along its middle.
                        // Its rounded corners reach into the outermost columns.
                        let bitmap = draw(rig).bitmap
                        let field = (4..<bitmap.pixelsWide - 4).filter {
                            bitmap.colorAt(x: $0, y: (chip.lowerBound + chip.upperBound) / 2)
                                != bitmap.colorAt(x: $0, y: chip.upperBound + 4)
                        }
                        suite.expect(rig.listed.isEmpty && field.first.map { $0 >= chip.lowerBound - 1 } == true
                                        && field.last! <= bitmap.pixelsWide - chip.lowerBound,
                                     "\(mode) at \(size): a long search that finds nothing stays inside the panel: "
                                         + "\(field.first ?? -1) to \(field.last ?? -1) of \(bitmap.pixelsWide)")
                    }
                }
            }
        }
    }

    /// On Liquid Glass the field carries a plate that keeps its text readable over any window.
    @MainActor private static func contrastChecks(_ suite: TestSuite) {
        let key = DefaultsKey.liquidGlassEnabled
        UserDefaults.standard.set(true, forKey: key)
        defer { UserDefaults.standard.removeObject(forKey: key) }
        guard HUDBackdrop.drawsLiquidGlass(enabled: true, reduceTransparency: false) else { return }
        rig(modes[0].settings) { rig in
            rig.key(kVK_ANSI_S, "s")
            let bitmap = draw(rig).bitmap
            /// Between the round end of a surface and its text.
            let x = bitmap.pixelsWide - Int(SwitcherSearchLayout.edgeInset) - 5
            let y = Int(SwitcherSearchLayout.edgeInset + SwitcherSearchLayout.chipHeight / 2)
            let plate = bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0
            suite.expect(plate >= HUDBackdrop.plateOpacity(dark: false) - 0.02,
                         "the search field stands on a plate of high contrast: \(plate)")
        }
    }

    /// The bar names the app shortcut on its left and the window shortcut on its right, each as it is set.
    @MainActor private static func hintChecks(_ suite: TestSuite) {
        let roles = [GlobalShortcutRole.switcher, .switcherWindow]
        defer { roles.forEach { UserDefaults.standard.removeObject(forKey: $0.storageKey) } }
        rig(modes[0].settings) { rig in
            /// The columns of the bar, which is the lowest band.
            @MainActor func columns(app: Int, window: Int) -> [[NSColor?]] {
                for (role, code) in zip(roles, [app, window]) {
                    let shortcut = GlobalShortcut(keyCode: Int64(code), modifiers: .command)
                    UserDefaults.standard.set(shortcut.storageValue, forKey: role.storageKey)
                }
                let bitmap = draw(rig).bitmap, bar = bands(bitmap).last ?? 0...0
                return (0..<bitmap.pixelsWide).map { x in bar.map { bitmap.colorAt(x: x, y: $0) } }
            }
            // Letters are equally wide, so another one moves nothing else.
            let before = columns(app: kVK_ANSI_J, window: kVK_ANSI_J)
            func changed(_ after: [[NSColor?]]) -> [Int] { before.indices.filter { before[$0] != after[$0] } }
            let app = changed(columns(app: kVK_ANSI_K, window: kVK_ANSI_J))
            let window = changed(columns(app: kVK_ANSI_J, window: kVK_ANSI_K))
            suite.expect(!app.isEmpty && app.count < 12 && !window.isEmpty && window.count < 12
                            && app.last! < window.first!,
                         "the hints show the app shortcut, then the window shortcut, each on its own: "
                             + "\(app), \(window)")
        }
    }
}
