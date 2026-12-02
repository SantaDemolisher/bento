// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// The launcher's pure logic: matching and ranking, answers, script command
/// metadata, AI wire formats, browser data and latency bookkeeping.
enum LauncherTests {
    static func run(_ suite: TestSuite) {
        LauncherSessionTests.run(suite)
        fuzzy(suite)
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
