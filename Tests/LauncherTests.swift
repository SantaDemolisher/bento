// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// The launcher's pure logic: matching and ranking, answers, script command
/// metadata, AI wire formats, browser data and latency bookkeeping.
enum LauncherTests {
    static func run(_ suite: TestSuite) {
        LauncherSessionTests.run(suite)
        LauncherIndexTests.run(suite)
        fuzzy(suite)
        matching(suite)
        ranking(suite)
        rankingLatency(suite)
        samples(suite)
        currency(suite)
        timeZones(suite)
        definitions(suite)
        scripts(suite)
        aiWire(suite)
        browsers(suite)
        markdown(suite)
        searchEngines(suite)
        siteSearches(suite)
        timerQueries(suite)
        wording(suite)
        sources(suite)
        listLayout(suite)
        recentSearches(suite)
        landings(suite)
        let extreme = CommandBarUse(count: .max, lastUsed: 0)
        suite.expect(CommandBarUsage.recording(["app": extreme], id: "app", now: 1)["app"]?.count == 999,
                     "recording an imported maximum usage count saturates")
        var cache = CommandBarQueryHabits.PreparationCache()
        let query = CommandBarQueryHabits.prepare("a", key: Data(repeating: 0, count: 32), cache: &cache) { _, _ in "key" }
        let updated = CommandBarQueryHabits.recording(["key": ["app": extreme]], preparedQuery: query,
                                                     resultID: "app", now: 1)
        suite.expect(updated["key"]?["app"]?.count == 999, "an imported query habit also saturates")
        let space = GlobalShortcut(keyCode: 49, modifiers: [.command])
        let spotlight = LiveSystemShortcut(id: 64, shortcut: space, enabled: true)
        let globe = LiveSystemShortcut(id: 99, shortcut: space, enabled: true, requiresFunctionKey: true)
        suite.expect(!CommandBarRowShortcuts.isUsable(GlobalShortcut(keyCode: 12, modifiers: [.shift]))
                     && CommandBarRowShortcuts.isUsable(GlobalShortcut(keyCode: 120, modifiers: [])),
                     "row capture accepts exactly combinations that survive storage, including plain F2")
        let fnTab = LiveSystemShortcut(id: SwitcherNativeSymbolicHotKey.commandTab.rawValue,
                                       shortcut: .switcherDefault, enabled: true, requiresFunctionKey: true)
        suite.expect(SwitcherSupport.nativeHotkeyIDs(takeOverSystemShortcuts: true, secureInputEnabled: false,
                     appsShortcut: .switcherDefault, windowShortcut: .switcherWindowDefault, liveEntries: [fnTab]).isEmpty,
                     "switcher takeover leaves a Globe-modified native Tab binding alone")
        suite.expect(SystemShortcutTakeoverSupport.ids(matching: space, in: [spotlight, globe]) == [64],
                     "taking over Command-Space leaves Globe-Command-Space alone")
    }

    private static func timerQueries(_ suite: TestSuite) {
        let minute = 60, hour = 3600
        let asked: [(String, Int)] = [
            ("timer 15", 15 * minute), ("set a timer for 15 minutes", 15 * minute), ("15 minute timer", 15 * minute),
            ("Start a 15-minute timer", 15 * minute), ("TIMER 15m", 15 * minute),
            ("start a one hour timer", hour), ("start a one-hour timer", hour), ("timer for an hour", hour),
            ("one hour timer", hour), ("set timer 1 hr", hour), ("1h timer", hour), ("60 minute timer", hour),
            ("timer for half an hour", 30 * minute), ("half hour timer", 30 * minute), ("a half-hour timer", 30 * minute),
            ("timer for an hour and a half", 90 * minute), ("1.5 hour timer", 90 * minute), ("1h30m timer", 90 * minute),
            ("one and a half hour timer", 90 * minute), ("timer for 1 hour and 15 minutes", 75 * minute),
            ("quarter of an hour timer", 15 * minute), ("twenty five minute timer", 25 * minute),
            ("set a timer for twenty-five minutes please", 25 * minute), ("90 second timer", 90), ("30 sec timer", 30),
            ("can you set a timer for ten minutes", 10 * minute), ("countdown from 5 minutes", 5 * minute),
            ("count down 10 minutes", 10 * minute), ("remind me in 20 minutes", 20 * minute),
            ("start a 5 minute timer on my mac", 5 * minute), ("wake me up in two hours", 2 * hour), ("4 hour timer", 4 * hour), ("start timer for 45 mins", 45 * minute),
        ]
        for (query, seconds) in asked {
            suite.expect(LauncherTimerQuery.seconds(in: query) == seconds,
                         "\(query) starts a \(seconds)-second timer: \(String(describing: LauncherTimerQuery.seconds(in: query)))")
        }
        for query in ["stopwatch", "timer", "timer 0", "timer 721", "13 hour timer", "12 minutes", "12 minutes timer article",
                      "cancel timer", "stop the 5 minute timer", "one hour", "remind me at 5", "egg timer 5 minutes recipe",
                      "timer 5 10", "timer -5", "-5 minute timer", "stop the 5 minute timer on my mac",
                      "stop the 5 minute timer on my screen", "cancel a 5 minute timer on this computer", "set an alarm for 7am", "remind me to call mom in 20 minutes", "timer app for mac"] {
            suite.expect(LauncherTimerQuery.seconds(in: query) == nil, "\(query) is not a timer duration command")
        }
        suite.expect(LauncherTimerQuery.label(5400) == "1 hr 30 min" && LauncherTimerQuery.label(90) == "1 min 30 sec",
                     "a timer's length reads the way people say it")
        var session = NotchTimerSession()
        session.start(mode: .timer, minutes: 1, seconds: 90, now: 0)
        suite.expect(session.duration == 90, "a countdown can be 90 seconds")
    }

    // MARK: - Wording

    /// Rows the way Bento's catalog names them.
    private static let commandRows: [(id: String, title: String, keywords: String)] = [
        ("action.screenshot", "Screenshot", ""),
        ("action.screenRecorder", "Screen recorder", ""),
        ("action.volume", "Volume", ""),
        ("action.soundMute", "Mute the sound", ""),
        ("action.micMute", "Mute microphone", ""),
        ("action.brightness", "Display brightness", "displays screen"),
        ("action.keepAwake", "Keep the Mac awake", "keep awake"),
        ("action.keepAwake.60", "Keep awake for 1 hour", "keep awake"),
        ("action.keepAwake.120", "Keep awake for 2 hours", "keep awake"),
        ("action.darkMode", "Switch to dark mode", "turn on dark mode appearance theme"),
        ("action.lockScreen", "Lock the screen", ""),
        ("action.displayOff", "Turn off the display", "screen monitor sleep"),
        ("action.emptyTrash", "Empty the Trash", ""),
        ("action.quitAllApps", "Quit all apps", ""),
        ("quit.Slack", "Quit Slack", ""),
        ("action.power.sleep", "Sleep", ""),
        ("action.power.restart", "Restart", ""),
        ("action.power.shutDown", "Shut down", "power off"),
        ("action.power.logOut", "Log out", ""),
        ("action.wifi", "Turn Wi-Fi off", "wifi wi-fi"),
        ("action.hiddenFiles", "Show hidden files", ""),
        ("action.scratchpad", "Scratchpad", ""),
        ("folder.downloads", "Downloads", "folder downloads"),
        ("app.Spotify", "Spotify", "spotify"),
        ("app.Slack", "Slack", "slack"),
        ("app.Code", "Visual Studio Code", "code"),
        ("answer.battery", "Battery", ""),
        ("home.lights", "Run Lights Out", "home routine hue"),
        ("action.lightMode", "Switch to light mode", "turn off sepia mode appearance theme"),
        ("app.Notes", "Notes", "notes"),
        ("toggle.timer", "Turn off Timer", "timer"),
        ("toggle.clipboard", "Turn on Clipboard", "clipboard"),
        ("action.clipboard", "Clipboard", ""),
        ("settings.bluetooth", "Bluetooth", "wireless"),
        ("settings.displays", "Displays", "resolution night shift"),
        ("settings.touch", "Touch Display", ""),
        ("settings.everything", "Features", "uninstall spotify unzip file magnets walkthrough"),
        ("app.System Settings", "System Settings", ""),
        ("app.System Information", "System Information", ""),
        ("focus.start", "Start Focus", "timer intention study"),
        ("menubar.weather", "Weather", "weather forecast temperature rain"),
        ("menubar.pin.weather", "Add Weather to Menu Bar", "menu bar weather forecast temperature pin separate split from clock"),
        ("menubar.pin.scratchpad", "Remove Scratchpad from Menu Bar", "menu bar notes note pad scratchpad"),
        ("action.uninstaller", "Uninstaller", "apps leftovers trash"),
        ("action.layout.top", "Top", "window layout top half"),
        ("action.layout.left", "Left", "window layout left half"),
        ("action.layout.leftTwoThirds", "Left 2/3", "window layout left two thirds"),
    ]
    private static let preparedCommands = commandRows.map {
        CommandBarPreparedText(title: CommandBarSearch.normalized($0.title),
                               keywords: CommandBarSearch.normalized($0.keywords))
    }

    /// The row a request leads with, by id.
    private static func meant(_ query: String) -> String? {
        guard let matcher = LauncherIntentMatcher(query) else { return nil }
        let ranges = ["action.volume": 0...100, "action.brightness": 0...100]
        var best: (score: Int, id: String)?
        for (row, text) in zip(commandRows, preparedCommands) where matcher.mayMatch(text) {
            guard let score = matcher.score(text, kind: row.id.hasPrefix("toggle.") ? .toggle
                                            : row.id.hasPrefix("settings.") ? .navigation : .action,
                                            asksFirst: ["action.emptyTrash", "quit.Slack", "action.power.restart"].contains(row.id)),
                  LauncherIntentValue.answer(id: row.id, range: ranges[row.id], to: matcher.request) != .none
                    || matcher.namesNumber(text),
                  score > best?.score ?? .min else { continue }
            best = (score, row.id)
        }
        return best?.id
    }

    static func wording(_ suite: TestSuite) {
        let asked: [(String, String)] = [
            ("take a screenshot", "action.screenshot"), ("take a picture of my screen", "action.screenshot"),
            ("record my screen", "action.screenRecorder"), ("start recording the screen", "action.screenRecorder"),
            ("set the volume to forty percent", "action.volume"), ("volume to 40", "action.volume"),
            ("turn the sound up to 80%", "action.volume"), ("full volume", "action.volume"),
            ("make the screen 50% bright", "action.brightness"), ("dim the screen", "action.brightness"),
            ("mute my mic", "action.micMute"), ("turn off the sound", "action.soundMute"),
            ("keep my mac awake", "action.keepAwake"), ("don't let my mac go to sleep", "action.keepAwake"),
            ("stop my computer from sleeping", "action.keepAwake"),
            ("keep my mac awake for 2 hours", "action.keepAwake.120"),
            ("keep the computer awake for an hour and a half", "action.keepAwake.120"),
            ("turn on dark mode", "action.darkMode"), ("enable night mode", "action.darkMode"),
            ("lock my screen", "action.lockScreen"), ("lock my mac", "action.lockScreen"),
            ("turn off my screen", "action.displayOff"), ("empty the bin", "action.emptyTrash"),
            ("clear the trash", "action.emptyTrash"), ("close all my apps", "action.quitAllApps"),
            ("close slack", "quit.Slack"), ("put my mac to sleep", "action.power.sleep"),
            ("reboot my computer", "action.power.restart"), ("shutdown my mac", "action.power.shutDown"),
            ("power off the mac", "action.power.shutDown"), ("turn off my mac", "action.power.shutDown"),
            ("turn the computer off", "action.power.shutDown"), ("turn off my mac screen", "action.displayOff"), ("sign out", "action.power.logOut"),
            ("disable the wifi", "action.wifi"), ("turn off wi-fi please", "action.wifi"),
            ("can you show me the hidden files", "action.hiddenFiles"), ("take a note", "action.scratchpad"),
            ("open my downloads folder", "folder.downloads"), ("open spotify", "app.Spotify"),
            ("launch visual studio code", "app.Code"), ("how much battery is left", "answer.battery"),
            ("turn the lights out", "home.lights"), ("open notes", "app.Notes"), ("new note", "action.scratchpad"),
            ("show my clipboard", "action.clipboard"), ("turn on the clipboard", "toggle.clipboard"),
            ("bluetooth settings", "settings.bluetooth"), ("open bluetooth preferences", "settings.bluetooth"),
            ("open display settings", "settings.displays"), ("open system settings", "app.System Settings"),
            ("start a focus session", "focus.start"), ("show me the forecast", "menubar.weather"),
            ("open the weather", "menubar.weather"), ("move the window up", "action.layout.top"), ("move the window left", "action.layout.left"),
            ("put the window on the left half", "action.layout.left"),
            ("put this on the left two thirds", "action.layout.leftTwoThirds"),
            ("turn off wifi on my mac", "action.wifi"), ("disable the wifi on this computer", "action.wifi"),
            ("mute the sound on my mac", "action.soundMute"), ("turn on dark mode on my mac", "action.darkMode"),
            ("add the weather to my menu bar", "menubar.pin.weather"), ("pin the weather", "menubar.pin.weather"),
            ("unpin my notes", "menubar.pin.scratchpad"), ("remove the scratchpad from my menu bar", "menubar.pin.scratchpad"),
            ("take my notes off the menu bar", "menubar.pin.scratchpad"),
            ("turn the lights off", "home.lights"), ("start lights out", "home.lights"), ("turn on light mode", "action.lightMode"),
            ("turn off sepia mode", "action.lightMode"), ("turn off the sepia theme", "action.lightMode"), ("keep my mac from sleeping", "action.keepAwake"),
            ("stop my screen from turning off", "action.keepAwake"), ("don't let my screen turn off", "action.keepAwake"),
        ]
        for (query, id) in asked {
            suite.expect(meant(query) == id, "\(query) means \(id), not \(meant(query) ?? "nothing")")
        }
        // Never the opposite of what was asked, and never a guess at a search.
        for query in ["turn on wifi", "turn on my mac's wifi", "turn wifi on my mac", "turn off dark mode", "turn off dark mode on my mac",
                      "unpin the weather", "remove the weather from my menu bar", "pin my notes", "put my notes in the menu bar",
                      "turn wifi off and back on my mac", "please turn off the light theme", "power my screen off",
                      "power the display off", "turn off my mac in an hour", "turn on my mac", "log back in to my mac", "sign back in", "turn on the light", "turn on the lights", "turn the lights on", "stop lights out", "turn off light mode", "turn off mute",
                      "keep my screen from locking", "keep slack from quitting", "stop slack from quitting", "never mute my mic",
                      "volume -80%", "turn the volume to -20", "turn off wifi on my phone and turn on bluetooth", "unmute my mic", "hide hidden files", "dark souls walkthrough",
                      "how do magnets work", "best screenshot app for windows", "volume of a sphere", "sleep hygiene tips",
                      "spotify stock price", "the lock screen movie", "restart", "my", "restaurants near me",
                      "how to empty a dishwasher", "battery replacement cost", "set the volume to 400",
                      "keep my mac awake with 3 apps", "stop timer", "uninstall spotify", "unzip a file", "open the trash"] {
            suite.expect(meant(query) == nil, "\(query) is left to search, not \(meant(query) ?? "")")
        }
        // The way a request points is kept, whatever state the Mac is in.
        func fits(_ query: String, _ title: String, _ keywords: String = "") -> Bool {
            LauncherIntentMatcher(query)?.score(
                CommandBarPreparedText(title: CommandBarSearch.normalized(title),
                                       keywords: CommandBarSearch.normalized(keywords))) != nil
        }
        for query in ["can you show me the hidden files", "show my hidden files", "open the hidden files"] {
            suite.expect(fits(query, "Show hidden files") && !fits(query, "Hide hidden files"), "\(query) never hides them")
        }
        suite.expect(fits("please hide my hidden files", "Hide hidden files") && !fits("please hide my hidden files", "Show hidden files"),
                     "asking to hide files never shows them")
        let left = "window layout left half", right = "window layout right half"
        for query in ["put the window on the right half", "move this window right now to the right half"] {
            suite.expect(fits(query, "Right", right) && !fits(query, "Left", left), "\(query) goes right")
        }
        suite.expect(fits("put the window on the left half right now", "Left", left)
                     && !fits("put the window on the left half right now", "Right", right), "right now is not a side")
        suite.expect(!fits("move the window up", "Left", left), "a window is not sent to a side nobody named")
        suite.expect(!fits("log in to my mac", "Log out"), "logging in is not logging out")
        for query in ["turn down the volume by 80%", "turn up the volume 80%", "raise the volume by 20", "volume down by half"] {
            suite.expect(LauncherIntentValue.answer(id: "action.volume", range: 0...100, to: LauncherRequest(query)) == .none,
                         "\(query) is not a level to set")
        }
        for query in ["turn the volume down to 20%", "i want the volume at 20%", "volume 20"] {
            suite.expect(LauncherIntentValue.answer(id: "action.volume", range: 0...100, to: LauncherRequest(query))
                         == .value(20, label: "20%"), "\(query) sets 20%")
        }
        suite.expect(LauncherIntentValue.answer(id: "action.volume", range: 0...100,
                                                to: LauncherRequest("set the volume to forty percent")) == .value(40, label: "40%"),
                     "a number in words reaches the command")
        suite.expect(LauncherIntentValue.answer(id: "focus.start", range: 1...180, to: LauncherRequest("focus for an hour"))
                     == .value(60, label: "1 hr"), "a length of time reaches Focus in minutes")
        suite.expect(LauncherIntentValue.answer(id: "action.volume", range: 0...100, to: LauncherRequest("volume for an hour"))
                     == .none, "a length of time is not a volume")
        suite.expect(LauncherRequest("open mp4 converter").number == nil && LauncherRequest("1password").words == ["1password"],
                     "a name with a digit in it is not a number")
    }

    // MARK: - Matching

    private static func words(_ text: String) -> [Substring] {
        text.split(separator: " ")
    }

    static func fuzzy(_ suite: TestSuite) {
        let vsc = LauncherFuzzy.wordStartChunks("vsc", in: words("visual studio code"))
        suite.expect(vsc == LauncherFuzzy.Chunks(isAcronym: true, isAcronymFromStart: true),
                     "vsc is the initials of Visual Studio Code: \(String(describing: vsc))")
        suite.expect(LauncherFuzzy.isInitials("بت", of: "بارد تفاح")
                     && LauncherFuzzy.wordStartChunks("بت", in: words("بارد تفاح"))?.isAcronymFromStart == true,
                     "Arabic initials match whole letters across words")
        let gchr = LauncherFuzzy.wordStartChunks("gchr", in: words("google chrome"))
        suite.expect(gchr != nil && gchr?.isAcronym == false, "gchr spells g|chr across word starts")
        suite.expect(LauncherFuzzy.wordStartChunks("sysset", in: words("system settings")) != nil,
                     "sysset spells sys|set")
        suite.expect(LauncherFuzzy.wordStartChunks("xyz", in: words("google chrome")) == nil,
                     "letters that start no word never match")
        suite.expect(LauncherFuzzy.wordStartChunks("chrome", in: words("google chrome")) == nil,
                     "a single word's prefix is not a chunk match")
        let skipped = LauncherFuzzy.wordStartChunks("ac", in: words("adobe photoshop camera"))
        suite.expect(skipped == LauncherFuzzy.Chunks(isAcronym: true, isAcronymFromStart: false),
                     "initials may skip a word, but then they are not from the start")
        suite.expect(LauncherFuzzy.wordStartChunks("abt", in: words("abstract tools backup tracker"))
                     == LauncherFuzzy.Chunks(isAcronym: true, isAcronymFromStart: false),
                     "gapped initials outrank an alternative multi-letter chunk match")
        let repeatedStarts = words(String(repeating: "azure ", count: 10) + "aaaaaaaaab coda")
        suite.expect(LauncherFuzzy.wordStartChunks("aaaaaaaaabc", in: repeatedStarts)
                     == LauncherFuzzy.Chunks(isAcronym: false, isAcronymFromStart: false),
                     "repeated prefixes cannot exhaust the search before a valid match")
        suite.expect(LauncherFuzzy.isInitials("gc", of: "google chrome"), "gc is Google Chrome's initials")
        suite.expect(LauncherFuzzy.isInitials("g c", of: "google chrome"), "spaces in initials are ignored")
        suite.expect(!LauncherFuzzy.isInitials("g", of: "google"), "one letter is never initials")
        suite.expect(!LauncherFuzzy.isInitials("gcx", of: "google chrome"), "extra letters are not initials")
        suite.expect(!LauncherFuzzy.isInitials("gc", of: "google chrome canary"), "initials cover the whole title")
    }

    private static func ranked(_ titles: [String], _ query: String) -> [String] {
        let candidates = titles.enumerated().map { CommandBarCandidate(index: $0.offset, title: $0.element) }
        return CommandBarSearch.rankedIndexes(candidates: candidates, matching: query).map { titles[$0] }
    }

    static func ranking(_ suite: TestSuite) {
        suite.expect(ranked(["📚", "مرحبا بالعالم"], "📚") == ["📚"]
                     && ranked(["📚", "مرحبا بالعالم"], "").isEmpty
                     && ranked(["📚", "مرحبا بالعالم"], String(repeating: "س", count: 16_384)).isEmpty,
                     "emoji, empty and long RTL input have well-defined results")
        suite.expect(ranked(["Calculator", "Visual Studio Code", "Voice Memos"], "vsc").first == "Visual Studio Code",
                     "vsc finds Visual Studio Code first")
        suite.expect(ranked(["Messages", "System Settings"], "ss").first == "System Settings",
                     "ss means System Settings before a word that merely contains ss")
        suite.expect(ranked(["Grammarly", "Google Chrome"], "gc").first == "Google Chrome",
                     "gc means Google Chrome")
        suite.expect(ranked(["LGC Web", "Google Chrome Canary", "Google Chrome"], "gc")
                     == ["Google Chrome", "Google Chrome Canary", "LGC Web"],
                     "initials from the start of a title rank ahead of a substring")
        suite.expect(ranked(["Chrome Remote Desktop", "Google Chrome"], "google chrome").first == "Google Chrome",
                     "an exact title still wins")
        suite.expect(ranked(["Safari", "Safari Technology Preview"], "safari").first == "Safari",
                     "an exact name beats a longer one that starts with it")
        suite.expect(ranked(["Spotify", "Finder"], "spotfy") == ["Spotify"], "one typo still finds the app")
        suite.expect(ranked(["Activity Monitor", "Mail"], "am").first == "Activity Monitor",
                     "two-letter initials work")
        // Bento: polish — the relative quality cutoff.
        let vsc = ranked(["Invert Vertical Scrolling", "Displays", "Keyboard", "Visual Studio Code"], "vsc")
        suite.expect(vsc == ["Visual Studio Code"],
                     "a strong match drops loose ones under it: \(vsc)")
        suite.expect(ranked(["Invert Vertical Scrolling", "Keyboard"], "vsc") == ["Invert Vertical Scrolling"],
                     "with no strong match, the loose match still shows")
        suite.expect(ranked(["Spotify", "Spotlight", "Finder"], "spot") == ["Spotify", "Spotlight"],
                     "equally strong matches all stay")
        suite.expect(ranked(["Terminal", "Google Chrome"], "term").count == 1
                        && ranked(["Terminal", "Termius", "Long Term Storage"], "term").count == 3,
                     "prefix and word matches survive the cutoff")
        let pinned = CommandBarCandidate(index: 0, title: "Invert Vertical Scrolling", priority: 5)
        let strong = CommandBarCandidate(index: 1, title: "Visual Studio Code")
        suite.expect(CommandBarSearch.rankedIndexes(candidates: [pinned, strong], matching: "vsc") == [0, 1],
                     "a row chosen on purpose is never cut")
        var realPin = CommandBarCandidate(index: 0, title: "Invert Vertical Scrolling",
                                          boost: CommandBarPreferences.pinTieBreak)
        realPin.isPinned = true
        suite.expect(CommandBarSearch.rankedIndexes(candidates: [realPin, strong], matching: "vsc") == [1, 0],
                     "a pinned row survives the cutoff and keeps its tie-break place")
        var deep = CommandBarCandidate(index: 0, title: "Revision history writing process visibility schools classroom")
        deep.requiresLiteralMatch = true
        suite.expect(CommandBarSearch.rankedIndexes(candidates: [deep], matching: "vsc").isEmpty,
                     "deep sources take only initials from the first word")
    }

    /// What each row was worth before matching moved to bytes: score, tier
    /// and whether the cutoff may drop it, then the same for a source that
    /// only counts literal matches. Both paths must keep giving these.
    static func matching(_ suite: TestSuite) {
        typealias Worth = (score: Int, tier: Int, isWeak: Bool)
        func check(_ title: String, _ keywords: String, _ query: String, _ expected: Worth?,
                   literal: Worth?, simple: Bool = true) {
            let text = CommandBarPreparedText(title: title, keywords: keywords)
            text.source = .history
            let search = CommandBarSearchQuery(query)
            let name = "\"\(query)\" in \"\(title)\" + \"\(keywords)\""
            func same(_ match: CommandBarSearchQuery.Match?, _ worth: Worth?) -> Bool {
                match == worth.map { CommandBarSearchQuery.Match(score: $0.score, tier: $0.tier, isWeak: $0.isWeak) }
            }
            suite.expect(text.isSimple == simple, "\(name) is compared by \(simple ? "bytes" : "characters")")
            suite.expect(same(search.match(text), expected), "\(name) keeps its worth")
            suite.expect(same(search.match(text, literalOnly: true), literal), "\(name) keeps its literal worth")
            let rows = CommandBarSearchRows([nil, text], literalSources: [.history])
            suite.expect(same(rows.matches(search).first?.match, literal)
                            && same(rows.matches(search, allowingTypos: true).first?.match, expected),
                         "\(name) is not ruled out by its masks")
        }
        check("safari", "browser web", "Safari", (1340, 5, false), literal: (1340, 5, false))
        check("safari", "browser web", "saf", (980, 4, false), literal: (980, 4, false))
        check("safari", "browser web", "afa", (744, 3, false), literal: (744, 3, false))
        check("safari", "browser web", "web", (490, 2, false), literal: (490, 2, false))
        // Nothing matches across the space between title and keywords.
        check("safari", "browser web", "i b", (124, 1, true), literal: (124, 1, true))
        // Letters in order, a letter swapped, changed, added and left out.
        check("safari", "browser web", "sfri", (24, 1, true), literal: nil)
        check("safari", "browser web", "browsre", (16, 1, true), literal: nil)
        check("safari", "browser web", "safsri", (16, 1, false), literal: nil)
        check("safari", "browser web", "safarri", (16, 1, false), literal: nil)
        check("safari", "browser web", "saari", (24, 1, false), literal: nil)
        check("safari", "browser web", "safrxi", nil, literal: nil)
        check("zne tools", "", "zen", (16, 1, false), literal: nil)
        // Initials and word starts come from the title alone.
        check("visual studio code", "editor", "vsc", (950, 4, false), literal: (950, 4, false))
        check("visual studio code", "editor", "v s c", (1090, 4, false), literal: (1090, 4, false))
        check("visual studio code", "editor", "vs", (100, 4, false), literal: (100, 4, false))
        check("visual studio code", "editor", "vc", (70, 1, true), literal: nil)
        check("visual studio code", "editor", "visco", (60, 1, true), literal: nil)
        check("visual studio code", "editor", "vse", nil, literal: nil)
        check("visual studio code", "editor", "code editor", (280, 1, false), literal: (280, 1, false))
        check("go go gopher", "", "go go", (1180, 4, false), literal: (1180, 4, false))
        // Digits are never typos.
        check("iphone 15 pro", "2026 10", "2026", (490, 2, false), literal: (490, 2, false))
        check("iphone 15 pro", "2026 10", "2062", nil, literal: nil)
        check("iphone 15 pro", "2026 10", "i1p", (950, 4, false), literal: (950, 4, false))
        check("", "only keywords", "only", (490, 2, false), literal: (490, 2, false))
        check("", "only keywords", "ok", nil, literal: nil)
        // A character of several bytes still counts as one.
        check("foo — bar", "", "fb", (70, 1, true), literal: nil)
        check("foo — bar", "", "f—b", (950, 4, false), literal: (950, 4, false))
        check("foo — bar", "", "fo—", (60, 1, false), literal: nil)
        check("caf☕ shop", "", "cafe", (16, 1, false), literal: nil)
        check("微信 读书", "weixin wx", "微信", (1040, 4, false), literal: (1040, 4, false))
        check("微信 读书", "weixin wx", "信", (744, 3, false), literal: (744, 3, false))
        check("微信 读书", "weixin wx", "微读", (950, 4, false), literal: (950, 4, false))
        check("微信支付账单", "", "微支账", (24, 1, true), literal: nil)
        check("微信支付账单", "", "微支信付", nil, literal: nil)
        check("微信支付账单", "", "微信支村账单", (16, 1, false), literal: nil)
        check("한국어 배우기", "", "한국", (980, 4, false), literal: (980, 4, false))
        check("øre", "", "ore", nil, literal: nil)
        // Marks, joined emoji, second spellings and stray spaces need characters.
        check("e\u{301}a b", "", "e", nil, literal: nil, simple: false)
        check("ab 1\u{FE0F}\u{20E3}", "", "1", nil, literal: nil, simple: false)
        check("a\u{37E}b", "", "a;b", (1340, 5, false), literal: (1340, 5, false), simple: false)
        check("hi 👩‍💻 x", "", "💻", nil, literal: nil, simple: false)
        check("abc", "\u{301}d", "abc", (1280, 5, false), literal: (1280, 5, false), simple: false)
        check("a  b", "c", "ac", (70, 1, true), literal: nil, simple: false)
        check("ab\r\ncd", "", "cd", (744, 3, false), literal: (744, 3, false), simple: false)

        // The packed search agrees with the general one, past one machine
        // word of letters too.
        for (token, text) in [("vsc", "visual studio code"), ("sysset", "system settings"), ("abt", "abstract tools backup tracker"),
                              ("ac", "adobe photoshop camera"), ("chrome", "google chrome"), ("aaaaaaaaabc", "aaaaa aaaaa abc"),
                              ("aab", "a ab b"), ("aab", "aab"), ("xyz", "x y"), ("b", "a b"), ("ab", ""),
                              (String(repeating: "a", count: 63), String(repeating: "aaaaaaab ", count: 12)),
                              (String(repeating: "a", count: 64), String(repeating: "aaaaaaab ", count: 12)),
                              (String(repeating: "a", count: 65), String(repeating: "aaaaaaab ", count: 12)),
                              (String(repeating: "a", count: 70), String(repeating: "aaaaaaaaab ", count: 12)),
                              // The last run can only start past one machine word of letters.
                              (String(repeating: "a", count: 64) + "b", String(repeating: "aaaaaaaa ", count: 8) + "b"),
                              (String(repeating: "ab", count: 40), String(repeating: "aaaaaaab ", count: 12))] {
            let packed = Array(text.utf8).withUnsafeBufferPointer { bytes in
                LauncherFuzzy.packedWords(bytes).withUnsafeBufferPointer { words in
                    Array(token.utf8).withUnsafeBufferPointer {
                        LauncherFuzzy.wordStartChunks($0, in: bytes, words: words)
                    }
                }
            }
            suite.expect(packed == LauncherFuzzy.wordStartChunks(token, in: words(text)),
                         "packed word starts agree for \"\(token.prefix(12))\" (\(token.count)) in \"\(text.prefix(24))\"")
        }

        // Ties follow the caller's order even when rows arrive out of it, and
        // the cutoff spares what was chosen on purpose.
        let strong = CommandBarSearchQuery.Match(score: 980, tier: 4, isWeak: false)
        let weak = CommandBarSearchQuery.Match(score: 60, tier: 1, isWeak: true)
        func ranked(_ match: CommandBarSearchQuery.Match, _ position: Int, priority: Int = 0, boost: Int = 0,
                    isPinned: Bool = false) -> CommandBarSearch.RankedRow {
            CommandBarSearch.RankedRow(match, position: position, priority: priority, boost: boost, isPinned: isPinned)
        }
        suite.expect(CommandBarSearch.ranked([ranked(strong, 7), ranked(strong, 2), ranked(weak, 0), ranked(weak, 1, isPinned: true),
                                              ranked(weak, 3, priority: 1), ranked(strong, 9, boost: 5)]) == [4, 5, 1, 0, 3],
                     "ranking orders by priority, tier, score and place, and cuts only loose rows nobody chose")
        suite.expect(CommandBarSearch.ranked([ranked(weak, 4), ranked(weak, 1)]) == [1, 0],
                     "loose rows stay when nothing matched strongly")

        // Saved choices are filed under these digests, so they can never change.
        let key = Data(repeating: 7, count: 32)
        let prepared = CommandBarQueryHabits.prepare("AB", key: key)
        var habits = CommandBarQueryHabits.recording([:], preparedQuery: prepared, resultID: "app.a", now: 100)
        suite.expect(Set(habits.keys) == ["4e7004bebac287656f96a29d", "d28d6fc996ce8660b56f4a2c"],
                     "a learned choice keeps the digest it was saved under")
        habits = CommandBarQueryHabits.recording(habits, preparedQuery: CommandBarQueryHabits.prepare("a", key: key),
                                                 resultID: "app.b", now: 200)
        for query in ["a", "ab", "abc", "b"] {
            let prepared = CommandBarQueryHabits.prepare(query, key: key)
            let boosts = CommandBarQueryHabits.boosts(preparedQuery: prepared, store: habits, now: 300)
            for id in ["app.a", "app.b", "app.c"] {
                suite.expect(boosts[id] ?? 0 == CommandBarQueryHabits.boost(for: id, preparedQuery: prepared,
                                                                            store: habits, now: 300),
                             "the boosts for \"\(query)\" give \(id) what asking for it alone does")
            }
        }

        for (text, folded) in [("", ""), ("  Safari  WEB ", "safari web"), ("a^`~Z[]", "a^`~z[]"), ("   ", ""),
                               ("Café", "cafe"), ("tab\tbed", "tab bed"), ("ＡＢ\u{3000}c", "ab c")] {
            suite.expect(CommandBarSearch.normalized(text) == folded, "\"\(text)\" folds to \"\(folded)\"")
        }
    }

    /// The ranking pass is what a keystroke costs. It must stay far inside a
    /// frame for a pool the size of a busy Mac's (apps, commands, bookmarks,
    /// history, contacts).
    static func rankingLatency(_ suite: TestSuite) {
        var titles: [String] = []
        let words = ["google", "chrome", "visual", "studio", "code", "system", "settings", "activity",
                     "monitor", "github", "pull", "request", "notion", "calendar", "slack", "design", "review",
                     "invoice", "budget", "travel", "flight", "hotel", "music", "photos", "notes"]
        var seed: UInt64 = 42
        func next() -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Int(seed >> 33)
        }
        for _ in 0..<6000 {
            let count = 2 + next() % 4
            titles.append((0..<count).map { _ in words[next() % words.count] }.joined(separator: " "))
        }
        let candidates = titles.enumerated().map { item -> CommandBarCandidate in
            var candidate = CommandBarCandidate(index: item.offset, normalizedTitle: item.element,
                                                normalizedKeywords: "example.com page")
            // As the bar does: text prepared once per opening, history literal.
            candidate.prepared = CommandBarPreparedText(title: item.element, keywords: "example.com page")
            candidate.requiresLiteralMatch = item.offset % 4 != 0
            return candidate
        }
        var worst = 0.0
        for query in ["g", "gc", "goo", "vsc", "sysset", "github pull", "calndar", "zzzz"] {
            let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            _ = CommandBarSearch.rankedIndexes(candidates: candidates, matching: query)
            worst = max(worst, Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start) / 1e6)
        }
        print("launcher: ranking 6000 rows, worst query \(String(format: "%.2f", worst)) ms CPU (-Onone test build)")
        // A guard against pathological regressions (an exponential search);
        // the optimized app is measured separately and is several times faster.
        suite.expect(worst < 400, "ranking 6000 rows took \(worst) ms CPU")
    }

    static func samples(_ suite: TestSuite) {
        var ring = LauncherSampleRing(capacity: 4)
        suite.expect(ring.summary == .empty, "an empty ring summarizes to zero")
        for value in [5.0, 1, 3, 2, 4] { ring.append(value) }
        suite.expect(ring.samples.count == 4, "the ring keeps its capacity")
        let summary = ring.summary
        suite.expect(summary.count == 4 && summary.max == 4 && !ring.samples.contains(5),
                     "the oldest sample goes first: \(ring.samples)")
        suite.expectClose(summary.median, 3, "median of 1,2,3,4 rounds up")
        ring.append(.nan)
        suite.expect(ring.samples.count == 4 && ring.samples.allSatisfy(\.isFinite), "NaN is ignored")
    }

    // MARK: - Answers

    static func currency(_ suite: TestSuite) {
        typealias Q = LauncherAnswerParsing.CurrencyQuery
        let cases: [(String, Q?)] = [
            ("100 usd to eur", Q(amount: 100, from: "USD", to: "EUR")),
            ("$50 in gbp", Q(amount: 50, from: "USD", to: "GBP")),
            ("€20", Q(amount: 20, from: "EUR", to: nil)),
            ("20 euros", Q(amount: 20, from: "EUR", to: nil)),
            ("1.5k jpy to usd", Q(amount: 1500, from: "JPY", to: "USD")),
            ("1,250.50 CHF = USD", Q(amount: 1250.5, from: "CHF", to: "USD")),
            ("100usd to inr", Q(amount: 100, from: "USD", to: "INR")),
            ("C$50 to USD", Q(amount: 50, from: "CAD", to: "USD")),
            ("25r$ in eur", Q(amount: 25, from: "BRL", to: "EUR")),
            ("a$20", Q(amount: 20, from: "AUD", to: nil)),
            ("US$2", Q(amount: 2, from: "USD", to: nil)),
            ("+20 USD", Q(amount: 20, from: "USD", to: nil)),
            ("50\tUSD to CAD", Q(amount: 50, from: "USD", to: "CAD")),
            ("usd to eur 100", Q(amount: 100, from: "USD", to: "EUR")),
            ("$ in gbp 1.5k", Q(amount: 1500, from: "USD", to: "GBP")),
            ("100 usd to eur =", Q(amount: 100, from: "USD", to: "EUR")),
            ("1,00,000 INR to USD", Q(amount: 100000, from: "INR", to: "USD")),
            ("12,34,567.89 INR to USD", Q(amount: 1234567.89, from: "INR", to: "USD")),
            ("usd to 100 eur", nil),
            ("usd to eur", nil),
            ("usd to eur 100 200", nil),
            ("100 usd to eur 200", nil),
            ("100 usd =", nil),
            ("=", nil),
            ("1,00 USD to EUR", Q(amount: 1, from: "USD", to: "EUR")),
            ("5 USD EUR to", nil),
            ("5 USD to to EUR", nil),
            ("5 USD to EUR to", nil),
            ("1,2,3 USD to EUR", nil),
            ("1e308k eur", nil),
            ("100 m to ft", nil),
            ("to eur", nil),
            ("usd", nil),
            ("100 apples", nil),
            ("2+2", nil),
        ]
        for (text, expected) in cases {
            let parsed = LauncherAnswerParsing.currency(text, locale: Locale(identifier: "en_US"))
            suite.expect(parsed == expected, "currency(\(text)) = \(String(describing: parsed))")
        }
        let french = Locale(identifier: "fr_FR")
        suite.expect(LauncherAnswerParsing.currency("123,456 INR to USD", locale: Locale(identifier: "en_IN"))
                        == Q(amount: 123456, from: "INR", to: "USD"), "Indian locale also accepts Western grouping")
        suite.expect(LauncherAnswerParsing.currency("12,34,567.89 INR to USD", locale: Locale(identifier: "en_IN"))
                        == Q(amount: 1234567.89, from: "INR", to: "USD"), "currency accepts Indian grouping")
        suite.expect(LauncherAnswerParsing.currency("250,00 EUR to USD", locale: french)
                     == Q(amount: 250, from: "EUR", to: "USD"),
                     "a decimal comma never turns currency cents into whole units")
        let separator = french.groupingSeparator ?? "\u{202F}"
        suite.expect(LauncherAnswerParsing.currency("1\(separator)234,50 EUR to USD", locale: french)
                     == Q(amount: 1234.5, from: "EUR", to: "USD"),
                     "currency accepts a pasted amount with the locale's whitespace grouping")
        suite.expect(LauncherAnswerParsing.convert(1e308, from: "EUR", to: "JPY", eurRates: ["JPY": 160]) == nil,
                     "a conversion never returns infinity")
        let rates = ["USD": 1.25, "GBP": 0.8]
        suite.expectClose(LauncherAnswerParsing.convert(100, from: "USD", to: "EUR", eurRates: rates) ?? -1, 80,
                          "USD to EUR goes through the euro")
        suite.expectClose(LauncherAnswerParsing.convert(100, from: "USD", to: "GBP", eurRates: rates) ?? -1, 64,
                          "USD to GBP crosses through the euro")
        suite.expect(LauncherAnswerParsing.convert(1, from: "XXX", to: "EUR", eurRates: rates) == nil,
                     "an unknown currency has no answer")
    }

    static func timeZones(_ suite: TestSuite) {
        suite.expect(LauncherAnswerParsing.timePlace("time in tokyo") == "tokyo", "time in tokyo")
        suite.expect(LauncherAnswerParsing.timePlace("Tokyo time") == "tokyo", "tokyo time")
        suite.expect(LauncherAnswerParsing.timePlace("what time is it in nyc?") == "nyc", "a full question")
        suite.expect(LauncherAnswerParsing.timePlace("timer") == nil, "timer is not a place")
        suite.expect(LauncherAnswerParsing.timeZone(for: "tokyo")?.identifier == "Asia/Tokyo", "tokyo zone")
        suite.expect(LauncherAnswerParsing.timeZone(for: "nyc")?.identifier == "America/New_York", "nyc alias")
        suite.expect(LauncherAnswerParsing.timeZone(for: "new york")?.identifier == "America/New_York",
                     "IANA city with a space")
        suite.expect(LauncherAnswerParsing.timeZone(for: "america/new_york")?.identifier == "America/New_York"
                     && LauncherAnswerParsing.timeZone(for: "asia/not_a_city") == nil,
                     "a full IANA identifier resolves without accepting unknown names")
        suite.expect(LauncherAnswerParsing.timeZone(for: "pst") != nil, "abbreviations resolve")
        suite.expect(LauncherAnswerParsing.timeZone(for: "screen") == nil, "a word is not a zone")
        suite.expect(LauncherAnswerParsing.placeName("tokyo", zone: TimeZone(identifier: "Asia/Tokyo")!) == "Tokyo",
                     "the city name comes from the zone")
        let utc = TimeZone(identifier: "UTC")!
        let quarterHour = TimeZone(secondsFromGMT: 5 * 3600 + 45 * 60)!
        suite.expect(LauncherAnswerParsing.offsetDescription(quarterHour, from: utc, at: Date()).contains("5.75")
                     || LauncherAnswerParsing.offsetDescription(quarterHour, from: utc, at: Date()).contains("5,75"),
                     "Nepal's offset retains its quarter hour")
        let plusNine = TimeZone(secondsFromGMT: 9 * 3600)!
        suite.expect(LauncherAnswerParsing.offsetDescription(plusNine, from: utc, at: Date()) == "9 h ahead",
                     "offsets read in hours")
        suite.expect(LauncherAnswerParsing.offsetDescription(utc, from: utc, at: Date()) == "same time as here",
                     "same zone")
    }

    static func definitions(_ suite: TestSuite) {
        suite.expect(LauncherAnswerParsing.defineTerm("define serendipity") == "serendipity", "define X")
        suite.expect(LauncherAnswerParsing.defineTerm("serendipity meaning") == "serendipity", "X meaning")
        suite.expect(LauncherAnswerParsing.defineTerm("meaning of life") == "life", "meaning of X")
        suite.expect(LauncherAnswerParsing.defineTerm("serendipity") == nil, "a bare word is a search")
    }

    // MARK: - Script commands

    static func scripts(_ suite: TestSuite) {
        let bash = """
        #!/bin/bash

        # Required parameters:
        # @raycast.schemaVersion 1
        # @raycast.title Search GitHub
        # @raycast.mode fullOutput
        # Optional parameters:
        # @raycast.icon 🐙
        # @raycast.packageName Developer Utils
        # @raycast.argument1 { "type": "text", "placeholder": "Query" }
        # @raycast.argument2 { "type": "text", "placeholder": "Language", "optional": true }
        # @raycast.refreshTime 1h
        # @raycast.needsConfirmation true
        # @raycast.description Searches GitHub
        echo "hello"
        """
        let command = LauncherScriptCommandParser.parse(bash, path: "/tmp/search.sh")
        suite.expect(command?.title == "Search GitHub" && command?.mode == .fullOutput, "title and mode")
        suite.expect(command?.packageName == "Developer Utils" && command?.icon == "🐙", "package and icon")
        suite.expect(command?.arguments.map(\.placeholder) == ["Query", "Language"], "arguments in order")
        suite.expect(command?.arguments.map(\.isOptional) == [false, true], "optional arguments")
        suite.expect(command?.refreshSeconds == 3600 && command?.needsConfirmation == true, "refresh and confirm")
        let js = """
        #!/usr/bin/env node
        // @raycast.schemaVersion 1
        // @raycast.title Today's Weather
        // @raycast.mode inline
        // @raycast.refreshTime 5s
        """
        let inline = LauncherScriptCommandParser.parse(js, path: "/tmp/weather.js")
        suite.expect(inline?.mode == .inline && inline?.refreshSeconds == 10,
                     "inline refresh never goes under 10 s: \(String(describing: inline?.refreshSeconds))")
        suite.expect(LauncherScriptCommandParser.parse("# @raycast.title No Mode", path: "/tmp/x") == nil,
                     "a script without a mode is not a command")
        suite.expect(LauncherScriptCommandParser.parse("echo @raycast.title Fake\n# @raycast.mode silent",
                                                       path: "/tmp/x") == nil,
                     "metadata only counts inside a comment")
        suite.expect(LauncherScriptCommandParser.lastLine("one\n\u{1B}[32mtwo\u{1B}[0m\n\n") == "two",
                     "last line without colour codes")
        suite.expect(LauncherScriptCommandParser.launch(for: "/x/run.py").arguments == ["python3", "/x/run.py"],
                     "python scripts run through python3")
        suite.expect(LauncherScriptCommandParser.duration("2m") == 120, "minutes")
        suite.expect(LauncherScriptCommandParser.duration("soon") == nil, "nonsense durations")
    }

    // MARK: - AI

    static func aiWire(_ suite: TestSuite) {
        let ollama = LauncherAIWire.ollamaDelta(#"{"message":{"role":"assistant","content":"Hel"},"done":false}"#)
        suite.expect(ollama?.text == "Hel" && ollama?.done == false, "Ollama delta text")
        suite.expect(LauncherAIWire.ollamaDelta(#"{"done":true}"#)?.done == true, "Ollama end")
        suite.expect(LauncherAIWire.ollamaDelta(#"{"error":"model not found"}"#)?.error == "model not found",
                     "Ollama error")
        let delta = LauncherAIWire.anthropicDelta(
            #"data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"Hi"}}"#)
        suite.expect(delta?.text == "Hi" && delta?.done == false, "Anthropic text delta")
        suite.expect(LauncherAIWire.anthropicDelta("event: content_block_delta") == nil, "event lines carry nothing")
        suite.expect(LauncherAIWire.anthropicDelta(#"data: {"type":"ping"}"#) == nil, "pings carry nothing")
        suite.expect(LauncherAIWire.anthropicDelta(#"data: {"type":"message_stop"}"#)?.done == true, "stop")
        suite.expect(LauncherAIWire.anthropicDelta(
            #"data: {"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}"#)?.error
                     == "Overloaded", "Anthropic error event")
        let messages = [LauncherAIMessage(role: .user, text: "Hi")]
        let body = LauncherAIWire.anthropicBody(model: "claude-sonnet-5-5", system: "Be brief", messages: messages)
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        suite.expect(body?["model"] as? String == "claude-sonnet-5-5" && body?["stream"] as? Bool == true
                     && body?["system"] as? String == "Be brief" && body?["max_tokens"] as? Int == 2048,
                     "Anthropic request body")
        let ollamaBody = LauncherAIWire.ollamaChatBody(model: "llama3.2", system: "Be brief", messages: messages)
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        let wire = ollamaBody?["messages"] as? [[String: String]]
        suite.expect(wire?.first?["role"] == "system" && wire?.last?["content"] == "Hi",
                     "Ollama puts the system prompt first")
        let tags = Data(#"{"models":[{"name":"llama3.2:latest"},{"name":"qwen3:8b"}]}"#.utf8)
        suite.expect(LauncherAIWire.ollamaModels(tags) == ["llama3.2:latest", "qwen3:8b"], "Ollama model list")
        let sized = Data(#"{"models":[{"name":"big","size":17000000000},{"name":"small","size":8000000000}]}"#.utf8)
        suite.expect(LauncherAIWire.ollamaModels(sized) == ["small", "big"], "smallest model first")
        let mixed = Data("""
            {"models":[
                {"name":"work:latest","remote_model":"upstream","remote_host":"https://ollama.com","size":1},
                {"name":"remote-host-only","remote_host":"https://ollama.com","size":1},
                {"name":"remote-model-only","remote_model":"upstream","size":1},
                {"name":"gpt-oss:120b-cloud","size":1},
                {"name":"deepseek-v3.1:cloud","size":1},
                {"name":"gemma-cloud:latest","size":1},
                {"name":"llama3.2:latest","size":2000},
                {"name":"gemma3:4b","size":1000}
            ]}
            """.utf8)
        suite.expect(LauncherAIWire.ollamaModels(mixed) == ["gemma3:4b", "llama3.2:latest"],
                     "cloud models and aliases are excluded before automatic and saved model selection")
        let cloudOnly = Data(#"{"models":[{"name":"gpt-oss:120b-cloud","size":1}]}"#.utf8)
        suite.expect(LauncherAIWire.ollamaModels(cloudOnly).isEmpty,
                     "a cloud-only installation has no models available for local inference")
        suite.expect(LauncherAIWire.errorDetail(Data(#"{"error":{"message":"invalid x-api-key"}}"#.utf8))
                     == "invalid x-api-key", "API error detail")
        suite.expect(LauncherAIWire.anthropicModels.first == "claude-sonnet-5-5", "default Claude model")
    }

    // MARK: - Browsers

    static func browsers(_ suite: TestSuite) {
        let chrome = LauncherBrowser.all.first { $0.name == "Chrome" }!
        let json = """
        {"roots":{"bookmark_bar":{"type":"folder","children":[
            {"type":"url","name":"GitHub","url":"https://github.com/"},
            {"type":"folder","name":"Work","children":[{"type":"url","name":"Linear","url":"https://linear.app/team"}]}
        ]},"other":{"type":"folder","children":[]}}}
        """
        let pages = LauncherBrowserData.chromiumBookmarks(Data(json.utf8), browser: chrome)
        suite.expect(pages.map(\.title).sorted() == ["GitHub", "Linear"], "nested Chromium bookmarks")
        let merged = LauncherBrowserData.merged([
            LauncherWebPage(title: "Old", url: "https://www.example.com/a/", browser: "Chrome",
                            bundleID: "c", visits: 2, lastVisit: 10),
            LauncherWebPage(title: "New", url: "http://example.com/a#top", browser: "Safari",
                            bundleID: "s", visits: 3, lastVisit: 20),
        ])
        suite.expect(merged.count == 1 && merged[0].title == "New" && merged[0].visits == 5,
                     "one row per page across browsers, newest title, visits added")
        let videoA = "https://www.example.com/Watch?v=AbC"
        suite.expect(LauncherBrowserData.normalizedURL(videoA) != LauncherBrowserData.normalizedURL(videoA.lowercased())
                     && LauncherBrowserData.normalizedURL(videoA) != LauncherBrowserData.normalizedURL(videoA + "/"),
                     "case-sensitive paths, query values and trailing query slashes identify different pages")
        suite.expect(LauncherBrowserData.normalizedURL("https://example.com/Folder/?id=1") == "example.com/Folder/?id=1",
                     "a slash before the query survives normalization and keeps existing bookmark identities")
        let originals = [videoA, videoA.lowercased(), "https://www.example.com/Unique", videoA + "/"].map {
            LauncherWebPage(title: $0, url: $0, browser: "Chrome", bundleID: "c", visits: 1, lastVisit: 0)
        }
        let identities = LauncherBrowserData.identityKeys(for: LauncherBrowserData.merged(originals)) { _ in false }
        let storedLegacy = Set(["example.com/unique", "example.com/watch?v=abc"])
        let withLegacy = LauncherBrowserData.identityKeys(for: originals, isStored: storedLegacy.contains)
        let beforeVariant = LauncherBrowserData.identityKeys(for: [originals[0]]) { _ in false }
        suite.expect(beforeVariant.first == identities.first
                     && LauncherBrowserData.identityKeys(for: [originals[0]]) { $0 == beforeVariant.first }.first == identities.first,
                     "adding or removing a case variant preserves newly assigned exact bookmark keys")
        suite.expect(identities.count == originals.count && Set(identities).count == originals.count
                     && withLegacy[2] == "example.com/unique" && !withLegacy.contains("example.com/watch?v=abc"),
                     "unique legacy bookmarks retain their pins and ambiguous keys never run another page")
        suite.expect(LauncherBrowserData.normalizedURL("HTTPS://www.Example.com/x/#y") == "example.com/x",
                     "URL normalization")
        suite.expect(LauncherBrowserData.keywords(for: "https://github.com/SantaDemolisher/bento").contains("github"),
                     "a page answers to its site's name")
        suite.expect(!LauncherBrowserData.keywords(for: "https://youtube.com/channel/UCrDwWp7EBBv4NwvScIpBDOA")
                        .lowercased().contains("vsc"),
                     "ids in a path are not keywords")
        let tabs = LauncherBrowserData.parseTabs("1\t1\thttps://a.com\tA\n1\t2\thttps://b.com\t\nbad line\n",
                                                 browser: chrome)
        suite.expect(tabs.count == 2 && tabs[1].title == "https://b.com" && tabs[1].index == 2,
                     "tab lines parse, an untitled tab shows its URL")
        for browser in LauncherBrowser.all where browser.scriptableTabs {
            let tab = LauncherTab(title: "selected", url: "https://example.com/AbC", browser: browser.name,
                                  bundleID: browser.bundleID, window: 1, index: 2)
            let script = LauncherBrowserData.switchScript(tab)
            suite.expect(script.contains(AppleScriptRunner.literal(tab.url)) && script.contains("considering case")
                         && script.contains("repeat with w in windows") && script.contains("error \"Tab closed\""),
                         "\(browser.name) verifies the selected page and searches for moved tabs before falling back")
        }
        let now = 1_000_000.0
        let recent = LauncherWebPage(title: "", url: "", browser: "", bundleID: "", visits: 3, lastVisit: now - 3600)
        let old = LauncherWebPage(title: "", url: "", browser: "", bundleID: "", visits: 3,
                                  lastVisit: now - 200 * 86_400)
        suite.expect(LauncherBrowserData.frecency(recent, now: now) > LauncherBrowserData.frecency(old, now: now),
                     "recent visits outrank old ones")
        suite.expect(LauncherBrowserData.tabsScript(chrome).contains("character id 9"),
                     "the tab script never uses the word tab as a separator")
    }

    static func markdown(_ suite: TestSuite) {
        let blocks = LauncherMarkdownBlocks.split("# Title\nSome **bold** text\n\n```\nlet x = 1\n```\nAfter")
        suite.expect(blocks == [.heading("Title"), .text("Some **bold** text"), .code("let x = 1"), .text("After")],
                     "markdown blocks: \(blocks)")
        suite.expect(LauncherMarkdownBlocks.split("- one\n- two") == [.text("•  one\n•  two")],
                     "bullets read as bullets")
    }

    static func searchEngines(_ suite: TestSuite) {
        let url = LauncherSearchEngine.google.url(for: "swift & rust?")
        suite.expect(url?.absoluteString == "https://www.google.com/search?q=swift%20%26%20rust%3F",
                     "query text is encoded: \(url?.absoluteString ?? "nil")")
        suite.expect(LauncherSearchEngine.from("nonsense") == .google, "unknown engine falls back to Google")
    }

    static func siteSearches(_ suite: TestSuite) {
        let short = LauncherSiteSearches.match("yt lofi girl")
        suite.expect(short?.site.name == "YouTube" && short?.term == "lofi girl", "yt searches YouTube")
        suite.expect(short?.site.url(for: short?.term ?? "")?.absoluteString
                     == "https://www.youtube.com/results?search_query=lofi%20girl", "the search is escaped")
        let long = LauncherSiteSearches.match("YouTube  Lofi Girl")
        suite.expect(long?.site.name == "YouTube" && long?.term == "Lofi Girl",
                     "the full name works too and keeps what was typed")
        suite.expect(LauncherSiteSearches.match("az usb c cable")?.site.name == "Amazon"
                     && LauncherSiteSearches.match("amazon usb c cable")?.site.name == "Amazon", "az and amazon")
        suite.expect(LauncherSiteSearches.match("yt") == nil && LauncherSiteSearches.match("yt ") == nil,
                     "a keyword alone searches nothing")
        suite.expect(LauncherSiteSearches.match("ytmusic") == nil && LauncherSiteSearches.match("safari") == nil,
                     "only a whole keyword counts")
        suite.expect(LauncherSiteSearches.match("gh bento", savedNames: ["GH"]) == nil
                     && LauncherSiteSearches.match("github bento", savedNames: ["gh"])?.site.name == "GitHub",
                     "a saved link keeps its keyword")
        suite.expect(LauncherSiteSearches.insertionIndex(titles: ["1 + 1", "Amazon", "Amazon Music", "Notes"],
                                                         from: 1, query: "amazon music") == 3
                     && LauncherSiteSearches.insertionIndex(titles: ["1 + 1", "Amazon"], from: 1,
                                                            query: "amazon cable") == 1
                     && LauncherSiteSearches.insertionIndex(titles: [], from: 0, query: "yt x") == 0,
                     "the search leads, except after a row named exactly what was typed")
        let keywords = LauncherSiteSearches.builtIn.flatMap(\.keywords)
        suite.expect(Set(keywords).count == keywords.count, "no keyword names two sites")
        suite.expect(Set(LauncherSiteSearches.builtIn.map(\.id)).count == LauncherSiteSearches.builtIn.count,
                     "site ids are unique")
        suite.expect(LauncherSiteSearches.builtIn.allSatisfy { $0.url(for: "a b") != nil && $0.homeURL != nil },
                     "every built-in site makes a search address and a front page")
        siteScopes(suite)
        siteSettings(suite)
    }

    /// Typing that turns into a site's chip in the field.
    static func siteScopes(_ suite: TestSuite) {
        let scoped = LauncherSiteSearches.scope("yt ")
        suite.expect(scoped?.site.id == "youtube" && scoped?.rest == "", "yt and a space is the YouTube chip")
        suite.expect(LauncherSiteSearches.scope("YT lofi girl")?.rest == "lofi girl",
                     "pasted text keeps what follows the keyword")
        suite.expect(LauncherSiteSearches.scope("YouTube: x")?.keyword == "YouTube"
                     && LauncherSiteSearches.scope("YouTube: x")?.colon == true
                     && LauncherSiteSearches.scope("yt x")?.colon == false,
                     "the chip knows which keyword made it and how")
        let custom = LauncherSiteSearches.sites(.init(custom: [
            .init(name: "Local", keyword: "lo", template: "https://example.com:8443/find?q={query}#top")]))
        suite.expect(custom.first { $0.name == "Local" }?.homeURL?.absoluteString == "https://example.com:8443",
                     "a site's front page keeps its port")
        suite.expect(LauncherSiteSearches.scope("youtube:")?.site.id == "youtube"
                     && LauncherSiteSearches.scope("yt:lofi")?.rest == "lofi"
                     && LauncherSiteSearches.scope("Amazon: cable")?.rest == "cable",
                     "any keyword with a colon is a chip")
        suite.expect(LauncherSiteSearches.scope("youtube ") == nil && LauncherSiteSearches.scope("google chrome") == nil
                     && LauncherSiteSearches.scope("amazon music") == nil,
                     "a long keyword and a space stays text, so apps named after the site still open")
        suite.expect(LauncherSiteSearches.scope("yt") == nil && LauncherSiteSearches.scope(" yt ") == nil
                     && LauncherSiteSearches.scope("ytm ") == nil && LauncherSiteSearches.scope("safari ") == nil,
                     "only a whole keyword at the very start counts")
        suite.expect(LauncherSiteSearches.scope("gh ", savedNames: ["gh"]) == nil,
                     "a saved link keeps its keyword")
        suite.expect(LauncherSiteSearches.named("yt")?.id == "youtube"
                     && LauncherSiteSearches.named("Amazon")?.id == "amazon"
                     && LauncherSiteSearches.named("y") == nil && LauncherSiteSearches.named("gh", savedNames: ["gh"]) == nil,
                     "a keyword on its own names its site")
    }

    /// What the person changes in Settings, and what survives a bad value.
    static func siteSettings(_ suite: TestSuite) {
        suite.expect(LauncherSiteSearches.sites(.init()) == LauncherSiteSearches.builtIn, "nothing changed, every site")
        suite.expect(LauncherSiteSearchSettings.decode(nil) == .init()
                     && LauncherSiteSearchSettings.decode("not json") == .init()
                     && LauncherSiteSearchSettings.decode("{\"disabled\":[\"amazon\"]}").disabled == ["amazon"],
                     "settings decode a field at a time and survive garbage")
        var settings = LauncherSiteSearchSettings(disabled: ["amazon"], keywords: ["youtube": " Y "])
        settings.custom = [.init(name: "MDN", keyword: "mdn", template: "developer.mozilla.org/search?q={query}"),
                           .init(name: "Broken", keyword: "br", template: "https://example.com/search"),
                           .init(name: "Clash", keyword: "y", template: "https://example.com/?q={query}")]
        suite.expect(LauncherSiteSearchSettings.decode(settings.encoded) == settings, "settings round-trip")
        let sites = LauncherSiteSearches.sites(settings)
        suite.expect(!sites.contains { $0.id == "amazon" } && LauncherSiteSearches.match("az cable", in: sites) == nil,
                     "a switched-off site answers to nothing")
        suite.expect(LauncherSiteSearches.scope("y lofi", in: sites)?.site.id == "youtube"
                     && LauncherSiteSearches.scope("yt lofi", in: sites) == nil
                     && LauncherSiteSearches.scope("youtube:lofi", in: sites)?.site.id == "youtube",
                     "a chosen keyword replaces the short one and the long one stays")
        let mdn = LauncherSiteSearches.match("mdn flexbox", in: sites)
        suite.expect(mdn?.site.name == "MDN"
                     && mdn?.site.url(for: mdn?.term ?? "")?.absoluteString
                        == "https://developer.mozilla.org/search?q=flexbox",
                     "a site of the person's own works, scheme added")
        suite.expect(!sites.contains { $0.name == "Broken" } && !sites.contains { $0.name == "Clash" },
                     "an address without {query} or a keyword already taken is left out")
        let clash = LauncherSiteSearches.sites(.init(keywords: ["google": "yt"]))
        let google = clash.first { $0.id == "google" }
        suite.expect(clash.first { $0.id == "youtube" }?.shortKeyword == "yt"
                     && google?.shortKeyword == "" && google?.keywords.contains("google") == true
                     && LauncherSiteSearches.scope("google:x", in: clash)?.site.id == "google",
                     "a short keyword taken by another site leaves this one its long keyword only")
        suite.expect(LauncherSiteSearches.insertionIndex(titles: Array(repeating: "x", count: 11) + ["Amazon Music"],
                                                         from: 0, query: "amazon music") == 12,
                     "an exact match in last place still keeps the search after it")
    }

    static func listLayout(_ suite: TestSuite) {
        typealias Layout = CommandBarListLayout
        let layout = Layout(rowHeights: [44, 53, 44], headings: [0, 2])
        suite.expect(layout.headings[0]?.y == 8 && layout.rows[0].y == 29 && layout.rows[1].y == 74
                     && layout.headings[2]?.y == 128 && layout.rows[2].y == 149 && layout.height == 201,
                     "rows and headings stack with their spacing and padding: \(layout)")
        suite.expect(layout.row(at: 29) == 0 && layout.row(at: 72.5) == 0 && layout.row(at: 74) == 1
                     && layout.row(at: 192.9) == 2,
                     "a point finds its row")
        suite.expect([0, 10, 73.5, 130, 193, 500].allSatisfy { layout.row(at: $0) == nil },
                     "headings, gaps and padding belong to no row")
        suite.expect(layout.rows(from: 0, to: 20) == 0..<1 && layout.rows(from: 80, to: 130) == 1..<3
                     && layout.rows(from: 80, to: 127) == 1..<2 && layout.rows(from: 300, to: 400).isEmpty,
                     "only rows in view are drawn, with one whose heading is")
        suite.expect(layout.reveal(0) == Layout.Span(y: 0, height: 73) && layout.reveal(1) == Layout.Span(y: 74, height: 53)
                     && layout.reveal(2) == Layout.Span(y: 128, height: 73),
                     "reaching a row shows its heading, and the ends show their padding")
        let empty = Layout(rowHeights: [])
        suite.expect(empty.row(at: 8) == nil && empty.rows(from: 0, to: 100).isEmpty && empty.height == 16,
                     "an empty list has nothing to find")
        let long = Layout(rowHeights: Array(repeating: 44, count: 5000))
        suite.expect((0..<5000).allSatisfy { long.row(at: long.rows[$0].y + 20) == $0 },
                     "every row in a long list is found")
    }

    static func recentSearches(_ suite: TestSuite) {
        var recent = CommandBarRecentSearches()
        recent.barClosed(query: "safari", topRowID: "app./Applications/Safari.app")
        suite.expect(recent.held == nil && recent.searches == ["safari"],
                     "an ordinary search is kept to go back to, and the next opening starts empty")
        for id in ["math.result", "math.currency.EUR", "math.time.Asia/Tokyo", "date.result", "color.result"] {
            recent.barClosed(query: " 12*3 ", topRowID: id)
            suite.expect(recent.held == "12*3", "a sum or conversion stays in the bar: \(id)")
        }
        for id in ["color.preview", "define.word", "app.math", nil] {
            recent.barClosed(query: "12*3", topRowID: id)
            suite.expect(recent.held == nil, "anything else starts empty: \(id ?? "no row")")
        }
        recent.barClosed(query: "2+2", topRowID: "math.result")
        recent.barClosed(query: "", topRowID: nil)
        suite.expect(recent.held == nil, "clearing a sum before closing forgets it")
        suite.expect(recent.searches == ["2+2", "12*3", "safari"], "newest first, once each: \(recent.searches)")
        recent.barClosed(query: "SAFARI", topRowID: nil)
        suite.expect(recent.searches == ["SAFARI", "2+2", "12*3"], "repeating a search moves it up")
        recent.barClosed(query: "s", topRowID: nil)
        suite.expect(recent.searches.count == 3, "one letter isn't kept")
        for index in 0..<30 { recent.barClosed(query: "search \(index)", topRowID: nil) }
        suite.expect(recent.searches.count == CommandBarRecentSearches.limit && recent.searches.first == "search 29",
                     "only the last few are kept")
        recent.barClosed(query: "3+3", topRowID: "math.result", keepsSearch: false)
        suite.expect(recent.searches.isEmpty && recent.held == "3+3",
                     "turning the tab off keeps no searches, and still keeps a sum")
        recent.remember(" magnets ")
        recent.barClosed(query: "", topRowID: nil)
        suite.expect(recent.searches == ["magnets"] && recent.held == nil,
                     "a search cleared with Escape is still there to go back to")
        recent.clear()
        suite.expect(recent == CommandBarRecentSearches(), "clearing leaves nothing")
    }

    static func landings(_ suite: TestSuite) {
        func due(_ now: Double, first: Double, key: Double) -> Bool {
            CommandBarLandings.areDue(now: now, firstLanding: first, lastKey: key)
        }
        suite.expect(due(10, first: 10, key: 0), "with nobody typing, results join at once")
        suite.expect(!due(10.1, first: 10, key: 10.05) && due(10.25, first: 10, key: 10.05),
                     "while someone types, they wait for a pause")
        suite.expect(due(10.5, first: 10, key: 10.49), "they never wait longer than half a second")
    }

    static func sources(_ suite: TestSuite) {
        let expected: [(CommandBarSource, String)] = [
            (.browserTabs, "tab.x"), (.bookmarks, "bookmark.x"), (.history, "history.x"),
            (.contacts, "contact.x"), (.calendar, "event.x"), (.recentDocuments, "recent.x"),
            (.scriptCommands, "rscript.x"), (.ai, "ai.ask"), (.screenHistory, "recall.x"),
            (.recentSearches, "typed.0"),
        ]
        for (source, id) in expected {
            suite.expect(CommandBarPreferences.source(ofRowID: id) == source, "\(id) belongs to \(source)")
        }
        suite.expect(CommandBarPreferences.source(ofRowID: "action.launcher.restartFinder") == .actions,
                     "launcher built-ins are actions")
        suite.expect(CommandBarPreferences.rankBias(for: .history) < CommandBarPreferences.rankBias(for: .bookmarks),
                     "history sits under bookmarks")
    }
}
