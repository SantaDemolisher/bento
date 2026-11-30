// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

enum FocusTests {
    /// The real refresh(), with a stand-in for the helper's registration.
    final class HardBlock {
        enum Status { case enabled, requiresApproval }
        final class Service { var status = Status.enabled }
        final class Timer { var cancels = 0; func cancel() { cancels += 1 } }
        let service = Service()
        var state = Status.enabled
        var isWorking = false
        var endsAt: Date?
        var message: String?
        var cleanupUnconfirmed = false
        var lockDeadline: ContinuousClock.Instant?
        var expiry: Timer? = Timer()
        var delays: [TimeInterval] = []
        var sends = 0
        func scheduleRefresh(after delay: TimeInterval) { delays.append(delay) }
    }

    private static func testLostHelper(_ suite: TestSuite) {
        func near(_ delay: TimeInterval?, _ expected: TimeInterval) -> Bool {
            delay.map { abs($0 - expected) < 1 } ?? false
        }
        let lock = HardBlock()
        var started: [TimeInterval] = []
        lock.requestEnded(.init(remaining: 60)) { started.append($0) }
        suite.expect(lock.endsAt != nil && lock.lockDeadline != nil && started == [60] && near(lock.delays.last, 60.5),
                     "a new lock is remembered and checked when it ends")
        lock.service.status = .requiresApproval
        lock.refresh()
        suite.expect(lock.endsAt != nil && lock.delays.count == 2 && near(lock.delays.last, 60.5)
                     && !lock.cleanupUnconfirmed,
                     "losing the helper keeps an active lock and checks again when it ends")
        lock.endsAt = Date().addingTimeInterval(-3600)
        lock.refresh()
        suite.expect(lock.endsAt != nil && lock.delays.count == 3 && !lock.cleanupUnconfirmed,
                     "moving the clock forward doesn't end the lock early")
        lock.endsAt = Date().addingTimeInterval(3600)
        lock.lockDeadline = .now - .seconds(1)
        lock.refresh()
        suite.expect(lock.endsAt == nil && lock.lockDeadline == nil && lock.delays.count == 3
                     && lock.cleanupUnconfirmed && lock.sends == 0,
                     "a finished lock lets go, even if the clock moved back, and warns that sites may stay blocked")
        lock.refresh()
        suite.expect(lock.cleanupUnconfirmed, "the warning stays while the helper is off")
        lock.service.status = .enabled
        lock.refresh()
        suite.expect(lock.sends == 1 && lock.state == .enabled && lock.cleanupUnconfirmed,
                     "asking the helper again doesn't clear the warning")
        lock.requestEnded(nil, completion: nil)
        suite.expect(lock.cleanupUnconfirmed, "a lost reply doesn't clear the warning")
        for error in [FocusHardBlockReply.Failure.hostsUnavailable, .serviceUpdating] {
            lock.requestEnded(.init(error: error), completion: nil)
            suite.expect(lock.cleanupUnconfirmed, "a failed reply doesn't clear the warning (\(error))")
        }
        lock.requestEnded(.init(), completion: nil)
        suite.expect(!lock.cleanupUnconfirmed, "the warning clears once the helper confirms the cleanup")

        let working = HardBlock()
        working.isWorking = true
        working.lockDeadline = .now - .seconds(1)
        working.endsAt = Date()
        working.service.status = .requiresApproval
        working.refresh()
        suite.expect(working.endsAt != nil && working.delays.isEmpty, "a request in progress finishes first")
        working.requestEnded(nil, completion: nil)
        suite.expect(working.state == .requiresApproval && working.endsAt == nil && working.delays.isEmpty
                     && working.cleanupUnconfirmed,
                     "a helper turned off during a request is noticed as soon as the request ends")

        let unanswered = HardBlock()
        unanswered.requestEnded(.init(remaining: 60), completion: nil)
        unanswered.requestEnded(nil, completion: nil)
        suite.expect(unanswered.endsAt != nil && unanswered.delays.last == 30,
                     "a helper that's still on but doesn't answer is asked again in 30 seconds")
    }

    static func run(_ suite: TestSuite) {
        testLostHelper(suite)
        rules(suite)
        schedule(suite)
        screenTime(suite)
        eyeBreak(suite)
        hosts(suite)
        timer(suite)
        integration(suite)
    }

    private static func rules(_ suite: TestSuite) {
        suite.expect(FocusDomain.normalize(" HTTPS://Video.Example.com.:443/watch?v=1 ") == "video.example.com",
                     "pasted URLs store canonical hostnames only")
        for text in ["localhost", "127.0.0.1", "bad label.example.com", "example.com@evil.com", "*.example.com", "file:///etc/hosts"] {
            suite.expect(FocusDomain.normalize(text) == nil, "rejects \(text)")
        }
        suite.expect(FocusDomain.matches("play.example.com", domain: "example.com", includeSubdomains: true),
                     "subdomain matching is opt-in")
        suite.expect(!FocusDomain.matches("notexample.com", domain: "example.com", includeSubdomains: true),
                     "subdomain matching requires a DNS label boundary")
        var config = FocusConfiguration()
        suite.expect(config.rules.isEmpty && config.hardDomains.isEmpty && !config.tracksApps
                     && !config.tracksWebsites && !config.showsAgenda, "no active defaults")
        let family = FocusRule(kind: .website, target: "example.com", name: "", includesSubdomains: true)
        let exact = FocusRule(kind: .website, target: "news.example.com", name: "")
        let school = FocusRule(kind: .website, target: "class.example.com", name: "")
        config.rules = [family, exact, school]
        config.allowedDomains = ["class.example.com"]
        suite.expect(config.isAllowed("course.class.example.com"), "allow an override and its subdomains")
        suite.expect(config.hardDomains == ["news.example.com"], "omit protected hosts and overlapping family rules")
        config.rules[0].includesSubdomains = false
        suite.expect(config.hardDomains == ["news.example.com"],
                     "protect the sign-in parent of a school domain even with an exact rule")
        suite.expect(FocusConfiguration.decode(config.encode()) == config, "backup preferences round-trip")
        suite.expect(config.activeRules(at: .now, session: false).isEmpty, "no rules when idle and unscheduled")
        config.rules[0].enabled = false
        suite.expect(config.activeRules(at: .now, session: true).count == 2, "disabled rules stay off during focus")
    }

    private static func schedule(_ suite: TestSuite) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let format = ISO8601DateFormatter()
        let monday = format.date(from: "2026-11-23T23:45:00Z")!
        let tuesday = format.date(from: "2026-11-24T00:30:00Z")!
        let end = format.date(from: "2026-11-24T02:00:00Z")!
        let rule = FocusRule(kind: .app, target: "test.app", name: "Test")
        let block = FocusSchedule(weekdays: [2], startMinute: 23 * 60, endMinute: 120, ruleIDs: [rule.id])
        var config = FocusConfiguration()
        config.rules = [rule, FocusRule(kind: .app, target: "other.app", name: "Other")]
        config.schedules = [block]

        suite.expect(block.contains(monday, calendar: calendar), "overnight schedule starts on selected weekday")
        suite.expect(block.contains(tuesday, calendar: calendar), "overnight window continues into the following day")
        suite.expect(!block.contains(end, calendar: calendar), "schedule ends at its closing boundary")
        suite.expect(block.nextBoundary(after: monday, calendar: calendar) == end, "one-shot scheduler finds overnight end")
        suite.expect(config.activeRules(at: tuesday, calendar: calendar, session: false) == [rule],
                     "scheduling arms only the selected rules")

        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        let repeated = FocusSchedule(weekdays: [1], startMinute: 90, endMinute: 150)
        let beforeRollback = format.date(from: "2026-11-01T05:50:00Z")!
        let rollback = format.date(from: "2026-11-01T06:00:00Z")!
        suite.expect(repeated.contains(beforeRollback, calendar: calendar)
                     && !repeated.contains(rollback, calendar: calendar)
                     && repeated.nextBoundary(after: beforeRollback, calendar: calendar) == rollback,
                     "a wall-clock Focus window ends when the clock rolls back before its start")
        suite.expect(repeated.nextBoundary(after: rollback, calendar: calendar)
                     == format.date(from: "2026-11-01T06:30:00Z"),
                     "the Focus window starts again at the second local 1:30")
    }

    private static func screenTime(_ suite: TestSuite) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let format = ISO8601DateFormatter()
        let from = format.date(from: "2026-11-23T23:59:40Z")!
        let to = from.addingTimeInterval(50)
        let app = FocusUsageKey(kind: .app, target: "test.app")
        let website = FocusUsageKey(kind: .website, target: "example.com")
        var history = FocusHistory()
        history.recordTime(app, name: "Test", from: from, to: to, calendar: calendar)
        history.recordOpen(app, name: "Test", at: from, calendar: calendar)
        suite.expect(history.days["2026-11-23"]?[app]?.seconds == 20, "split time before midnight")
        suite.expect(history.days["2026-11-24"]?[app]?.seconds == 30, "split time after midnight")
        suite.expect(history.days["2026-11-23"]?[app]?.opens == 1, "open belongs to the activation day")
        var config = FocusConfiguration()
        config.tracksApps = true
        config.dailyLimitMinutes[app.target] = 1
        history.recordTime(app, name: "Test", from: from.addingTimeInterval(-40), to: from, calendar: calendar)
        let yesterday = history.days["2026-11-23"]?[app]?.seconds ?? 0
        let today = history.days["2026-11-24"]?[app]?.seconds ?? 0
        suite.expect(config.dailyLimitReached(for: app.target, trackedSeconds: yesterday),
                     "the daily limit takes effect at exactly the configured usage")
        suite.expect(!config.dailyLimitReached(for: app.target, trackedSeconds: today),
                     "yesterday's limit no longer restricts the app after midnight")
        config.dailyLimitMinutes[app.target] = 2
        suite.expect(!config.dailyLimitReached(for: app.target, trackedSeconds: yesterday),
                     "raising a daily limit above today's usage lifts the restriction")
        config.tracksApps = false
        suite.expect(!config.dailyLimitReached(for: app.target, trackedSeconds: 120),
                     "disabling app tracking lifts an already reached limit")
        history.prune(days: 1, at: to, calendar: calendar)
        suite.expect(history.days.count == 1 && history.days["2026-11-24"] != nil, "prune excludes earlier days")
        var ledger = FocusUsageLedger()
        ledger.update(.website, target: website.target, name: website.target, at: to, countOpen: true, history: &history)
        ledger.update(.website, target: website.target, name: website.target, at: to.addingTimeInterval(2),
                      countOpen: true, history: &history)
        let day = FocusHistory.dayKey(to)
        let snapshot = ledger.snapshot(at: to.addingTimeInterval(5), history: history)
        suite.expect(snapshot.days[day]?[website]?.opens == 1, "repeated AX events do not create extra opens")
        suite.expect(snapshot.days[day]?[website]?.seconds == 5 && history.days[day]?[website]?.seconds == 0,
                     "view snapshots include in-flight time without writing to disk")
        ledger.checkpoint(at: to.addingTimeInterval(5), history: &history)
        suite.expect(ledger.snapshot(at: to.addingTimeInterval(8), history: history).days[day]?[website]?.seconds == 8,
                     "checkpoint accounts only the new interval")
        history.recordSession(FocusCompletedSession(startedAt: to, seconds: 25 * 60, completed: true, pomodoro: true))
        history.clearUsage()
        suite.expect(history.days.isEmpty && history.sessions.count == 1, "clear usage preserves focus periods")
    }

    private static func eyeBreak(_ suite: TestSuite) {
        let start = Date(timeIntervalSince1970: 100)
        var clock = FocusEyeBreakClock()
        clock.resume(at: start)
        clock.pause(at: start.addingTimeInterval(900))
        suite.expect(clock.elapsed(at: start.addingTimeInterval(2000)) == 900,
                     "idle time does not advance the eye break clock")
        clock.resume(at: start.addingTimeInterval(2100))
        clock.resume(at: start.addingTimeInterval(2200))
        suite.expect(clock.elapsed(at: start.addingTimeInterval(2400)) == 1200,
                     "the eye break clock resumes the existing interval without a second anchor")
        clock.snooze(for: 300, interval: 1200)
        clock.resume(at: start.addingTimeInterval(2400))
        suite.expect(clock.elapsed(at: start.addingTimeInterval(2699)) == 1199
                     && clock.elapsed(at: start.addingTimeInterval(2700)) == 1200,
                     "snooze offers another break after five minutes of active use")
        var config = FocusConfiguration()
        config.eyeBreakMinutes = 20
        let saved = FocusConfiguration.decode(config.encode())
        suite.expect(saved.eyeBreakMinutes == 20 && saved.eyeBreakSeconds == nil && saved.strictEyeBreaks == nil,
                     "older Focus setups keep the default eye break duration and controls")
        config.eyeBreakSeconds = 145
        suite.expect(FocusConfiguration.decode(config.encode()).eyeBreakSeconds == 120,
                     "an imported break duration stays within the supported range")
    }

    private static func hosts(_ suite: TestSuite) {
        let encoder = JSONEncoder()
        for invalid in [
            FocusHardBlockRequest(domains: ["example.com\n127.0.0.1 localhost"], minutes: 10),
            .init(domains: ["example.com", "example.com"], minutes: 5),
            .init(domains: ["example.com"], minutes: 181),
            .init(domains: ["https://example.com"], minutes: 20),
            .init(domains: [], minutes: 20),
        ] {
            let data = (try? encoder.encode(invalid)) ?? Data()
            suite.expect(FocusHardBlockRequest.decode(data) == nil, "helper rejects malformed or out-of-bounds requests")
        }
        let date = Date(timeIntervalSince1970: 200)
        let lease = FocusHardBlockLease(expiresAt: date, bootID: "BOOT-A", continuousDeadline: 80_000_000_000)
        suite.expect(lease.remaining(at: date.addingTimeInterval(1000), bootID: "BOOT-A",
                                     continuousTime: 70_000_000_000) == 10, "same-boot duration ignores wall clock")
        suite.expect(lease.remaining(at: date.addingTimeInterval(-17), bootID: "BOOT-B",
                                     continuousTime: 500_000_000) == 17, "reboot falls back to the persistent expiry")
        suite.expect(FocusHardBlockReply.refreshDelay(for: nil, previouslyLocked: true) == 30
                     && FocusHardBlockReply.refreshDelay(for: .init(error: .hostsUnavailable), previouslyLocked: true) == 30
                     && FocusHardBlockReply.refreshDelay(for: .init(), previouslyLocked: true) == nil,
                     "an unconfirmed expiry retries until the helper confirms the lock ended")
        let namespace = "com.example.bento"
        let text = "# local entries\n127.0.0.1 localhost\r\n10.0.0.1 school.example"
        guard let clean = try? FocusHostsDocument(text: text, namespace: namespace),
              let edited = try? clean.installing(lease, domains: ["video.example"], namespace: namespace),
              let active = try? FocusHostsDocument(text: edited, namespace: namespace) else {
            return suite.expect(false, "valid hosts fixture installs and decodes")
        }
        suite.expect(active.lease == lease && active.cleanText == text, "expiry restores the original file byte for byte")
        let withoutFinalNewline = try? FocusHostsDocument(text: String(edited.dropLast()), namespace: namespace)
        suite.expect(withoutFinalNewline?.lease == lease && withoutFinalNewline?.cleanText == text,
                     "an editor trimming the final newline cannot strand an otherwise complete Focus block")
        suite.expect((try? FocusHostsDocument(text: String(edited.dropLast()) + " extended", namespace: namespace)) == nil,
                     "a partial end marker still fails closed")
        suite.expect(edited.contains("0.0.0.0 video.example\n:: video.example"), "both address families blocked")
        suite.expect((try? clean.installing(lease, domains: ["school.example"], namespace: namespace)) == nil,
                     "refuse to shadow an administrator’s host entry")
        suite.expect((try? FocusHostsDocument(text: edited + edited, namespace: namespace)) == nil,
                     "refuse duplicate lock blocks")
        let appended = "10.0.0.2 printer.example\n"
        suite.expect((try? FocusHostsDocument(text: edited + appended, namespace: namespace))?.cleanText
                     == text + "\n" + appended, "expiry preserves the line break before an appended hosts entry")
        let concurrentEdit = edited + "\n10.0.0.2 school2.example\n"
        suite.expect((try? FocusHostsDocument(text: concurrentEdit, namespace: namespace))?.cleanText
                     == text + "\n10.0.0.2 school2.example\n", "preserve unrelated entries even after an administrator edits hosts")
        suite.expect((try? FocusHostsDocument(text: edited, namespace: "com.example.other"))?.lease == nil,
                     "helpers cannot remove another build’s block")
    }

    private static func timer(_ suite: TestSuite) {
        var timer = NotchTimerSession()
        timer.start(mode: .timer, minutes: 1, now: 0, focusOwned: true, lockedSeconds: 52.5)
        suite.expect(timer.isFocusOwned && timer.isFocusLocked && timer.phase == .focus,
                     "locked sessions reuse the shared timer with the Focus phase")
        suite.expect(timer.deadline == 52.5 && !timer.finishIfDue(at: 52), "hard timer uses helper duration precisely")
        suite.expect(timer.finishIfDue(at: 52.5), "hard timer ends at the helper deadline")
    }

    private static func integration(_ suite: TestSuite) {
        suite.expect(!AppFeature.focus.installedByDefault, "Focus is opt-in")
        let keys = SettingsBackupSupport.exportKeys()
        suite.expect(keys.contains(DefaultsKey.focusConfiguration) && keys.contains(DefaultsKey.panelShowFocus),
                     "backup remembers Focus configuration and panel layout")
        suite.expect(!keys.contains(DefaultsKey.focusRequestsHelper), "helper ownership is machine state")
        let appGroup: (AppFeature) -> Bool = { $0 == .focus }
        suite.expect(AppFeature.activeFeatures(using: .accessibility, isAvailable: appGroup, boolFor: { _ in false },
                                              stringFor: { _ in nil }).isEmpty,
                     "empty setup does not need Accessibility")
        var config = FocusConfiguration()
        config.tracksWebsites = true
        config.showsAgenda = true
        let configuration = config.encode() ?? ""
        let machineData: [String: Any] = [DefaultsKey.focusConfiguration: configuration,
                                         DefaultsKey.focusRequestsHelper: true,
                                         "Focus/History.json": "private usage history"]
        let backup = SettingsBackupSupport.payload(appVersion: "1") { machineData[$0] }
        suite.expect(backup[SettingsBackupSupport.settingsKey] as? [String: String]
                     == [DefaultsKey.focusConfiguration: configuration], "only preferences leave the Mac in a backup")
        suite.expect(AppFeature.activeFeatures(using: .calendar, isAvailable: appGroup, boolFor: { _ in false },
                                              stringFor: { _ in config.encode() }) == [.focus],
                     "agenda permission follows its switch")
        suite.expect(AppFeature.activeFeatures(using: .accessibility, isAvailable: appGroup, boolFor: { _ in false },
                                              stringFor: { _ in config.encode() }) == [.focus],
                     "website tracking has a contextual Accessibility requirement")
    }
}
