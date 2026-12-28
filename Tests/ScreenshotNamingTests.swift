// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
@testable import Bento

enum ScreenshotNamingTests {
    private typealias Block = ScreenshotTitle.Block

    static func run(_ suite: TestSuite) {
        titles(suite)
        privacy(suite)
        surroundings(suite)
        history(suite)
        settings(suite)
        var finished = false
        Task { @MainActor in
            await suggestions(suite)
            await files(suite)
            finished = true
        }
        let deadline = Date().addingTimeInterval(20)
        while !finished && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        suite.expect(finished, "screenshot naming checks finish")
    }

    /// Lines from top to bottom, each with a height.
    private static func page(_ lines: [(String, CGFloat)]) -> [Block] {
        var top: CGFloat = 0.95
        return lines.map { text, height in
            defer { top -= height + 0.03 }
            return Block(text: text, box: CGRect(x: 0.05, y: top - height, width: 0.5, height: height))
        }
    }

    private static func titles(_ suite: TestSuite) {
        let rubric = page([("File Edit View Insert Format Help", 0.02), ("Chem Lab Grading Rubric", 0.05),
                           ("Each report is graded out of 40 points.", 0.02), ("10 points for units", 0.02)])
        suite.expect(ScreenshotTitle.prominent(in: rubric) == .init(title: "Chem Lab Grading Rubric", isHeading: true),
                     "the heading names a page, not its menu bar")
        let wrapped = [Block(text: "Octopuses Rearrange Their", box: CGRect(x: 0.05, y: 0.8, width: 0.6, height: 0.06)),
                       Block(text: "Dens in Winter", box: CGRect(x: 0.05, y: 0.735, width: 0.4, height: 0.06)),
                       Block(text: "By R. Alder", box: CGRect(x: 0.05, y: 0.6, width: 0.2, height: 0.025)),
                       Block(text: "Divers tracked forty animals", box: CGRect(x: 0.05, y: 0.55, width: 0.6, height: 0.025))]
        suite.expect(ScreenshotTitle.prominent(in: wrapped)?.title == "Octopuses Rearrange Their Dens in Winter",
                     "a heading on two lines is one name, without the byline")
        let code = page([("import Foundation", 0.02), ("struct TideTable {", 0.02), ("var readings: [Double] = []", 0.02), ("}", 0.02)])
        suite.expect(ScreenshotTitle.prominent(in: code)?.title == "TideTable code", "code is named after what it declares")
        let failure = page([("$ python train.py", 0.02), ("import numpy", 0.02), ("ValueError: shapes do not match", 0.02)])
        suite.expect(ScreenshotTitle.prominent(in: failure)?.title == "ValueError - shapes do not match",
                     "a failed command is named after its error")
        suite.expect(ScreenshotTitle.prominent(in: page([("42 17 88", 0.05), ("OK", 0.02), ("Cancel", 0.02)])) == nil
                && ScreenshotTitle.prominent(in: []) == nil, "numbers and buttons alone give no name")

        suite.expect(ScreenshotTitle.cleaned("Notes/2026: a\u{202E}b\\c plan") == "Notes-2026 - ab-c plan",
                     "a name holds nothing a file name or a reader trips over")
        suite.expect(ScreenshotTitle.cleaned("..hidden plan..") == "hidden plan", "a name never hides its file")
        let long = ScreenshotTitle.cleaned(String(repeating: "word ", count: 40)) ?? ""
        suite.expect(long.count <= ScreenshotTitle.maximumLength && long.hasSuffix("word"), "a long line ends at a word")
        suite.expect((ScreenshotTitle.cleaned(String(repeating: "旅", count: 200)) ?? "").utf8.count <= 180,
                     "a long name without spaces still fits the file system")
        let date = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 12))!
        suite.expect(ScreenshotTitle.fileName(title: "Rubric", app: "Safari", date: date, fileExtension: "png")
                == "Rubric - Safari 2026-12-28.png"
                && ScreenshotTitle.fileName(title: "Rubric in Safari", app: "Safari", date: nil, fileExtension: "jpg")
                == "Rubric in Safari.jpg", "app and date join the name, and an app is not said twice")
        suite.expect(ScreenshotTitle.isGrounded("Dinner plans for four", in: "book a table for four, dinner friday")
                && !ScreenshotTitle.isGrounded("Dinner plans in Oslo", in: "book a table for four, dinner friday plans"),
                     "a place the picture never mentions rejects the model's name")
        let mixed = ScreenshotTitle.restoringLatin([Block(text: "АРІ keys for the console", box: .zero)])
        let russian = [Block(text: "Привет", box: .zero)]
        suite.expect(mixed[0].text == "API keys for the console" && ScreenshotTitle.restoringLatin(russian) == russian,
                     "lookalike letters are put back only in Latin text")
    }

    private static func privacy(_ suite: TestSuite) {
        for (secret, line) in [
            ("jordan", "From jordan.p@examplemail.com about rent"), ("example.com", "See https://example.com/a?token=1 today"),
            ("340", "Call +1 (555) 340-2291 later"), ("4821", "Card 4929 1182 3344 4821 expires"),
            ("9aK2", "Production key sk-live-9aK2mPq77XbT41LwZ0 here"), ("hunter", "Password: hunter2 for wifi"),
            ("a81H", "Webhook a81Hd02kLpQx9930zzT rotate"), ("482913", "Your code is 482913 now"),
            ("48213", "Order 48213 has shipped"),
        ] {
            suite.expect(!ScreenshotTitle.redacted(line).contains(secret)
                    && ScreenshotTitle.cleaned(line)?.contains(secret) != true, "\(secret) stays out of names and search")
        }
        suite.expect(ScreenshotTitle.redacted("Household budget 2027") == "Household budget 2027", "a year stays")
    }

    private static func surroundings(_ suite: TestSuite) {
        typealias Window = ScreenshotSurroundings.Window
        func window(_ app: String, _ id: String, _ titles: [String] = [], _ frame: CGRect, layer: Int = 0) -> Window {
            Window(app: app, bundleID: id, titles: titles, frame: frame, layer: layer)
        }
        let whole = CGRect(x: 0, y: 0, width: 1000, height: 800), left = CGRect(x: 0, y: 0, width: 500, height: 800)
        let safari = window("Safari", "com.apple.Safari", ["Tide tables"], whole)
        let vault = window("1Password", "com.1password.1password", [], left)
        func forbids(_ windows: [Window], _ area: CGRect = whole, _ apps: Set<String> = []) -> Bool {
            ScreenshotSurroundings(windows: windows).forbidsNaming(of: area, excluding: apps)
        }
        suite.expect(!forbids([safari]) && forbids([vault, safari]) && forbids([], whole),
                     "a password manager in the picture means no name, and so does an unreadable window list")
        suite.expect(!forbids([safari, vault]) && !forbids([vault, safari], CGRect(x: 600, y: 0, width: 300, height: 300)),
                     "one that is covered or outside the picture does not matter")
        let panel = window("Bitwarden", "com.bitwarden.desktop", [], left, layer: 25)
        suite.expect(forbids([panel, safari]), "a floating panel counts too")
        suite.expect(forbids([safari], whole, ["com.apple.Safari"]), "an app on the person's own list is left out")
        suite.expect(forbids([window("Chrome", "com.google.Chrome", ["New tab", "News - Google Chrome (Incognito)"], whole)])
                && forbids([window("Firefox", "org.mozilla.firefox", ["News — Private Browsing"], whole)])
                && !forbids([window("Notes", "com.apple.Notes", ["Private window ideas"], whole)]),
                     "a private browser window is recognized by either title, and only in browsers")
        let browser = ScreenshotSurroundings(windows: [safari])
        suite.expect(browser.showsPrivateBadge(["Tides", " Private "], in: whole)
                && !browser.showsPrivateBadge(["Private lessons"], in: whole), "a private badge in the toolbar counts")
        let small = window("Notes", "com.apple.Notes", [], CGRect(x: 0, y: 0, width: 100, height: 100))
        suite.expect(ScreenshotSurroundings(windows: [small, safari]).subject(of: whole)?.app == "Safari"
                && ScreenshotSurroundings(windows: [small, safari]).subject(of: small.frame)?.app == "Notes",
                     "the app is the one that fills the picture")
        suite.expect(ScreenshotSurroundings.windowServerRect(CGRect(x: 10, y: 700, width: 50, height: 60), primaryHeight: 800)
                == CGRect(x: 10, y: 40, width: 50, height: 60), "the captured area is turned the window server's way up")
    }

    @MainActor private static func suggestions(_ suite: TestSuite) async {
        func title(_ blocks: [Block], model: String?) async -> String? {
            await ScreenshotNamer.suggestion(blocks: blocks, app: nil, askModel: { _ in model }).title
        }
        let chat = page([("Messages - Maya", 0.02), ("Dinner on Friday?", 0.02), ("Table for four please", 0.02)])
        let named = await title(chat, model: "Dinner plans for four")
        let invented = await title(chat, model: "Dinner plans in Oslo")
        let alone = await title(chat, model: nil)
        suite.expect(named == "Dinner plans for four", "the model names a picture without a heading")
        suite.expect(invented == "Messages - Maya" && alone == "Messages - Maya",
                     "without a model, or with an invented answer, the picture's own words are used")
        let heading = await title(page([("Q3 Regional Sales", 0.05), ("North", 0.02), ("South", 0.02)]), model: "North and South")
        suite.expect(heading == "Q3 Regional Sales", "a heading needs no second opinion")
        let photo = await title([], model: "A made-up name")
        suite.expect(photo == nil, "a photo without words keeps its dated name")

        let slow = Task { () -> Int in try? await Task.sleep(nanoseconds: 5_000_000_000); return 1 }
        let start = Date()
        let late = await ScreenshotNamer.value(of: slow, within: 0.1)
        slow.cancel()
        let quick = await ScreenshotNamer.value(of: Task { 2 }, within: 5)
        suite.expect(late == nil && Date().timeIntervalSince(start) < 3 && quick == 2, "a slow answer is not waited for")
    }

    @MainActor private static func files(_ suite: TestSuite) async {
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appendingPathComponent("ScreenshotNaming-\(UUID().uuidString)")
        try? manager.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: folder) }
        func write(_ name: String, _ text: String = "png") -> URL {
            let url = folder.appendingPathComponent(name)
            try? Data(text.utf8).write(to: url)
            return url
        }
        func text(_ name: String) -> String? { try? String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8) }

        _ = write("Rubric.png", "someone else's")
        let saved = SavedScreenshot(url: write("Screenshot 1.png", "mine"))
        let renamed = await saved.rename(to: "Rubric.png", isInUse: { _ in false })
        suite.expect(renamed && saved.url.lastPathComponent == "Rubric 2.png" && text("Rubric 2.png") == "mine"
                && text("Rubric.png") == "someone else's", "a taken name gets a number and replaces nothing")
        let undone = await saved.restoreName()
        suite.expect(undone && text("Screenshot 1.png") == "mine" && saved.url == saved.original, "Undo puts the first name back")

        let busy = await saved.rename(to: "Busy.png", isInUse: { _ in true })
        suite.expect(!busy && text("Screenshot 1.png") == "mine", "a file another app has open keeps its name")
        try? Data("edited".utf8).write(to: saved.url, options: .atomic)
        let edited = await saved.rename(to: "Edited.png", isInUse: { _ in false })
        suite.expect(!edited && text("Screenshot 1.png") == "edited", "a file changed since the save is left alone")
        let moved = SavedScreenshot(url: write("Screenshot 2.png"))
        _ = await moved.rename(to: "Screenshot 2b.png", isInUse: { _ in false })
        try? manager.moveItem(at: moved.url, to: folder.appendingPathComponent("Mine.png"))
        let missing = await moved.rename(to: "Moved.png", isInUse: { _ in false })
        suite.expect(!missing && text("Mine.png") == "png", "a file the person moved is left alone")

        let reader = Process()
        reader.executableURL = URL(fileURLWithPath: "/usr/bin/tail")
        let open = write("Open.png")
        reader.arguments = ["-f", open.path]
        reader.standardOutput = FileHandle.nullDevice
        suite.expect(!SavedScreenshot.isOpenElsewhere(open), "a file nobody has open is free")
        try? reader.run()
        let deadline = Date().addingTimeInterval(8)
        var isSeen = false
        while !isSeen, Date() < deadline {
            isSeen = SavedScreenshot.isOpenElsewhere(open)
            if !isSeen { try? await Task.sleep(nanoseconds: 20_000_000) }
        }
        suite.expect(isSeen, "a file another program reads is seen as in use")
        reader.terminate()
        reader.waitUntilExit()
    }

    private static func history(_ suite: TestSuite) {
        let old = #"[{"id":"6F1B8E9A-0C53-4C0B-9C70-2F8C1C1A0001","kind":"screenshot","createdAt":1,"screenshotName":"a.png"}]"#
        let entries = try? JSONDecoder().decode([RecentCaptureEntry].self, from: Data(old.utf8))
        suite.expect(entries?.count == 1 && entries?[0].title == nil, "a history from before names still loads")
        guard var entry = entries?.first else { return }
        entry.title = "Café rubric"
        entry.text = "Units on every column"
        entry.savedPath = "/tmp/Private folder/Café rubric.png"
        let again = try? JSONDecoder().decode(RecentCaptureEntry.self, from: JSONEncoder().encode(entry))
        suite.expect(again == entry, "names, words and places survive a relaunch")
        suite.expect(entry.matches("cafe") && entry.matches("column rubric") && entry.matches("")
                && !entry.matches("rubric invoice") && !entry.matches("private folder"),
                     "every word typed must be in the name or the picture, and folders are not searched")
        let rows = ScreenshotLauncherProvider.rows(for: [entry, entries![0]])
        suite.expect(rows.map(\.title) == ["Café rubric"] && rows[0].keywords.contains("every column")
                && CommandBarPreferences.source(ofRowID: rows[0].id) == .screenHistory && !rows[0].countsUsage,
                     "the launcher offers named captures and keeps no habit of them")
    }

    private static func settings(_ suite: TestSuite) {
        let defaults = UserDefaults.standard
        let keys = [DefaultsKey.screenshotAutoName, DefaultsKey.screenshotFileNamePattern,
                    DefaultsKey.screenshotAutoNameOverPattern, AppFeature.screenshot.availabilityKey]
        let before = keys.map { defaults.object(forKey: $0) }
        defer { for (key, value) in zip(keys, before) { defaults.set(value, forKey: key) } }
        keys.forEach { defaults.removeObject(forKey: $0) }
        defaults.set(true, forKey: AppFeature.screenshot.availabilityKey)
        let image = CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
        ScreenshotNamer.shared.captureWillBegin()
        suite.expect(!ScreenshotNamer.isEnabled() && ScreenshotNamer.shared.begin(image, id: UUID(), area: .zero) == nil,
                     "naming is off until asked for, and off starts nothing")
        defaults.set(true, forKey: DefaultsKey.screenshotAutoName)
        suite.expect(ScreenshotNamer.shared.begin(image, id: UUID(), area: .zero) == nil,
                     "a picture whose surroundings were never noted is not named")
        ScreenshotNamer.shared.captureWillBegin()
        defaults.set(false, forKey: DefaultsKey.screenshotAutoName)
        suite.expect(ScreenshotNamer.shared.begin(image, id: UUID(), area: .zero) == nil,
                     "switching it off while choosing an area stops that capture's name")
        defaults.set(true, forKey: DefaultsKey.screenshotAutoName)
        suite.expect(ScreenshotNamer.renamesFiles(), "without a pattern files are renamed")
        defaults.set("Shot %#", forKey: DefaultsKey.screenshotFileNamePattern)
        suite.expect(!ScreenshotNamer.renamesFiles(), "somebody's own name pattern is kept")
        defaults.set(true, forKey: DefaultsKey.screenshotAutoNameOverPattern)
        suite.expect(ScreenshotNamer.renamesFiles(), "unless they ask")
        defaults.set(false, forKey: AppFeature.screenshot.availabilityKey)
        suite.expect(!ScreenshotNamer.isEnabled(), "with the screenshot tool uninstalled nothing is named")
    }
}
