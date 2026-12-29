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
            await privatePictures(suite)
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
        for (line, name) in [("..hidden plan..", "hidden plan"), ("(.env values for the staging server", "env values for the staging server"),
                             ("(.env and .env.local are never read by the build, so set them in the dashboard)",
                              "env and .env.local are never read by the build, so set"), ("Setup guide (", "Setup guide")] {
            suite.expect(ScreenshotTitle.cleaned(line) == name, "\(line) neither hides its file nor ends oddly")
        }
        suite.expect(ScreenshotTitle.fileName(title: "What is \"DNS\"? How <it> works*", app: nil, date: nil, fileExtension: "png")
                == "What is DNS How it works.png"
                && ScreenshotTitle.fileName(title: "\".env\" notes", app: nil, date: nil, fileExtension: "png") == "env notes.png",
                     "a file name also suits Windows, and never starts with a dot")
        let menu = page([("Slack File Edit View Go History Window Help", 0.02), ("Weekly plan for the harbour", 0.02), ("Bring maps", 0.02)])
        suite.expect(ScreenshotTitle.prominent(in: menu)?.title == "Weekly plan for the harbour", "a menu bar with the app's name is no title")
        let close = page([("Tide notes", 0.029), ("Low water at noon", 0.02), ("High water at six", 0.02)])
        suite.expect(ScreenshotTitle.prominent(in: close) == .init(title: "Tide notes", isHeading: false),
                     "a slightly larger line is a candidate, not certain enough to skip the model")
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

    /// Pictures that must never be named and whose words are never stored.
    private static let secrets: [[String]] = [
        ["Wi-Fi", "Password", "blueotterlamp"], ["Your temporary password is", "sunflowerBoat"], ["Password BlueOtterLamp77"],
        ["Here is your new password", "sunflowerBoat"], ["Wi-Fi password otterlamp"], ["The password was changed to otterlamp"],
        ["DB_PASSWORD=BlueOtterLamp"], ["SECRET_KEY=harbourlamp"], ["\"password\": \"summerlamp\""], ["My password is: hunter2"],
        ["Passwort", "Otterlampe"], ["パスワード", "kawauso"], ["pwd: harbour"], ["API keys", "Rotate every 90 days"], ["Access token", "abc"],
        ["services:", "DB_PASS: otterlamp", "SMTP_PASS: \"bluewhale\""], ["Maya", "the wifi pass is otterlamp88"], ["the wifi pass is otterlamp"],
        ["Wireless - General", "WPA Pre-Shared Key", "blueotterlamp"], ["WPA Pre-Shared Key blueotterlamp"], ["Network key: otterlamp88"],
        ["SENDGRID_KEY: otterlamp"], ["MYSQL_ROOT_PW=otterlamp"], ["apiKey: \"otterlamp\""], ["clientSecret = otterlamp"], ["dbPass: otterlamp"],
        ["Use code 482 913 to sign in"], ["Your sign in code: 482 913"], ["482-913"], ["4821 is your Acme code, do not share it"],
        ["Your Acme verification code is: 4821"], ["Enter this code", "4 8 2 9 1 3"], ["PIN", "4821"], ["CVV 123"], ["Door code: 48213#"],
        ["Use code 2026 to sign in"], ["Verification code 1998"], ["Enter the code", "2026"],
        ["Your code is 2026"], ["Here is the Steam Guard code you need", "7KX2P"], ["Recovery codes", "a3f1c-9b2d4", "77e0b-1c9da"],
        ["github-recovery-codes.txt", "otter-lamp", "boat-pier"], ["Please enter the code KX7P2MQ4R to authenticate"],
        ["Recovery phrase", "otter lamp boat"], ["Production sk-live-9aK2mPq77XbT41LwZ0"], ["Hook a81Hd02kLpQx9930zzT"],
        ["-----BEGIN PRIVATE KEY-----"], ["ABCD1-EFGH2-JKLM3-NPQR4"], ["Build 9f8e7d6c5b4a39281706f5e4d3c2b1a09f8e7d6c"],
        ["Tu código de Uber es 4821. Nunca compartas este código"], ["Tu código de WhatsApp: 482-913"], ["Il tuo codice Uber è 4821"],
        ["Seu código Uber é 4821"], ["Ваш код: 4821"], ["確認コード: 4821"], ["您的验证码是 4821"], ["Parola", "denizfeneri"], ["암호", "sudal"],
        ["Şifre: denizfeneri"], ["Hasło: latarnia"], ["Hasto: latarnia"], ["Heslo", "majak"], ["La contraseña es otterlamp"],
        ["Netflix login", "user maya, pw otterlamp"], ["Key otterlamp88"], ["Authorization: Bearer otterlampboat"], ["password's otterlamp"],
        ["Safe combination 12-34-56"], ["Combination 18-32-7"], ["Ihr Bestätigungscode lautet 4821"], ["Password for guest network", "otterlamp"],
        ["Guest password -> otterlamp"], ["Password - otterlamp"], ["Enter code 48 29 13"], ["SSID Harbour", "Network Security Key", "otterlamp"],
        ["Username maya Password otterlamp"], ["Card PIN is 4821"], ["验证码：4821"], ["G-482913 is your Acme verification code."],
    ]

    /// Ordinary pictures: their lines, the name each must get, and whether
    /// their words are kept. Names written down before the code was changed.
    private static let ordinary: [(lines: [(String, CGFloat)], name: String, keepsWords: Bool)] = [
        ([("Solving Two-Step Equations", 0.05), ("Subtract first, then divide", 0.02), ("Practice at home", 0.02)], "Solving Two-Step Equations", false),
        ([("Harbour Sketch Pro", 0.05), ("$49 one-time payment", 0.02), ("Free updates for a year", 0.02)], "Harbour Sketch Pro", false),
        ([("$49 one-time payment", 0.05), ("Free updates for a year", 0.02), ("Buy it today", 0.02)], "49 one-time payment", false),
        ([("The Lighthouse Keeper", 0.05), ("There was one time when the lamp went out", 0.02), ("Nobody slept", 0.02)], "The Lighthouse Keeper", true),
        ([("Advent of Code 2026", 0.05), ("Day 12 is about tides", 0.02), ("Two stars to collect", 0.02)], "Advent of Code 2026", true),
        ([("import Foundation", 0.02), ("struct Session {", 0.02), ("let token = UUID()", 0.02), ("}", 0.02)], "Session code", false),
        // As the recognizer read two drawings of code.
        ([("import Foundation", 0.02), ("struct Session {", 0.02), ("let token = UUID(", 0.02)], "Session code", false),
        ([("class Harbour (models.Model):", 0.02), ("id = models.AutoField (primary_key=True)", 0.02), ("return self.name", 0.02)], "Harbour code", true),
        ([("class Harbour(models.Model):", 0.02), ("id = models.AutoField(primary_key=True)", 0.02), ("return self.name", 0.02)], "Harbour code", true),
        ([("commit 9f8e7d6c5b4a39281706f5e4d3c2b1a09f8e7d6c", 0.02), ("Author: Lena <lena@example.com>", 0.02),
          ("Round tide heights to the nearest step", 0.02)], "Round tide heights to the nearest step", true),
        ([("Usage This Month", 0.05), ("Input tokens: 45,210", 0.02), ("Output tokens: 9,120", 0.02)], "Usage This Month", false),
        ([("Usage This Month", 0.05), ("Input tokens: 45210", 0.02), ("Nothing to pay", 0.02)], "Usage This Month", false),
        ([("Harbour Tables", 0.05), ("primary_key: harbour", 0.02), ("Two indexes", 0.02)], "Harbour Tables", true),
        ([("Usage This Month", 0.05), ("Input tokens", 0.02), ("45,210", 0.03)], "Usage This Month", false),
        ([("House by the Harbour", 0.05), ("250 000 €", 0.03), ("Three rooms and a garden", 0.02)], "House by the Harbour", true),
        ([("Room Rates", 0.05), ("$120-180", 0.03), ("Breakfast is included", 0.02)], "Room Rates", true),
        ([("Your Parcel Is on Its Way", 0.05), ("Tracking 1Z999AA10123456784", 0.02), ("Arrives on Friday", 0.02)], "Your Parcel Is on Its Way", true),
        ([("48213", 0.08), ("Visitors to the harbour site", 0.04), ("Up from last week", 0.02)], "Visitors to the harbour site", true),
        ([("10 482", 0.08), ("Steps walked on Monday", 0.04), ("Goal reached", 0.02)], "Steps walked on Monday", true),
        ([("2026-12-28", 0.08), ("Notes from the harbour meeting", 0.04), ("Order new ropes", 0.02)], "Notes from the harbour meeting", true),
        ([("1939-1945", 0.08), ("The War at Sea", 0.05), ("Convoys and codes", 0.02)], "The War at Sea", true),
        ([("Your password is incorrect. Try again.", 0.03), ("Contact the help desk", 0.02)], "Your password is incorrect. Try again", false),
        ([("Turn On 2FA for Your Team", 0.05), ("Everyone needs a phone", 0.02), ("It takes a minute", 0.02)], "Turn On 2FA for Your Team", false),
        ([("How to Pick a Strong Password", 0.05), ("Use several unrelated words", 0.02), ("Never reuse one", 0.02)], "How to Pick a Strong Password", false),
        ([("Tide Table for Eastport", 0.05), ("2023", 0.02), ("2024", 0.02), ("High water at noon", 0.02)], "Tide Table for Eastport", true),
        ([("Code Review Notes", 0.05), ("Rename the tide helper", 0.02), ("Add a test for spring tides", 0.02)], "Code Review Notes", true),
        ([("Test Results", 0.05), ("Pass: 12, Fail: 2", 0.02), ("Tide suite", 0.02)], "Test Results", true),
        ([("Reset Your Password", 0.05), ("Email", 0.02), ("Continue", 0.02)], "Reset Your Password", false),
        ([("How to Rotate Your API Keys", 0.05), ("Open the settings", 0.02), ("Choose rotate", 0.02)], "How to Rotate Your API Keys", false),
        ([("Keyboard Shortcuts", 0.05), ("Copy key: C", 0.02), ("Paste key: V", 0.02)], "Keyboard Shortcuts", true),
        ([("Q3 Regional Sales", 0.05), ("North 4,210", 0.02), ("South 3,980", 0.02)], "Q3 Regional Sales", true),
        ([("Music of the 1990s", 0.05), ("Twelve songs in order", 0.02), ("Side A", 0.02)], "Music of the 1990s", true),
        // A line with something like a code in it never becomes the name.
        ([("Booking KX7P2M", 0.05), ("Ferry to Eastport on Friday", 0.03), ("Two adults", 0.02)], "Ferry to Eastport on Friday", true),
        ([("Release otter7lamp", 0.05), ("Smaller downloads for everyone", 0.03), ("Two fixes", 0.02)], "Smaller downloads for everyone", true),
        ([("Unit 4821 is ready", 0.05), ("Welcome to the harbour flats", 0.03), ("Ask the desk about the code", 0.02)], "Welcome to the harbour flats", true),
        ([("sunflowerBoat", 0.05), ("Welcome to the harbour flats", 0.03), ("Never tell anyone a password", 0.02)], "Welcome to the harbour flats", false),
    ]

    @MainActor private static func privatePictures(_ suite: TestSuite) async {
        for lines in secrets {
            let found = await ScreenshotNamer.suggestion(blocks: page(lines.map { ($0, 0.03) }), app: nil, askModel: { _ in lines.last })
            suite.expect(found == nil, "\(lines) gets no name and none of its words are stored")
        }
        for (lines, name, keepsWords) in ordinary {
            let found = await ScreenshotNamer.suggestion(blocks: page(lines), app: nil, askModel: { _ in nil })
            suite.expect(found?.title == name && found?.text.isEmpty == !keepsWords,
                         "\(lines[0].0) is named \(name), not \(found?.title ?? "nothing")")
        }
        let coded = page([("Ferry times", 0.02), ("Bring otter7lamp on Friday", 0.02)])
        let answer = await ScreenshotNamer.suggestion(blocks: coded, app: nil, askModel: { _ in "Bring otter7lamp on Friday" })
        suite.expect(answer?.title == "Ferry times", "the model's answer follows the same rules")
        var card = page([("Harbour Bank", 0.05), ("Valid thru 12/29", 0.02)])
        for (index, group) in ["4242", "4253", "2026", "4275"].enumerated() {
            card.append(Block(text: group, box: CGRect(x: 0.1 + 0.2 * Double(index), y: 0.4 + 0.004 * Double(index), width: 0.1, height: 0.04)))
        }
        let bank = await ScreenshotNamer.suggestion(blocks: card, app: nil, askModel: { _ in nil })
        suite.expect(bank?.title == "Harbour Bank" && bank?.text.contains("42") == false && bank?.text.contains("2026") == false,
                     "a card number read as four pieces is not stored")
    }

    private static func privacy(_ suite: TestSuite) {
        func secret(_ lines: String...) -> Bool { ScreenshotTitle.showsSecret(page(lines.map { ($0, 0.03) })) }
        suite.expect(ScreenshotTitle.showsSecret(page([("482913", 0.08), ("Refreshes in 20 seconds", 0.02)])),
                     "a large lone number counts as a code")
        let far = [Block(text: "Enter this code on your TV", box: CGRect(x: 0, y: 0.8, width: 0.5, height: 0.05)),
                   Block(text: "7391", box: CGRect(x: 0, y: 0.4, width: 0.3, height: 0.12))]
        suite.expect(ScreenshotTitle.showsSecret(far), "a large code counts however far it is from the word")
        // Names written down before the code was run.
        for (line, name) in [
            ("Token is invalid or expired", "Token is invalid or expired"),
            ("QR code is broken on the checkout page", "QR code is broken on the checkout page"),
            ("Dress code: Black tie", "Dress code - Black tie"), ("macOS 26.3.1 (25D2128)", "macOS 26.3.1 (25D2128)"),
            ("Xcode 26.1 (17B55) Release Notes", "Xcode 26.1 (17B55) Release Notes"),
            ("School Calendar 2026-2027", "School Calendar 2026-2027"), ("Q3 2025 - 2026 results", "Q3 2025 - 2026 results"),
            ("Error code: 404", "Error code - 404"), ("Passenger list: Maya", "Passenger list - Maya"),
            ("Pinned: Harbour notes", "Pinned - Harbour notes"), ("Secretary: Lena", "Secretary - Lena"),
            ("Household budget 2027", "Household budget 2027"), ("Zip code 07102 stores", "Zip code stores"),
        ] {
            suite.expect(!secret(line) && ScreenshotTitle.cleaned(line) == name, "\(line) is an ordinary title")
        }
        for (part, line) in [("jordan", "From jordan.p@examplemail.com about rent"), ("example.com", "See https://example.com/a?b=1 today"),
                             ("340", "Call +1 (555) 340-2291 later"), ("4242", "Card 4242\u{2013}4242\u{2013}4242\u{2013}4242 expires"),
                             ("4242", "Card 4242\u{A0}4242\u{A0}4242\u{A0}4242 expires"), ("48213", "Order 48213 has shipped")] {
            suite.expect(!ScreenshotTitle.redacted(line).contains(part), "\(part) stays out of names and search")
        }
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
        suite.expect(forbids([window("Brave", "com.brave.Browser", ["Tides - Brave (Private)"], whole)])
                && forbids([window("Brave", "com.brave.Browser", ["Gezeiten (Privat)"], whole)])
                && !forbids([window("Brave", "com.brave.Browser", ["Rooms (private) near you"], whole)]),
                     "a private mark at the end of a browser title counts")
        suite.expect(browser.showsPrivateBadge(["Incognito (2)"], in: whole) && browser.showsPrivateBadge(["InPrivate (3)"], in: whole),
                     "a badge that counts its windows counts")
        let bar = [CGRect(x: 0, y: 0, width: 1000, height: 37)]
        let icon = window("1Password", "com.1password.1password", [], CGRect(x: 800, y: 0, width: 34, height: 37), layer: 25)
        suite.expect(!ScreenshotSurroundings(windows: [icon, safari], menuBars: bar).forbidsNaming(of: whole, excluding: [])
                && ScreenshotSurroundings(windows: [panel, safari], menuBars: bar).forbidsNaming(of: whole, excluding: []),
                     "a password manager's menu bar icon shows nothing, its open panel does")
        let top = [Block(text: "Mail Ablage Bearbeiten", box: CGRect(x: 0, y: 0.96, width: 0.5, height: 0.03)),
                   Block(text: "Mail", box: CGRect(x: 0, y: 0.8, width: 0.5, height: 0.03))]
        suite.expect(ScreenshotSurroundings(windows: [safari], menuBars: bar).withoutMenuBar(top, in: whole) == [top[1]]
                && ScreenshotSurroundings(windows: [safari], menuBars: bar)
                    .withoutMenuBar(top, in: CGRect(x: 0, y: 100, width: 500, height: 500)) == top,
                     "lines in the menu bar are left out in every language, and only there")
        let front = window("Notes", "com.apple.Notes", [], CGRect(x: 20, y: 30, width: 960, height: 750))
        let own = Window(app: "Bento", bundleID: "x", titles: [], frame: front.frame, layer: 0, isOwn: true)
        suite.expect(ScreenshotSurroundings(windows: [front, safari]).subject(of: whole)?.app == "Notes"
                && ScreenshotSurroundings(windows: [front, safari]).subject(of: front.frame.insetBy(dx: -6, dy: -6))?.app == "Notes",
                     "a window behind the one that is seen does not give its name")
        suite.expect(ScreenshotSurroundings(windows: [own, safari]).subject(of: whole) == nil && forbids([own]) && forbids([own, vault]),
                     "Bento's own window names no app and hides nothing private")
        let small = window("Notes", "com.apple.Notes", [], CGRect(x: 0, y: 0, width: 100, height: 100))
        suite.expect(ScreenshotSurroundings(windows: [small, safari]).subject(of: whole)?.app == "Safari"
                && ScreenshotSurroundings(windows: [small, safari]).subject(of: small.frame)?.app == "Notes",
                     "the app is the one that fills the picture")
        suite.expect(ScreenshotSurroundings.windowServerRect(CGRect(x: 10, y: 700, width: 50, height: 60), primaryHeight: 800)
                == CGRect(x: 10, y: 40, width: 50, height: 60), "the captured area is turned the window server's way up")
    }

    @MainActor private static func suggestions(_ suite: TestSuite) async {
        func title(_ blocks: [Block], model: String?) async -> String? {
            await ScreenshotNamer.suggestion(blocks: blocks, app: nil, askModel: { _ in model })?.title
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

        let blocks = page([("Wi-Fi for guests", 0.06), ("Password", 0.02), ("blueotterlamp", 0.05)])
        let kept = await ScreenshotNamer.suggestion(blocks: blocks, app: nil, askModel: { _ in "Wi-Fi for guests" })
        suite.expect(kept == nil, "a picture with a password gets no name and none of its words are stored")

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

        let twice = await saved.restoreName() && saved.url == saved.original
        let cased = await saved.rename(to: "screenshot 1.png", isInUse: { _ in false })
        suite.expect(twice && cased && saved.url.lastPathComponent == "screenshot 1.png", "a file is never in its own way")
        _ = await saved.restoreName()

        let replaced = SavedScreenshot(url: write("Screenshot 20.png"))
        _ = await replaced.restoreName()
        try? manager.removeItem(at: replaced.url)
        _ = write("Screenshot 20.png", "someone else's")
        replaced.discard()
        _ = await replaced.restoreName()
        suite.expect(text("Screenshot 20.png") == "someone else's", "throwing a screenshot away spares another file that took its name")

        let auto = write("Screenshot 3.png")
        let named = SavedScreenshot(url: auto)
        _ = await named.rename(to: "Rubric 3.png", isInUse: { _ in false })
        let created = Date()
        suite.expect(SavedScreenshot.givenName(of: named.url) == "Rubric 3.png"
                && CleanerSupport.screenshotKeepsGivenName("Rubric 3.png", given: "Rubric 3.png", created: created)
                && !CleanerSupport.screenshotKeepsGivenName("My rubric.png", given: "Rubric 3.png", created: created),
                     "the Cleaner knows a name Bento gave from one the person gave")
        try? Data("annotated".utf8).write(to: named.url)
        let later = SavedScreenshot(url: named.url, original: "Screenshot 3.png")
        let back = await later.restoreName()
        suite.expect(back && text("Screenshot 3.png") == "annotated", "the dated name can come back later, even after an edit")
        let theirs = SavedScreenshot(url: write("Chosen.png"), original: "Screenshot 4.png")
        let refused = await theirs.restoreName()
        suite.expect(!refused && text("Chosen.png") == "png", "a name the person chose is never taken back")

        let first = SavedScreenshot(url: write("Screenshot 10.png", "first"))
        _ = await first.rename(to: "Tides.png", isInUse: { _ in false })
        try? manager.moveItem(at: first.url, to: folder.appendingPathComponent("Moved tides.png"))
        let second = SavedScreenshot(url: write("Screenshot 11.png", "second"))
        _ = await second.rename(to: "Tides.png", isInUse: { _ in false })
        let wrong = await first.restoreName()
        let wrongLater = await SavedScreenshot(url: second.url, original: "Screenshot 10.png").restoreName()
        suite.expect(!wrong && !wrongLater && text("Tides.png") == "second"
                && SavedScreenshot.belongs(second.url, to: "Screenshot 11.png") && !SavedScreenshot.belongs(second.url, to: "Screenshot 10.png"),
                     "one capture's Undo and Show in Finder never touch another's file of the same name")
        let right = await SavedScreenshot(url: second.url, original: "Screenshot 11.png").restoreName()
        suite.expect(right && text("Screenshot 11.png") == "second", "its own Undo still works")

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
        let command = "action.wifi", shot = rows[0].id
        suite.expect(CommandBarFileSearchSupport.screenshotsLast([0, 1, 2], id: { [shot, command, shot][$0] }, tier: { [2, 1, 3][$0] }) == [1, 2, 0],
                     "a screenshot that only contains the words follows every other result")
        let words = CommandBarPreparedText(title: "team offsite plan", keywords: "bring the team")
        words.source = .screenHistory
        let search = CommandBarSearchRows([words], literalSources: CommandBarService.literalSources)
        suite.expect(search.matches(CommandBarSearchQuery("steam")).isEmpty
                && !search.matches(CommandBarSearchQuery("team")).isEmpty,
                     "a screenshot answers only to words it really has")
        var forgotten = entry
        forgotten.forgetName()
        suite.expect(forgotten.title == nil && forgotten.text == nil && forgotten.savedPath == nil && forgotten.originalName == nil
                && forgotten.id == entry.id, "switching naming off leaves nothing read from the picture")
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
