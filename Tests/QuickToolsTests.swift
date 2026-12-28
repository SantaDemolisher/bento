// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
@testable import Bento

/// Middle click, the color picker, text and codes read from the screen, plain
/// paste, the launcher grid and the two small exception lists.
enum QuickToolsTests {
    private typealias Tools = QuickToolsSupport

    static func run(_ suite: TestSuite) {
        middleClickChecks(suite)
        colorChecks(suite)
        recognizedTextChecks(suite)
        pasteChecks(suite)
        gridChecks(suite)
        exceptionChecks(suite)
    }

    private static func middleClickChecks(_ suite: TestSuite) {
        for (fingers, age, settled, sinceLast, systemDrag, action, name) in [
            (3, 0.05, 0.2, nil, false, .transform, "a settled three-finger press is a middle click"),
            (2, 0.05, 0.2, nil, false, .passThrough, "two fingers are left alone"),
            (4, 0.05, 0.2, nil, false, .passThrough, "and so are four"),
            (3, 1.0, 0.2, nil, false, .passThrough, "a stale contact frame means the fingers are gone"),
            (3, 0.05, 0.01, nil, false, .passThrough, "a click arriving with the third finger is none"),
            (3, 0.05, 0.2, 0.1, false, .swallow, "the tap-to-click bounce after a middle click is dropped"),
            (3, 0.05, 0.2, 0.5, false, .transform, "a deliberate second press counts"),
            (1, 0.05, 0, 0.1, false, .passThrough, "one-finger clicks are never swallowed"),
            (3, 0.05, 0.2, nil, true, .passThrough, "three fingers belong to the system's three-finger drag"),
            (4, 0.05, 0.2, nil, true, .transform, "which moves the middle click to four"),
            (4, 0.05, 0.01, nil, true, .passThrough, "once the fourth has settled"),
            (4, 0.05, 0.2, 0.1, true, .swallow, "with the bounce dropped there too"),
        ] as [(Int, TimeInterval, TimeInterval, TimeInterval?, Bool, MiddleClickClickAction, String)] {
            suite.expect(MiddleClickSupport.actionForClick(fingerCount: fingers, frameAge: age, settledFor: settled,
                                                           sinceLastTransformEnd: sinceLast,
                                                               systemDragGestureEnabled: systemDrag)
                            == action, name)
        }
    }

    private static func colorChecks(_ suite: TestSuite) {
        for (red, green, blue, format, bare, text) in [
            (1, 0, 0, .hex, false, "#FF0000"), (1, 0, 0, .hex, true, "FF0000"),
                (1.4, -0.2, 0.5, .hex, false, "#FF0080"),
            (0.2, 0.4, 0.6, .rgb, false, "rgb(51, 102, 153)"), (0.2, 0.4, 0.6, .rgb, true, "rgb(51, 102, 153)"),
            (1, 0, 0, .hsl, false, "hsl(0, 100%, 50%)"), (0, 0.5, 0, .hsl, false, "hsl(120, 100%, 25%)"),
            (0.25, 0.5, 0.75, .swiftui, false, "Color(red: 0.250, green: 0.500, blue: 0.750)"),
        ] as [(Double, Double, Double, ColorCopyFormat, Bool, String)] {
            let copied = ColorValue.string(red: red, green: green, blue: blue, format: format, bareHex: bare)
            suite.expect(copied == text, "a color copies as \(text), not \(copied)")
        }
        suite.expect(ColorCopyFormat.sanitized("banana") == .hex, "an unknown stored format falls back to hex")
        // Sample known pixels, including an ICC profile, through the path that
        // color confirmation and the magnifier's readout share.
        for profile in [CGColorSpace.sRGB, CGColorSpace.displayP3] {
            let space = CGColorSpace(name: profile)!
            let layout = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue).union(.byteOrder32Little)
            let pixels = Data([0, 0, 255, 255, 153, 102, 51, 255] as [UInt8])
            let image = CGImage(width: 2, height: 1, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 8,
                                space: space,
                                bitmapInfo: layout, provider: CGDataProvider(data: pixels as CFData)!, decode: nil,
                                shouldInterpolate: false, intent: .defaultIntent)!
            let expected = NSColor(cgColor: CGColor(colorSpace: space,
                                                    components: [0.2, 0.4, 0.6, 1])!)!.usingColorSpace(.sRGB)!
            guard let sampled = Tools.sampledColor(in: image, x: 1, y: 0)?.usingColorSpace(.sRGB) else {
                suite.expect(false, "the chosen pixel is read in \(profile)")
                continue
            }
            for component in [\NSColor.redComponent, \.greenComponent, \.blueComponent] {
                suite.expectClose(sampled[keyPath: component], expected[keyPath: component],
                                  "a sampled pixel respects \(profile)")
            }
            if profile == CGColorSpace.sRGB {
                suite.expect(ColorValue.string(red: sampled.redComponent, green: sampled.greenComponent,
                                               blue: sampled.blueComponent,
                                               format: .hex) == "#336699", "a known sRGB pixel keeps its hex")
            }
        }
    }

    private static func recognizedTextChecks(_ suite: TestSuite) {
        typealias Line = Tools.RecognizedLine
        func check(_ lines: [Line], joined: Bool = false, _ expected: String, _ name: String) {
            let text = Tools.joinedRecognizedText(lines, removingLineBreaks: joined)
            suite.expect(text == expected, "\(name): '\(text)' is not '\(expected)'")
        }
        let lines = [Line(text: "world", x: 0.5, y: 0.8), Line(text: "hello", x: 0.1, y: 0.81),
                     Line(text: "below", x: 0.1, y: 0.4),
                     Line(text: "   ", x: 0.2, y: 0.6)]
        check(lines, "hello\nworld\nbelow", "lines join top to bottom, left to right, dropping blanks")
        check(lines, joined: true, "hello world below", "line breaks can become spaces")
        check([], "", "nothing joins to nothing")
        for (first, second, text) in [
            ("这是", "测试", "这是测试"), ("これは", "テストです", "これはテストです"), ("これは", "ﾃｽﾄです", "これはﾃｽﾄです"),
            ("이것은", "테스트입니다", "이것은 테스트입니다"), ("ㅋㅋ", "ㅎㅎ", "ㅋㅋ ㅎㅎ"), ("version", "版本", "version 版本"),
            ("Hello ", " world", "Hello world"), ("这是 ", " 测试", "这是测试"), ("이것은 ", " 테스트", "이것은 테스트"),
        ] {
            let pair = [Line(text: first, x: 0.1, y: 0.8), Line(text: second, x: 0.1, y: 0.4)]
            check(pair, joined: true, text,
                  "Chinese and Japanese lines join tightly, Korean and mixed seams keep one space")
            check(pair, first + "\n" + second, "line breaks and the space around them stay when removal is off")
        }

        // Rows closer than the tolerance must not sort by detection order.
        let close = [Line(text: "upper right", x: 0.8, y: 0.815), Line(text: "upper left", x: 0.5, y: 0.808),
                     Line(text: "lower left", x: 0.2, y: 0.801)]
        for order in [[0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0]] {
            let input = order.map { close[$0] }
            check(input, "upper left\nupper right\nlower left", "row order is independent of detection order \(order)")
            suite.expect(Tools.joinedBarcodePayloads(input.map { .init(payload: $0.text, x: $0.x, y: $0.y) })
                            == "upper left\nupper right\nlower left", "and so is that of codes")
        }
        suite.expect(Tools.joinedBarcodePayloads(lines.map { .init(payload: $0.text, x: $0.x,
                                                                   y: $0.y) }) == "hello\nworld\nbelow"
                        && Tools.joinedBarcodePayloads([]).isEmpty, "codes join the same way, dropping blanks")
        // Only http and https open, so a scanned code can never launch another scheme.
        for (payload, url) in [("https://example.com/menu", "https://example.com/menu"),
                               (" http://example.com ", "http://example.com"),
                               ("WIFI:S:Net;T:WPA;P:secret;;", nil), ("mailto:a@b.com", nil), ("just some text", nil),
                                   ("example.com", nil)] {
            suite.expect(Tools.openableURL(from: payload)?.absoluteString == url,
                         "'\(payload)' opens \(url ?? "nothing")")
        }
    }

    private static func pasteChecks(_ suite: TestSuite) {
        for text in ["", " \n", "https://example.com/a.png", "data:image/png;base64,AAAA", "blob:https://example.com/1",
                     "IMG_1234.HEIC",
                     "photo.jpeg", "clip.mp4", "scan.pdf"] {
            suite.expect(Tools.isMediaTextFallback(text), "'\(text)' is the text a lone picture or clip carries")
        }
        for text in ["Total", "Total:", "1.2.3", "3.14", "e.g.", "Item\tQty\nA\t1", "see https://example.com",
                     "two words", "U.S.",
                     "example.com", "2.4GHz", "12.5kg", "config.yaml", "john@example.com"] {
            suite.expect(!Tools.isMediaTextFallback(text), "'\(text)' is copied text that still pastes plain")
        }
        // Paste plain delegates only to the universal ⌥⇧⌘V (shift = 1, option = 2,
        // control = 4, no command = 8 in the AX modifier mask); anything else in an
        // app's menus is some other edit command and must not be pressed.
        for (character, mask, enabled, matches) in [("V", 3, true, true), ("v", 3, true, true), ("V", 0, true, false),
                                                    ("V", 1, true, false),
                                                    ("V", 3 | 4, true, false), ("V", 3 | 8, true, false),
                                                        ("C", 3, true, false),
                                                    (nil, 3, true, false), ("V", nil, true, false),
                                                        ("V", 3, false, false)]
            as [(String?, UInt32?, Bool, Bool)] {
            suite.expect(Tools.isMatchStyleEquivalent(commandCharacter: character, modifierMask: mask,
                                                      isEnabled: enabled) == matches,
                         "\(character ?? "no key") with mask \(mask.map(String.init) ?? "none"), enabled \(enabled), pastes matching "
                             + "style: \(matches)")
        }
    }

    private static func gridChecks(_ suite: TestSuite) {
        // 8 items in 3 columns are rows of 3, 3 and 2.
        for (index, count, direction, next) in [
            (0, 8, .right, 1), (2, 8, .right, 2), (3, 8, .left, 3), (1, 8, .down, 4), (7, 8, .down, 7), (4, 8, .up, 1),
                (6, 8, .right, 7),
            (99, 8, .left, 6), (0, 0, .down, 0),
        ] as [(Int, Int, QuickToolsSupport.GridDirection, Int)] {
            suite.expect(Tools.gridIndex(after: index, count: count, columns: 3, direction: direction) == next,
                         "\(direction) from \(index) of \(count) lands on \(next), without wrapping")
        }
        suite.expect(Tools.hiddenIDs(from: "a,b,,c") == ["a", "b", "c"] && Tools.serializeHiddenIDs(["b", "a"]) == "a,b"
                        && Tools.hiddenIDs(from: Tools.serializeHiddenIDs(["x", "y"])) == ["x", "y"],
                     "the hidden set drops empties, is written in a stable order and round-trips")
    }

    private static func exceptionChecks(_ suite: TestSuite) {
        for (app, excluded) in [("com.example.game", true), ("com.example.editor", false), (nil, false)] {
            suite.expect(WindowMaximizerSupport.excludes(bundleIdentifier: app,
                                                         excludedBundleIdentifiers: [" com.example.game "]) == excluded,
                         "the native green button \(excluded ? "stays" : "is overridden") for "
                             + "\(app ?? "an unknown app")")
        }
        let target = CGSize(width: 1871, height: 1049)
        for (width, height, overshoots) in [(1920, 1049, true), (1873, 1049, true), (1871, 1080, true),
                                            (1871, 1049, false),
                                            (1870, 1049, false), (936, 1049, false)] {
            suite.expect(WindowMaximizerSupport.overshoots(CGSize(width: width, height: height),
                                                           target: target) == overshoots,
                         "\(width)x\(height) \(overshoots ? "is" : "is not") left partly under the Dock, whatever the "
                             + "frame tolerance")
        }
        let approach = WindowMaximizerSupport.approachOrigin(for: CGPoint(x: 0, y: 31), tolerance: 4)
        suite.expect(approach.x + target.width < 1870 && approach.y + target.height < 1080 && abs(approach.x) <= 4
                        && abs(approach.y - 31) <= 4,
                            "the approach keeps the target size clear of the Dock edge, a tolerance away")

        // Java's launcher carries an Info.plist of its own, and a JVM that AWT
        // registers reports a bundle identifier that every Java program on
        // that runtime shares (issue #1009).
        let runtimes = "/Users/tester/Library/Application Support/PrismLauncher/java/"
        let gamma = runtimes + "java-runtime-gamma/bin/java", legacy = runtimes + "jre-legacy/bin/java"
        for (id, path, listed, matches) in [
            ("com.example.game", nil, "com.example.game", true), ("com.example.editor", nil, "com.example.game", false),
            (nil, nil, "com.example.game", false), (nil, "/Applications/Game", "/Applications/Game", true),
            ("net.java.openjdk.java", gamma, gamma, true), ("net.java.openjdk.java", legacy, gamma, false),
        ] as [(String?, String?, String, Bool)] {
            suite.expect(WindowLayoutIgnoredApps.matches(bundleID: id, executablePath: path, apps: [listed]) == matches,
                         "window layout \(matches ? "pauses" : "stays on") for \(id ?? path ?? "an unknown app") with "
                             + "\(listed) listed")
        }
        var pathWasRead = false
        _ = WindowLayoutIgnoredApps.matches(bundleID: "com.example.editor",
                                            executablePath: { pathWasRead = true; return gamma }(),
                                            apps: ["com.example.game"])
        suite.expect(!pathWasRead, "the focused program's path is read only while a program is listed by its path")
    }
}
