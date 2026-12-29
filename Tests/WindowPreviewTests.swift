// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit

/// The real thumbnail provider over a simulated desktop and drawn images.
enum WindowPreviewTests {
    /// A provider whose captures come from `direct`, then from `shareable`.
    private final class Rig {
        let desktop: SwitcherDesktop
        var direct: [CGWindowID: CGImage] = [:]
        var shareable: [PreviewCapturePort.ShareableWindow]? = []
        var mayCapture = true
        var beforeCapture: (CGWindowID) -> Void = { _ in }
        /// Every capture, in order: "3", "3 only if free" or "3 at 640x400".
        private(set) var asked: [String] = []
        private(set) var delivered: [CGWindowID] = []
        private(set) lazy var provider = WindowPreviewProvider(port: PreviewCapturePort(
            mayCapture: { [unowned self] in mayCapture },
            capture: { [unowned self] id, waiting in
                await MainActor.run {
                    self.beforeCapture(id)
                    self.asked.append(waiting ? "\(id)" : "\(id) only if free")
                    return self.direct[id]
                }
            },
            shareableWindows: { [unowned self] in await MainActor.run { self.shareable } }))

        init(_ desktop: SwitcherDesktop) {
            self.desktop = desktop
            desktop.addApp(10, "Editor", windows: [1, 2, 3, 4])
            desktop.addApp(20, "Mail", windows: [5])
        }

        func share(_ id: CGWindowID, pid: pid_t = 10, title: String = "", frame: CGRect = .zero, _ image: CGImage) {
            shareable?.append(.init(id: id, ownerPID: pid, title: title, frame: frame) { [unowned self] width, height in
                await MainActor.run {
                    self.asked.append("\(id) at \(width)x\(height)")
                    return image
                }
            })
        }

        func item(_ id: CGWindowID) -> SwitcherItem {
            let window = desktop[id]
            return .window(id: id, title: window.title, appName: "App", pid: window.owner, isOnScreen: true,
                           isMinimized: window.isMinimized, frame: window.frame)
        }

        /// Refreshes, waits and says what was asked for.
        @discardableResult
        func refresh(_ ids: [CGWindowID], maxPixelSize: CGFloat = 640,
                     key: String = DefaultsKey.switcherPreviewExcludedApps) -> [String]? {
            asked = []
            delivered = []
            let task = provider.refreshPreviews(for: ids.map(item), maxPixelSize: maxPixelSize, excludedAppsKey: key) {
                self.delivered.append($0)
                if self.provider.cachedPreview(for: $0) !== $1 { self.delivered.append(0) }
            }
            guard let task else { return nil }
            var isDone = false
            Task { @MainActor in
                await task.value
                isDone = true
            }
            WindowPreviewTests.spin { isDone }
            return asked
        }

        func size(_ id: CGWindowID) -> CGSize? {
            provider.cachedPreview(for: id).map { CGSize(width: $0.width, height: $0.height) }
        }
        func forgetAsked() { asked = [] }
    }

    @discardableResult
    static func spin(for seconds: TimeInterval = 5, until condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition() {
            guard Date() < deadline else { return false }
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.005))
        }
        return true
    }

    private static func image(_ width: Int, _ height: Int, gray: CGFloat = 0.4, tilted: Bool = false) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let size = CGSize(width: width, height: height)
        context.setFillColor(CGColor(gray: gray, alpha: 1))
        guard tilted else {
            context.fill(CGRect(origin: .zero, size: size))
            return context.makeImage()!
        }
        // Stage Manager's artwork: a sheared window on transparency, here with a white strip along its top.
        let lean = size.width / 4
        func band(from low: CGFloat, to high: CGFloat) {
            context.addLines(between: [CGPoint(x: lean * low / size.height, y: low),
                                       CGPoint(x: size.width - lean + lean * low / size.height, y: low),
                                       CGPoint(x: size.width - lean + lean * high / size.height, y: high),
                                       CGPoint(x: lean * high / size.height, y: high)])
            context.fillPath()
        }
        band(from: 0, to: size.height)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        band(from: size.height * 0.75, to: size.height)
        return context.makeImage()!
    }

    /// An image that says when its pixels are first read.
    private static func image(_ width: Int, _ height: Int, onRead: @escaping () -> Void) -> CGImage {
        let info = Unmanaged.passRetained(onRead as AnyObject).toOpaque()
        var callbacks = CGDataProviderSequentialCallbacks(version: 0, getBytes: { info, buffer, count in
            (Unmanaged<AnyObject>.fromOpaque(info!).takeUnretainedValue() as! () -> Void)()
            memset(buffer, 255, count)
            return count
        }, skipForward: { _, count in count }, rewind: { _ in }, releaseInfo: {
            Unmanaged<AnyObject>.fromOpaque($0!).release()
        })
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: CGDataProvider(sequentialInfo: info, callbacks: &callbacks)!, decode: nil,
                       shouldInterpolate: false, intent: .defaultIntent)!
    }

    static func run(_ suite: TestSuite) {
        SwitcherDesktop.use { captureChecks(suite, Rig($0)) }
        SwitcherDesktop.use { stripChecks(suite, Rig($0)) }
        SwitcherDesktop.use { matchChecks(suite, $0) }
        SwitcherDesktop.use { stopChecks(suite, Rig($0)) }
        SwitcherDesktop.use { warmingChecks(suite, Rig($0)) }
    }

    /// Windows are 900 by 600 points.
    private static func captureChecks(_ suite: TestSuite, _ rig: Rig) {
        rig.direct = [1: image(1800, 1200), 2: image(1800, 200), 3: image(1800, 200)]
        rig.desktop[3].isMinimized = true
        let whole = CGRect(x: 0, y: 0, width: 1000, height: 500)
        rig.share(2, frame: whole, image(640, 320))
        rig.share(4, frame: CGRect(x: 0, y: 0, width: 1, height: 1), image(300, 100))
        suite.expect(rig.refresh([1, 2, 3, 4, 1]) == ["1", "2", "3", "4", "2 at 640x320", "4 at 640x427"],
                     "each window is captured once; a clipped or missing capture is asked for again, at its real "
                         + "shape: \(rig.asked)")
        suite.expect(rig.delivered == [1, 3, 2, 4], "every thumbnail is delivered as it is kept: \(rig.delivered)")
        suite.expect(rig.size(1) == CGSize(width: 640, height: 426) && rig.size(3) == CGSize(width: 640, height: 71)
                        && rig.size(4) == CGSize(width: 300, height: 100),
                     "a thumbnail keeps its shape, is scaled down to the limit and never up")
        suite.expect(rig.provider.cachedPreview(for: 1)?.bitmapInfo.contains(.byteOrder32Little) == true,
                     "thumbnails are stored in the display's own pixel layout")

        rig.shareable = nil
        suite.expect(rig.refresh([5]) == ["5"] && rig.delivered.isEmpty && rig.size(5) == nil,
                     "a window nothing can capture stays without a thumbnail")
        rig.desktop.windows.removeAll { $0.id == 2 }
        rig.refresh([1])
        suite.expect(rig.size(2) == nil && rig.size(3) != nil,
                     "a refresh forgets closed windows and keeps those it was not asked for")
        rig.direct[1] = image(900, 600, gray: 0.9)
        rig.refresh([1])
        suite.expect(rig.provider.cachedPreview(for: 1).map(brightness) ?? 0 > 200,
                     "and replaces a thumbnail that is out of date")

        // Room for 48: the one shown last stays, though it was captured first.
        let many = (100..<149).map { CGWindowID($0) }
        rig.desktop.addApp(40, "Crowd", windows: many)
        rig.desktop.windows.removeAll { $0.owner != 40 }
        for id in many { rig.direct[id] = image(90, 60) }
        rig.refresh(Array(many.dropLast()))
        _ = rig.provider.cachedPreview(for: 100)
        rig.refresh([148])
        rig.refresh([148])
        suite.expect(many.filter { rig.size($0) == nil } == [101],
                     "past the limit the thumbnail not used for longest goes: \(many.filter { rig.size($0) == nil })")
    }

    private static func stripChecks(_ suite: TestSuite, _ rig: Rig) {
        let artwork = image(240, 160, tilted: true)
        rig.direct = [1: artwork, 2: image(900, 600), 3: image(1800, 100)]
        rig.share(3, frame: CGRect(x: 0, y: 0, width: 900, height: 600), artwork)
        rig.refresh([1, 2, 3])
        suite.expect(rig.asked.last == "3 at 640x427" && Set(rig.delivered) == [1, 2, 3],
                     "Stage Manager's artwork stands in for a window without a thumbnail, whichever way it came")
        for id in [1, 3] as [CGWindowID] {
            guard let upright = rig.provider.cachedPreview(for: id),
                  let alpha = SwitcherSupport.alpha(of: upright, width: 40, height: 40) else {
                suite.expect(false, "window \(id) has an upright thumbnail")
                continue
            }
            let corners = [41, 78, 1521, 1558].map { alpha[$0] }
            suite.expect(corners.allSatisfy { $0 > 240 }, "the artwork is shown upright, without its slanted sides")
            suite.expect((400...720).contains(upright.width) && upright.width > upright.height,
                         "and larger than the strip draws it: \(upright.width)x\(upright.height)")
            let top = upright.cropping(to: CGRect(x: upright.width / 4, y: 8, width: upright.width / 2, height: 16))!
            let bottom = upright.cropping(to: CGRect(x: upright.width / 4, y: upright.height - 24,
                                                     width: upright.width / 2, height: 16))!
            suite.expect(brightness(top) > brightness(bottom) + 60, "the right way up")
        }
        let real = rig.provider.cachedPreview(for: 2)
        rig.direct[2] = artwork
        rig.refresh([2])
        suite.expect(rig.delivered.isEmpty && rig.provider.cachedPreview(for: 2) === real,
                     "the artwork never replaces a real thumbnail")
    }

    private static func brightness(_ image: CGImage) -> Int {
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return Int(pixel[0])
    }

    /// Window 1 is "Editor 1" of process 10 at (20, 20), 900 by 600.
    private static func matchChecks(_ suite: TestSuite, _ desktop: SwitcherDesktop) {
        let near = CGRect(x: 40, y: 30, width: 900, height: 600), far = CGRect(x: 600, y: 20, width: 900, height: 600)
        typealias Window = (id: CGWindowID, pid: pid_t, title: String, frame: CGRect)
        let cases: [(name: String, windows: [Window], chosen: CGWindowID?)] = [
            ("its own id before a title", [(8, 10, "Editor 1", near), (1, 10, "", far)], 1),
            ("its title before its place", [(8, 10, "", near), (9, 10, " Editor 1\n", far)], 9),
            ("the closest place", [(7, 10, "a", far), (8, 10, "b", near.offsetBy(dx: 30, dy: 0)), (9, 10, "c", near)],
             9),
            ("the only window of its app", [(8, 10, "", far), (9, 20, "Editor 1", near)], 8),
            ("nothing when its app's windows are all elsewhere", [(8, 10, "", far), (9, 10, "", far)], nil),
            ("nothing of another app", [(9, 20, "Editor 1", near)], nil),
        ]
        let rig = Rig(desktop)
        for entry in cases {
            rig.shareable = []
            for window in entry.windows {
                rig.share(window.id, pid: window.pid, title: window.title, frame: window.frame, image(90, 60))
            }
            let expected = ["1"] + (entry.chosen.map { ["\($0) at 640x427"] } ?? [])
            suite.expect(rig.refresh([1]) == expected, "a window the list knows by another id is matched by "
                            + "\(entry.name): \(rig.asked)")
        }
        desktop[1].title = " "
        rig.shareable = []
        rig.share(8, title: "", frame: far, image(90, 60))
        rig.share(9, title: "", frame: far, image(90, 60))
        suite.expect(rig.refresh([1]) == ["1"], "two windows without a title do not match by it")
    }

    private static func stopChecks(_ suite: TestSuite, _ rig: Rig) {
        for id in 1...5 { rig.direct[CGWindowID(id)] = image(900, 600) }
        rig.mayCapture = false
        suite.expect(rig.refresh([1]) == nil, "nothing is captured without the permission or anyone to see it")
        rig.mayCapture = true

        // Each list pauses only its own captures. A runtime is told apart by its path.
        let java = "/Library/Java/temurin-25/bin/java"
        let defaults = UserDefaults.standard
        defaults.set(["com.example.vault"], forKey: DefaultsKey.windowPreviewExcludedApps)
        defaults.set(["com.example.game", java], forKey: DefaultsKey.switcherPreviewExcludedApps)
        defer {
            defaults.removeObject(forKey: DefaultsKey.windowPreviewExcludedApps)
            defaults.removeObject(forKey: DefaultsKey.switcherPreviewExcludedApps)
        }
        rig.desktop.addApp(30, "Front")
        rig.desktop.frontmost = 30
        for (id, path, dock, switcher) in [("com.example.vault", nil, true, false),
                                           ("com.example.game", nil, false, true),
                                           (nil, java, false, true), ("net.java.openjdk.cmd", java, false, true),
                                           ("com.example.other", nil, false, false)]
            as [(String?, String?, Bool, Bool)] {
            rig.desktop.apps[30]?.bundleID = id
            rig.desktop.apps[30]?.executablePath = path
            suite.expect((rig.refresh([1], key: DefaultsKey.windowPreviewExcludedApps) == nil) == dock
                            && (rig.refresh([1]) == nil) == switcher,
                         "\(id ?? path ?? "") pauses the captures of the list it is on")
        }

        rig.beforeCapture = { if $0 == 2 { rig.desktop.apps[30]?.bundleID = "com.example.game" } }
        suite.expect(rig.refresh([1, 2, 3]) == ["1", "2"], "an app that comes forward pauses the captures under way")
        rig.desktop.apps[30]?.bundleID = "com.example.other"
        rig.direct[2] = nil
        rig.share(2, image(90, 60))
        suite.expect(rig.refresh([1, 2]) == ["1", "2"], "the second way of capturing pauses too")

        rig.desktop.apps[30]?.bundleID = "com.example.other"
        var task: Task<Void, Never>?
        rig.beforeCapture = { if $0 == 4 { task?.cancel() } }
        var wasRead = false
        rig.direct[4] = image(900, 600) { wasRead = true }
        rig.forgetAsked()
        var delivered: [CGWindowID] = [], isDone = false
        task = rig.provider.refreshPreviews(for: [3, 4, 5].map(rig.item), maxPixelSize: 640,
                                            excludedAppsKey: DefaultsKey.switcherPreviewExcludedApps) { id, _ in
            delivered.append(id)
        }
        Task { @MainActor in
            await task?.value
            isDone = true
        }
        suite.expect(spin { isDone } && rig.asked == ["3", "4"] && delivered == [3] && rig.size(4) == nil,
                     "a cancelled refresh keeps nothing more and stops: \(rig.asked)")
        suite.expect(!wasRead, "and does not even look at the capture it waited for")
    }

    private static func warmingChecks(_ suite: TestSuite, _ rig: Rig) {
        let desktop = rig.desktop
        rig.direct = [1: image(1800, 1200), 2: image(1800, 100)]
        for id in 3...5 { rig.direct[CGWindowID(id)] = image(900, 600) }
        /// Lets a warm-up run its course, or gives one that should not happen some time.
        func settle(until isDone: (() -> Bool)? = nil) {
            spin(for: isDone == nil ? 0.15 : 5) {
                desktop.settle()
                return isDone?() ?? false
            }
        }
        desktop.activate(20)
        rig.provider.startWarming()
        rig.provider.startWarming()
        desktop.advance(by: 0.5)
        desktop.activate(10)
        desktop.advance(by: 0.8)
        settle()
        suite.expect(rig.asked.isEmpty, "an app that came forward is left to settle first")
        desktop.advance(by: 0.1)
        settle { rig.size(4) != nil }
        suite.expect(rig.asked == [1, 2, 3, 4].map { "\($0) only if free" },
                     "only the last app's windows are captured, giving way to other captures: \(rig.asked)")
        suite.expect(rig.size(1) == CGSize(width: 640, height: 426) && rig.size(2) == nil && rig.size(4) != nil,
                     "whole windows are kept, and a clipped one is left out")

        desktop.windows.removeAll { $0.id == 3 }
        rig.forgetAsked()
        desktop.activate(20)
        desktop.advance(by: 0.9)
        settle { rig.size(5) != nil && rig.size(3) == nil }
        suite.expect(rig.asked == ["5 only if free"] && rig.size(3) == nil && rig.size(1) != nil,
                     "a warm-up forgets closed windows and keeps other apps' thumbnails")

        for (name, change, restore) in [
            ("without the permission or anyone to see it", { rig.mayCapture = false }, { rig.mayCapture = true }),
            ("while an excluded app is in front", { desktop.apps[20]?.bundleID = "com.example.vault" },
             { desktop.apps[20]?.bundleID = "com.example.mail" }),
            ("after the switcher is turned off", { rig.provider.stopWarming() }, {}),
        ] as [(String, () -> Void, () -> Void)] {
            UserDefaults.standard.set(["com.example.vault"], forKey: DefaultsKey.switcherPreviewExcludedApps)
            rig.forgetAsked()
            desktop.activate(20)
            desktop.advance(by: 0.5)
            change()
            desktop.advance(by: 0.5)
            settle()
            suite.expect(rig.asked.isEmpty, "nothing is warmed \(name)")
            restore()
        }
        UserDefaults.standard.removeObject(forKey: DefaultsKey.switcherPreviewExcludedApps)
        suite.expect(!desktop.isObservingActivations, "nor does it listen for apps any more")
    }
}
