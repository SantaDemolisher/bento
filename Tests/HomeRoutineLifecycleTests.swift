// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// The production scheduler, executor and rollback run on the main actor.
enum HomeRoutineLifecycleTests {
    enum AppFeature { case homeRoutines; static var available = true; var isAvailable: Bool { Self.available } }
    enum HomeDockLight {
        struct Ports: Equatable { let number: Int }
        static var restored: [Ports] = []
        static func powerOn(_ ports: [Ports]) -> [Ports] { restored += ports; return [] }
        /// The dock takes as long to answer as a test holds this.
        static let answers = DispatchSemaphore(value: 0)
        static func powerOffEmpty() -> [Ports] { answers.wait(); return [.init(number: 3)] }
    }
    enum HomeGalaxyKeyboard {
        static var restored: [UInt8] = []
        static func restoreBrightness(_ level: UInt8) -> Bool { restored.append(level); return true }
    }
    final class BrightnessService {
        static let shared = BrightnessService()
        func restoreTemporaryKeyboardLight(_ level: Float) -> Bool { true }
    }
    final class Mouse {
        var color = HomeMouseColor.black
        func stop() async {}
        func restore(color: HomeMouseColor) async { self.color = color }
    }

    @MainActor final class Service {
        typealias AppFeature = HomeRoutineLifecycleTests.AppFeature
        typealias HomeDockLight = HomeRoutineLifecycleTests.HomeDockLight
        typealias HomeGalaxyKeyboard = HomeRoutineLifecycleTests.HomeGalaxyKeyboard
        typealias BrightnessService = HomeRoutineLifecycleTests.BrightnessService

        var timer: Timer?
        var nextRun: Date?
        var routines: [HomeRoutine] = []
        var pendingScheduled: [UUID: HomeRoutine.PendingRun] = [:]
        var shuttingDown = false
        var connecting = false
        var routineTask: Task<Void, Never>?
        var hardwareTask: Task<Void, Never>?
        var bounceTask: Task<Void, Never>?
        var restoreAfterRoutine = false
        var canRestoreDuringStep = false
        var runningID: UUID?
        var status: HomeRoutineStatus?
        var hueNeedsPairing = false
        var lightingHeld = false
        var nightAssertion = 0
        var mouse: Mouse?
        var mouseColor: HomeMouseColor?
        var keyboardLevel: Float?
        var galaxyLevel: UInt8?
        var dockPorts: [HomeDockLight.Ports] = []
        var testedPorts: [HomeDockLight.Ports] = []
        var restoreGeneration = 0
        var actions: [HomeRoutine.Action] = []
        var onStep: ((HomeRoutine.Step) -> Void)?
        var stepError: Error?
        var announced: [String] = []
        var announcementTime: Duration = .milliseconds(1)
        /// Steps and announcements in the order they happened.
        var events: [String] = []
        func announce(_ failure: String) { announced.append(failure); events.append("announce") }
        func save(_ items: [HomeRoutine]) {
            routines = items
            reschedule()
        }
        func scheduleTimer(at fire: Date) { nextRun = fire }
        func removeClockObservers() {}
        func perform(_ step: HomeRoutine.Step) async throws {
            actions.append(step.action)
            events.append(step.action.rawValue)
            onStep?(step)
            if let stepError { throw stepError }
        }
        func stopWatchingWake() {}
        func watchForWake() {
            lightingHeld = nightAssertion != 0 || mouse != nil || keyboardLevel != nil || galaxyLevel != nil || !dockPorts.isEmpty
        }
        func IOPMAssertionRelease(_ id: Int) { precondition(id != 0) }
        func drain() {
            let end = Date().addingTimeInterval(5)
            while routineTask != nil || hardwareTask != nil, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        }
        /// Long enough for a task that should not start to have started.
        func settle() {
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            drain()
        }
        func turn(until done: () -> Bool) {
            let end = Date().addingTimeInterval(5)
            while !done(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        }
    }

    @MainActor static func run(_ suite: TestSuite) {
        let service = Service()
        func once(_ action: HomeRoutine.Action, _ date: Date) -> HomeRoutine {
            HomeRoutine(title: action.title, steps: [.new(action)], scheduling: .once, scheduled: true, date: date)
        }
        let now = Date()
        let stale = once(.shortcut, now.addingTimeInterval(-300))
        let first = once(.wait, now.addingTimeInterval(-12))
        let second = once(.openURL, now.addingTimeInterval(-10))
        service.routines = [second, stale, first]
        service.nextRun = stale.date
        service.connecting = true
        service.fireScheduled(at: stale.date)
        suite.expect(service.pendingScheduled.count == 2 && service.routines.filter(\.scheduled).count == 2,
                     "a late callback queues timely routines and expires only the missed one-shot")
        service.connecting = false
        service.onStep = { step in if step.action == .wait { service.routineTask?.cancel() } }
        service.runPendingSchedules()
        service.drain()
        service.fireScheduled(at: stale.date)
        suite.expect(service.actions == [.wait, .openURL] && !service.routines.contains(where: \.scheduled),
                     "canceling the first queued routine still runs the other one-shot once and in order")

        let reopened = Service()
        var repeating = once(.script, now)
        repeating.scheduling = .daily
        let calendar = Calendar.current
        let missedMinute = calendar.dateInterval(of: .minute, for: now)!.start
        repeating.hour = calendar.component(.hour, from: missedMinute)
        repeating.minute = calendar.component(.minute, from: missedMinute)
        let reopenedAt = now
        let timely = once(.wait, reopenedAt.addingTimeInterval(-10))
        let expired = once(.openURL, reopenedAt.addingTimeInterval(-95))
        let future = once(.shortcut, reopenedAt.addingTimeInterval(120))
        reopened.routines = [repeating, timely, expired, future]
        reopened.reschedule(after: reopenedAt)
        reopened.drain()
        suite.expect(reopened.actions == [.wait] && reopened.routines.filter(\.scheduled) == [repeating, future]
                     && reopened.nextRun == future.date,
                     "reopening runs a timely one-shot, disarms an expired one and leaves repeats for their next occurrence")

        let adjustedClock = Service()
        adjustedClock.routines = [future]
        adjustedClock.pendingScheduled[future.id] = .init(deadline: future.date, receivedAtUptime: 0)
        adjustedClock.runPendingSchedules(now: now)
        suite.expect(adjustedClock.routines.first?.scheduled == true && adjustedClock.nextRun == future.date
                     && adjustedClock.pendingScheduled.isEmpty && adjustedClock.routineTask == nil,
                     "a queued one-shot remains armed at its deadline if the wall clock moves back")

        let button = Service()
        let playlist = HomeRoutine.playlist(named: "Rain", link: "https://open.spotify.com/playlist/abc", menuBar: true)
        button.routines = [playlist]
        button.stepError = NSError(domain: "home", code: 1, userInfo: [NSLocalizedDescriptionKey: "Install Spotify to play this."])
        button.runSaved(playlist)
        button.drain()
        suite.expect(button.actions == [.playMusic] && button.announced.isEmpty,
                     "a routine run from the panel leaves its failure to the panel's status line")
        button.runSaved(playlist, announcing: true)
        button.drain()
        suite.expect(button.announced.count == 1 && button.announced[0].contains("Install Spotify"),
                     "a menu bar button says why it could not play")

        let night = Service()
        let lightsOut = HomeRoutine(title: "Lights Out", steps: [.new(.wait), .new(.sleepDisplays)])
        night.routines = [lightsOut]
        night.onStep = { night.stepError = $0.action == .wait ? NSError(domain: "home", code: 2) : nil }
        night.runSaved(lightsOut, announcing: true)
        night.drain()
        suite.expect(night.events == ["wait", "announce", "sleepDisplays"],
                     "a failure is shown once, before the routine turns the displays off")
        night.events = []
        night.onStep = { _ in night.stepError = nil }
        night.announcementTime = .seconds(60)
        night.runSaved(lightsOut, announcing: true)
        night.drain()
        suite.expect(night.events == ["wait", "sleepDisplays"], "with nothing to say, the displays turn off at once")

        let ran = Date()
        let done = HomeRoutineStatus(text: "Lights Out completed.", date: ran)
        let failure = HomeRoutineStatus(text: "Fireplace · No bridge", failed: true, date: ran)
        suite.expect(HomeRoutineStatus.lines(hue: "No bridge", routine: done, now: ran) == ["No bridge", done.text],
                     "a light that didn't answer is explained before the last routine's result")
        suite.expect(HomeRoutineStatus.lines(hue: nil, routine: done, now: ran.addingTimeInterval(61)).isEmpty,
                     "a routine that worked is news for a minute")
        let kept = HomeRoutineStatus.lines(hue: nil, routine: failure, now: ran.addingTimeInterval(8 * 3600)).first ?? ""
        suite.expect(kept.hasPrefix(failure.text) && kept.contains(ran.formatted(date: .omitted, time: .shortened)),
                     "a failure is still there in the morning, with its time")
        suite.expect(button.status?.failed == true, "a run with a failed step is kept as a failure")

        let confirmation = Service()
        confirmation.runSaved(first)
        suite.expect(confirmation.routineTask == nil, "a launcher row cannot run a deleted routine")
        var updated = first
        updated.steps[0].count += 1
        confirmation.routines = [updated]
        confirmation.runSaved(first)
        suite.expect(confirmation.routineTask == nil, "a confirmation for old action settings cannot run the edited routine")
        var approvedScript = first
        approvedScript.steps[0].action = .script
        approvedScript.steps[0].argument = "fixture \u{00e9}"
        updated = approvedScript
        updated.steps[0].argument = "fixture e\u{0301}"
        confirmation.routines = [updated]
        confirmation.runSaved(approvedScript)
        suite.expect(confirmation.routineTask == nil, "the exact command bytes must match the confirmed action")
        updated = first
        updated.scheduled = false
        confirmation.routines = [updated]
        confirmation.runSaved(first)
        confirmation.drain()
        suite.expect(confirmation.actions == [.wait], "consuming the schedule leaves the same routine available to run manually")

        HomeGalaxyKeyboard.restored = []
        HomeDockLight.restored = []
        let original = HomeMouseColor(red: 2, green: 3, blue: 4)
        service.mouse = Mouse()
        service.mouseColor = original
        service.keyboardLevel = 0.6
        service.dockPorts = [.init(number: 1)]
        service.onStep = { _ in
            service.mouseColor = .black
            service.galaxyLevel = 70
            service.dockPorts.append(.init(number: 2))
            service.nightAssertion = 9
            service.watchForWake()
            service.routineTask?.cancel()
        }
        service.run(first)
        service.drain()
        suite.expect(service.mouse?.color == original && service.keyboardLevel == 0.6 && service.nightAssertion == 0
                     && service.dockPorts == [.init(number: 1)] && HomeDockLight.restored == [.init(number: 2)]
                     && HomeGalaxyKeyboard.restored == [70] && service.galaxyLevel == nil,
                     "canceling a routine releases only its new lighting holds and reinstates the earlier mouse color")

        var restoredDuringWait = false
        service.onStep = { _ in
            service.restoreLighting()
            restoredDuringWait = service.hardwareTask != nil
        }
        service.run(first)
        service.drain()
        suite.expect(restoredDuringWait && !service.lightingHeld,
                     "display wake can restore lighting during a Wait step without waiting for the routine to end")

        let dock = Service()
        HomeDockLight.restored = []
        dock.mouse = Mouse()
        dock.mouseColor = original
        dock.nightAssertion = 4
        var cut: Bool?, again: Bool?
        Task { cut = await dock.testDockLight() }
        dock.turn { dock.hardwareTask != nil }
        Task { again = await dock.testDockLight() }
        dock.turn { again != nil }
        dock.run(first)
        suite.expect(again == false && cut == nil && dock.routineTask == nil && dock.status?.text.contains("already running") == true,
                     "nothing else uses the dock while a light test waits for it")
        HomeDockLight.answers.signal()
        dock.turn { cut != nil }
        suite.expect(cut == true && dock.dockPorts == [.init(number: 3)] && dock.lightingHeld, "the test holds the sockets it cut")
        dock.dockPorts.append(.init(number: 8))
        dock.endDockLightTest()
        dock.turn { HomeDockLight.restored.count == 1 && dock.hardwareTask == nil }
        suite.expect(HomeDockLight.restored == [.init(number: 3)] && dock.dockPorts == [.init(number: 8)]
                     && dock.mouseColor == original && dock.nightAssertion == 4,
                     "ending the test powers only the sockets it cut and leaves every other hold")

        // Waking the displays ends the test too. What a routine cuts after
        // that is the routine's, whenever the question is answered.
        let woken = Service()
        cut = nil
        Task { cut = await woken.testDockLight() }
        HomeDockLight.answers.signal()
        woken.turn { cut != nil }
        woken.restoreLighting()
        woken.drain()
        suite.expect(woken.dockPorts.isEmpty && woken.testedPorts.isEmpty, "waking the displays ends a light test")
        HomeDockLight.restored = []
        woken.dockPorts = [.init(number: 3)]
        woken.endDockLightTest()
        woken.settle()
        suite.expect(HomeDockLight.restored.isEmpty && woken.dockPorts == [.init(number: 3)],
                     "answering an ended test leaves the same sockets off for the routine that cut them since")
        // The answer waits for a routine that is running, and that may end the test as well.
        let taken = Service()
        cut = nil
        Task { cut = await taken.testDockLight() }
        HomeDockLight.answers.signal()
        taken.turn { cut != nil }
        taken.onStep = { _ in
            taken.endDockLightTest()
            taken.testedPorts = []
        }
        taken.run(first)
        taken.drain()
        taken.settle()
        suite.expect(HomeDockLight.restored.isEmpty && taken.dockPorts == [.init(number: 3)],
                     "a routine that takes the test's sockets over keeps them off")
        taken.testedPorts = [.init(number: 3)]
        taken.onStep = { _ in
            taken.testedPorts = []
            taken.routineTask?.cancel()
        }
        taken.run(first)
        taken.drain()
        suite.expect(HomeDockLight.restored == [.init(number: 3)] && taken.dockPorts.isEmpty,
                     "and canceling it powers them again")

        let removed = Service()
        HomeDockLight.restored = []
        cut = nil
        Task { cut = await removed.testDockLight() }
        removed.turn { removed.hardwareTask != nil }
        AppFeature.available = false
        HomeDockLight.answers.signal()
        removed.turn { cut != nil }
        AppFeature.available = true
        suite.expect(cut == false && removed.dockPorts.isEmpty && HomeDockLight.restored == [.init(number: 3)],
                     "turning the feature off while the dock answers powers the sockets again")
    }
}
