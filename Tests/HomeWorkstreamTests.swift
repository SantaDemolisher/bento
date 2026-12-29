// SPDX-License-Identifier: GPL-3.0-or-later

import Carbon.HIToolbox
import Foundation
import os

enum HomeWorkstreamTests {
    final class Clicker {
        typealias EventTap = EventTapStandIn
        typealias AutoClickerService = Clicker
        static let shared = Clicker()
        var tap: EventTap?
        var stops: [String] = []
        func stop(message: String) { stops.append(message) }
    }

    static func run(_ suite: TestSuite) {
        hue(suite)
        hueRoutineTargets(suite)
        hueDisconnect(suite)
        routines(suite)
        MainActor.assumeIsolated { HomeRoutineLifecycleTests.run(suite) }
        automation(suite)
        clicker(suite)
        displays(suite)
        radial(suite)
    }

    // Bento: refine — how bridge replies become resources or errors.
    private static func hueReplies(_ suite: TestSuite) {
        let reply = Data(#"""
        {"errors":[],"data":[
          {"type":"room","id":"r","metadata":{"name":"Office"},"services":[{"rid":"g","rtype":"grouped_light"}]},
          {"type":"room","id":"odd","metadata":{"archetype":"office"}},
          {"type":"grouped_light","id":"g","on":{"on":true},"dimming":{"brightness":40}},
          {"type":"grouped_light","id":"switch","on":{"on":true}}
        ]}
        """#.utf8)
        let resources = try? HueBridge.resources(from: reply)
        suite.expect(resources?.map(\.id) == ["r", "odd", "g", "switch"],
                     "a resource missing an optional field still decodes")
        let dimmable = resources?.first { $0.id == "g" }
        let switchOnly = resources?.first { $0.id == "switch" }
        suite.expect(dimmable?.dimming?.brightness == 40
                     && switchOnly?.on?.on == true && switchOnly?.dimming == nil,
                     "bridge dimming is optional even for a switched-on group")
        let mismatched = Data(#"{"errors":[],"data":[{"type":"room","id":"a","on":"yes"},{"type":"room","id":"b"}]}"#.utf8)
        suite.expect((try? HueBridge.resources(from: mismatched))?.map(\.id) == ["b"],
                     "one resource of an unexpected shape is skipped instead of failing the whole read")
        suite.expect(catching { try HueBridge.resources(from: Data(#"{"errors":[]}"#.utf8)) } == .invalidResponse,
                     "an incomplete Hue reply cannot replace the last snapshot with empty rooms")
        let refused = Data(#"{"errors":[{"description":"unauthorized user"}],"data":[]}"#.utf8)
        suite.expect(catching { try HueBridge.resources(from: refused) } == .unauthorized(status: nil),
                     "a v2 unauthorized reply asks for pairing again")
        let v1 = Data(#"[{"error":{"type":1,"address":"/","description":"unauthorized user"}}]"#.utf8)
        suite.expect(catching { try HueBridge.resources(from: v1) } == .unauthorized(status: nil),
                     "the v1 unauthorized envelope asks for pairing again")
        suite.expect(catching { try HueBridge.resources(from: Data("<html>".utf8)) } == .invalidResponse,
                     "an unreadable body is not reported as a refusal")
        suite.expect(HueError.status(403).needsPairing && HueError.status(401).needsPairing
                     && !HueError.status(429).needsPairing && !HueError.status(503).needsPairing,
                     "only 401 and 403 among these HTTP statuses ask for pairing")
        suite.expect(HueError.missingCredentials.needsPairing && HueError.certificateChanged.needsPairing
                     && !HueError.disconnected.needsPairing,
                     "an existing setup with missing credentials or a changed certificate offers Pair Again")
        suite.expect(HueError.status(403).errorDescription?.contains("answered 403") == true
                     && HueError.status(503).errorDescription?.contains("503") == true,
                     "errors name the HTTP status the bridge answered")
    }

    private static func catching(_ body: () throws -> [HueResource]) -> HueError? {
        do { _ = try body(); return nil } catch { return error as? HueError }
    }

    private static func hueRoutineTargets(_ suite: TestSuite) {
        let fixture = Data(#"""
        {"errors":[],"data":[
          {"type":"room","id":"office","id_v1":"/groups/4","metadata":{"name":"Office"}},
          {"type":"zone","id":"upstairs","id_v1":"/groups/7","metadata":{"name":"Upstairs"}},
          {"type":"room","id":"unused","metadata":{"name":"Unused"}},
          {"type":"grouped_light","id":"office-group","owner":{"rid":"office","rtype":"room"},"on":{"on":true}},
          {"type":"grouped_light","id":"unused-group","owner":{"rid":"unused","rtype":"room"}},
          {"type":"scene","id":"a","id_v1":"/scenes/old-a","metadata":{"name":"Fireplace"},"group":{"rid":"office","rtype":"room"}},
          {"type":"scene","id":"b","metadata":{"name":"Fireplace"},"group":{"rid":"upstairs","rtype":"zone"}},
          {"type":"scene","id":"c","metadata":{"name":"Fireplace"},"group":{"rid":"unused","rtype":"room"}}
        ]}
        """#.utf8)
        let resources = (try? HueBridge.resources(from: fixture)) ?? []
        let snapshot = HueSnapshot(resources: resources)
        suite.expect(snapshot.switchableRooms.map(\.id) == ["office"],
                     "Room Off only offers rooms that resolve to a switchable grouped light")
        let available = Set(snapshot.timedScenes.map(\.id))
        suite.expect(available == ["a", "b"] && snapshot.fireplace(preferred: nil) == nil,
                     "a Fireplace timer requires a v1 room or zone and an unambiguous scene")
        let target = snapshot.fireplace(preferred: "/scenes/old-a")
        suite.expect(target?.id == "a" && target.flatMap(snapshot.offTimerGroup(for:)) == "/groups/4"
                     && snapshot.fireplace(preferred: "b").flatMap(snapshot.offTimerGroup(for:)) == "/groups/7",
                     "both migrated and explicit scene selections resolve the scene's own timer group")
        let single = HueSnapshot(resources: resources.filter { $0.id != "b" })
        suite.expect(single.fireplace(preferred: nil)?.id == "a" && single.fireplace(preferred: "removed") == nil,
                     "an unconfigured step uses the unique default and a stale selection never targets a different room")
        suite.expect(single.fireplace(chosen: "", saved: "removed")?.id == "a"
                     && single.fireplace(chosen: "removed", saved: "a") == nil
                     && snapshot.fireplace(chosen: "", saved: nil)?.id == "a"
                     && snapshot.fireplace(chosen: "", saved: "removed")?.id == "a"
                     && snapshot.fireplace(chosen: "", saved: "b")?.id == "b"
                     && snapshot.fireplace(chosen: "b", saved: "a")?.id == "b",
                     "the default falls back to the first Fireplace, and a chosen scene is never replaced")
    }

    private static func hueDisconnect(_ suite: TestSuite) {
        let domain = "com.sachinmitra.bento.tests.home-hue.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: domain)!
        let key = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            defaults.removePersistentDomain(forName: domain)
            try? FileManager.default.removeItem(at: key)
        }
        defaults.set("fixture.invalid", forKey: DefaultsKey.homeHueHost)
        defaults.set("fingerprint", forKey: DefaultsKey.homeHueFingerprint)
        defaults.set("scene", forKey: DefaultsKey.homeFireplaceScene)
        do {
            try Data("fixture-key".utf8).write(to: key)
            try HueCredentialStore.disconnect(defaults: defaults, keyURL: key)
            suite.expect(!FileManager.default.fileExists(atPath: key.path)
                         && defaults.string(forKey: DefaultsKey.homeHueHost) == nil
                         && defaults.string(forKey: DefaultsKey.homeHueFingerprint) == nil
                         && defaults.string(forKey: DefaultsKey.homeFireplaceScene) == nil,
                         "disconnect removes the bridge credentials and its default scene")
            suite.expect(defaults.bool(forKey: DefaultsKey.homeLightsOutImported),
                         "deliberate disconnect opts out of reimporting a legacy pairing on launch")
        } catch {
            suite.expect(false, "synthetic Hue disconnect succeeds: \(error)")
        }
    }

    private static func hue(_ suite: TestSuite) {
        let start = ContinuousClock.now
        let pairingWindow = HuePairingWindow(start: start)
        let finalHalfSecond = start.advanced(by: .milliseconds(29_500))
        suite.expect(pairingWindow.secondsRemaining(at: finalHalfSecond) == 1
                     && pairingWindow.secondsRemaining(at: pairingWindow.deadline) == 0,
                     "pairing countdown and registration use the same deadline")
        suite.expect(pairingWindow.nextAttempt(after: start) == start.advanced(by: .seconds(2))
                     && pairingWindow.nextAttempt(after: finalHalfSecond) == pairingWindow.deadline,
                     "the retry wait ends by the registration deadline")

        let original = Data(#"{"bridge":"bridge.test","username":"fake-app-key","scene":"night-scene"}"#.utf8)
        let legacy = try? JSONDecoder().decode(LightsOutHueSettings.self, from: original)
        guard let pairing = legacy?.pairing else {
            suite.expect(false, "Lights Out pairing file decodes")
            return
        }
        suite.expect(pairing.host == "bridge.test" && legacy?.scene == "night-scene",
                     "Lights Out host and scene are available for migration")
        suite.expect(HuePairing(host: "bridge.test/path", key: pairing.key) == nil, "bridge address cannot contain a route")
        suite.expect(HuePairing(host: "bridge.test", key: "fake/key") == nil, "legacy v1 path key cannot contain separators")

        let get = try? HueOperation.read("scene").request(pairing: pairing)
        suite.expect(get?.httpMethod == "GET" && get?.httpBody == nil, "resource refresh only reads the bridge")
        suite.expect(get?.url?.absoluteString == "https://bridge.test/clip/v2/resource/scene",
                     "resource refresh reads one typed endpoint over HTTPS, never the key in the URL")
        suite.expect(get?.value(forHTTPHeaderField: "hue-application-key") == pairing.key, "v2 carries the key as a header")
        suite.expect(HueOperation.readTypes.allSatisfy { (try? HueOperation.read($0).request(pairing: pairing)) != nil }
                     && (try? HueOperation.read("").request(pairing: pairing)) == nil
                     && (try? HueOperation.read("../api").request(pairing: pairing)) == nil,
                     "only the typed endpoints Bento models can be read, never the bare resource root")
        hueReplies(suite)

        let registration = try? HueOperation.registrationRequest(pairing: pairing)
        suite.expect(registration?.httpMethod == "POST" && registration?.url?.path == "/api"
                     && registration?.value(forHTTPHeaderField: "hue-application-key") == nil,
                     "new pairing requires a separate request without a key")

        let roomID = "11111111-2222-4333-8444-555555555555"
        let dim = try? HueOperation.brightness(id: roomID, percent: 200).request(pairing: pairing)
        let dimBody = body(of: dim)
        suite.expect(dim?.httpMethod == "PUT" && dim?.url?.path == "/clip/v2/resource/grouped_light/\(roomID)",
                     "room brightness targets grouped light")
        suite.expect((dimBody["dimming"] as? [String: Double])?["brightness"] == 100, "Hue brightness clamps to 100%")
        suite.expect((try? HueOperation.brightness(id: roomID, percent: .nan).request(pairing: pairing)) == nil,
                     "Hue brightness rejects nonfinite values")
        suite.expect((try? HueOperation.room(id: "../", on: true).request(pairing: pairing)) == nil,
                     "invalid Hue resource IDs are rejected")

        let recall = try? HueOperation.scene(id: roomID, dynamic: true, brightness: 20).request(pairing: pairing)
        let recallBody = body(of: recall)["recall"] as? [String: Any]
        suite.expect(recallBody?["action"] as? String == "dynamic_palette", "Fireplace preserves dynamic recall")
        suite.expect((recallBody?["dimming"] as? [String: Double])?["brightness"] == 20 && recallBody?["duration"] == nil,
                     "a scene is recalled at the brightness asked for, at the bridge's own pace")
        let windDown = try? HueOperation.scene(id: roomID, dynamic: false, brightness: 5,
                                               fadeSeconds: HueOperation.fadeSeconds).request(pairing: pairing)
        suite.expect((body(of: windDown)["recall"] as? [String: Any])?["duration"] as? Int == 5_000,
                     "Lights Out dims over five seconds, which the v2 API counts in milliseconds")

        let timer = try? HueOperation.scheduleBody(pairing: pairing, group: "/groups/4", minutes: 65)
        suite.expect(timer?["localtime"] as? String == "PT01:05:00" && timer?["autodelete"] as? Bool == true,
                     "Hue room-off timer runs on the bridge and deletes itself")
        let command = timer?["command"] as? [String: Any]
        suite.expect(command?["address"] as? String == "/api/fake-app-key/groups/4/action",
                     "Hue schedule is scoped to the selected bridge group")
        suite.expect((command?["body"] as? [String: Any])?["on"] as? Bool == false
                     && (command?["body"] as? [String: Any])?["transitiontime"] as? Int == 50,
                     "the bridge timer fades the room off over five seconds, which the v1 API counts in tenths")
        suite.expect((try? HueOperation.scheduleBody(pairing: pairing, group: "/lights/4", minutes: 65)) == nil,
                     "the timer refuses targets outside a Hue group")

        if let timer {
            var other = timer
            other["command"] = ["address": "/api/another-key/groups/4/action", "method": "PUT", "body": ["on": false]]
            suite.expect(HueOperation.replaces(timer, with: timer) && !HueOperation.replaces(other, with: timer),
                         "a matching Hue schedule name cannot delete a timer belonging to another app key")
        }
        let red = HueResource.XY.sRGB(red: 1, green: 0, blue: 0)
        suite.expectClose(red?.x ?? 0, 0.7006, "Hue sRGB red converts to the expected CIE x", tol: 0.001)
        suite.expect(HueResource.XY.sRGB(red: 0, green: 0, blue: 0) == nil, "black has no hue")
        let black = try? HueOperation.roomColor(id: roomID, red: 0, green: 0, blue: 0)?.request(pairing: pairing)
        let pickedRed = try? HueOperation.roomColor(id: roomID, red: 1, green: 0, blue: 0)?.request(pairing: pairing)
        let blackBody = body(of: black)
        let redBody = body(of: pickedRed)
        suite.expect((blackBody["on"] as? [String: Bool])?["on"] == false && blackBody["color"] == nil,
                     "applying black from the Hue color picker switches the selected group off")
        suite.expect((redBody["on"] as? [String: Bool])?["on"] == true && redBody["color"] != nil
                     && HueOperation.roomColor(id: roomID, red: .infinity, green: 0, blue: 0) == nil,
                     "other picked colors use Hue chromaticity and invalid colors are rejected")
        suite.expect(HueResource.Dimming(brightness: 1e20).displayBrightness == 100
                     && HueResource.Dimming(brightness: 42.5).displayBrightness == 42.5
                     && HueResource.Dimming(brightness: .nan).displayBrightness == nil,
                     "Hue control labels only convert bounded finite brightness to an integer")
        suite.expect((try? HueOperation.color(id: roomID, xy: .init(x: 0.9, y: 0.9)).request(pairing: pairing)) == nil,
                     "Hue color rejects malformed chromaticity")

        let keys = SettingsBackupSupport.exportKeys()
        suite.expect(keys.contains(DefaultsKey.homeRoutines) && keys.contains(DefaultsKey.autoClickerHotkey)
                     && keys.contains(DefaultsKey.displayPresets), "portable home, input and display preferences back up")
        suite.expect(!keys.contains(DefaultsKey.homeHueHost) && !keys.contains(DefaultsKey.homeHueFingerprint),
                     "Hue pairing metadata stays on its Mac with the Keychain item")
    }

    private static func body(of request: URLRequest?) -> [String: Any] {
        guard let bytes = request?.httpBody else { return [:] }
        return (try? JSONSerialization.jsonObject(with: bytes) as? [String: Any]) ?? [:]
    }

    private static func routines(_ suite: TestSuite) {
        let builtIn = HomeRoutine.lightsOut
        let template = HomeRoutine.template(builtIn)
        suite.expect(template.id != builtIn.id && template.steps.first?.id != builtIn.steps.first?.id,
                     "a new Lights Out routine has independent identities")
        suite.expect(template.steps.last?.action == .sleepDisplays && !template.scheduled,
                     "Lights Out sleeps displays after device steps and starts unarmed")
        suite.expect(HomeRoutine.nightSwitch.steps.map(\.action) == [.nightSwitch],
                     "Night Switch uses the wake-bound display and mouse action")

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        let now = Date(timeIntervalSince1970: 1_798_761_600) // 2027-01-01 00:00 UTC
        let night = HomeRoutine.template(.nightSwitch, now: now, calendar: calendar)
        suite.expect(night.scheduling == .once && !night.scheduled && night.date == now.addingTimeInterval(23 * 3_600),
                     "Night Switch opens with tonight preselected and remains unarmed")
        let late = now.addingTimeInterval(23 * 3_600 + 5 * 60)
        suite.expect(HomeRoutine.nightSwitchDate(hour: 23, minute: 0, after: late, calendar: calendar)
                     == night.date.addingTimeInterval(86_400), "the elapsed Night Switch time rolls over to tomorrow")
        suite.expect(HomeRoutine.isTimely(now, now: now.addingTimeInterval(89))
                     && !HomeRoutine.isTimely(now, now: now.addingTimeInterval(90)),
                     "schedules leave a brief delivery window and skip stale runs")
        var routine = template
        routine.date = now.addingTimeInterval(60)
        routine.scheduling = .once
        suite.expect(routine.nextRun(after: now, calendar: calendar) == nil, "saved time alone never arms a routine")
        routine.scheduled = true
        suite.expect(routine.nextRun(after: now, calendar: calendar) == routine.date, "armed one-shot keeps its deadline")
        suite.expect(routine.nextRun(after: routine.date, calendar: calendar) == nil,
                     "elapsed one-shot is not replayed")
        routine.scheduling = .weekdays
        routine.hour = 22
        routine.minute = 30
        if let friday = calendar.date(from: .init(year: 2026, month: 11, day: 27, hour: 23)),
           let next = routine.nextRun(after: friday, calendar: calendar) {
            let parts = calendar.dateComponents([.weekday, .hour, .minute], from: next)
            suite.expect(parts.weekday == 2 && parts.hour == 22 && parts.minute == 30,
                         "weekday recurrence skips the weekend")
        } else {
            suite.expect(false, "weekday recurrence produces a date")
        }

        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        let iso = ISO8601DateFormatter()
        routine.scheduling = .daily
        routine.hour = 1
        routine.minute = 30
        let wake = iso.date(from: "2026-11-02T06:30:15Z")!
        let missed = wake.addingTimeInterval(-600)
        suite.expect(routine.dueRun(from: missed, through: wake, calendar: calendar) == wake.addingTimeInterval(-15),
                     "a late earlier timer still delivers a newly due routine on wake")
        suite.expect(routine.dueRun(from: missed, through: wake.addingTimeInterval(75), calendar: calendar) == nil,
                     "a stale recurring action stays skipped")
        var oneShot = routine
        oneShot.scheduling = .once
        oneShot.date = missed.addingTimeInterval(30)
        suite.expect(oneShot.dueRun(from: missed, through: wake, calendar: calendar) == oneShot.date,
                     "a one-shot passed during sleep can be disarmed without running its actions")
        let queued = HomeRoutine.PendingRun(deadline: wake, receivedAtUptime: 100)
        suite.expect(queued.isTimely(now: wake.addingTimeInterval(300), uptime: 400)
                     && !queued.isTimely(now: wake.addingTimeInterval(300), uptime: 170),
                     "a busy awake routine can delay delivery, but a sleep cannot replay a stale queued action")
        let repeatedHour = iso.date(from: "2026-11-01T06:00:00Z")!
        suite.expect(routine.nextRun(after: repeatedHour, calendar: calendar)
                     == iso.date(from: "2026-11-02T06:30:00Z"),
                     "recalculating in the repeated hour does not arm a second 1:30 routine")
        routine.hour = 2
        suite.expect(routine.nextRun(after: iso.date(from: "2026-03-08T05:00:00Z")!, calendar: calendar)
                     == iso.date(from: "2026-03-08T07:00:00Z"),
                     "the spring-forward gap moves the run to the first valid minute")

        var writes: [UInt8] = []
        func restoreKeyboard(reading: UInt8?) -> Bool {
            HomeGalaxyKeyboard.restoreBrightness(80, read: { reading }, write: { writes.append($0); return true })
        }
        suite.expect(!restoreKeyboard(reading: nil) && restoreKeyboard(reading: 40) && writes.isEmpty,
                     "a sleeping keyboard stays pending and a user's new brightness is retained")
        suite.expect(restoreKeyboard(reading: 0) && writes == [80], "restore writes the original level if still dark")

        let frames = HomeMouseLight.packets()
        suite.expect(frames.count == 2 && frames.allSatisfy { $0.count == 64 }, "mouse direct mode uses 64-byte reports")
        suite.expect(frames[0][0...1] == [0x04, 0xf2] && frames[1][0...3] == [0x81, 0, 0, 0],
                     "mouse packets switch to direct mode and set black")
        let rgb = HomeMouseColor(hex: "#14A0FF")
        suite.expect(rgb?.hex == "#14A0FF" && HomeMouseColor(hex: "blue") == nil, "mouse colors round-trip as RGB hex")
        if let rgb {
            suite.expect(HomeMouseLight.packets(color: rgb)[1][0...3] == [0x81, 0x14, 0xa0, 0xff],
                         "mouse RGB changes only the color bytes of the report")
        }
        suite.expect(!HomeDockLight.isEmptyAndPowered(2, in: "Port 2: 0103 power connect [Keyboard]"),
                     "dock routine leaves an enumerated device alone")
        suite.expect(HomeDockLight.isEmptyAndPowered(2, in: "Port 2: 0100 power"),
                     "dock routine recognizes a powered empty port")
        suite.expect(!HomeDockLight.isEmptyAndPowered(2, in: "Port 2: 0000 off"),
                     "dock routine leaves a previously disabled port alone")
    }

    // Bento: automation — device-gated steps, old routines and the new step types.
    private static func automation(_ suite: TestSuite) {
        let session = HomeWebhook.makeSession()
        defer { session.invalidateAndCancel() }
        let original = URL(string: "https://fixture.invalid/webhook")!
        let response = HTTPURLResponse(url: original, statusCode: 307, httpVersion: nil, headerFields: nil)!
        var redirect = URLRequest(url: URL(string: "https://elsewhere.invalid/webhook")!)
        redirect.httpMethod = "POST"
        redirect.httpBody = Data("fixture body".utf8)
        // An unresumed task lets us exercise the production delegate without a server.
        let task = session.dataTask(with: original)
        let delegate = session.delegate as? URLSessionTaskDelegate
        let refused = OSAllocatedUnfairLock(initialState: false)
        delegate?.urlSession?(session, task: task, willPerformHTTPRedirection: response,
                             newRequest: redirect) { request in refused.withLock { $0 = request == nil } }
        suite.expect(refused.withLock { $0 }, "the webhook session refuses a redirect that would resend the POST body")
        let old = Data(#"""
        [{"id":"6A0E3C3B-2D1F-4B7E-9C55-0F4B1E3A7C11","title":"Lights Out","scheduling":"daily","scheduled":true,
          "date":786000000,"hour":23,"minute":15,
          "steps":[{"id":"0B9F7A5E-8E2C-4D41-A1F6-3B7D9C2E5A01","action":"fireplace","argument":"","count":45},
                   {"id":"1C8E6B4D-7F3A-4E52-B2A7-4C8EAD3F6B02","action":"mouseColor","argument":"#FF0000","count":30},
                   {"id":"2D7F5C3E-6A4B-4F63-C3B8-5D9FBE4A7C03","action":"focus","argument":"Sleep","count":30}]}]
        """#.utf8)
        let decoded = HomeRoutine.decode(old)
        suite.expect(decoded.count == 1 && decoded.first?.steps.map(\.action) == [.fireplace, .mouseColor, .focus]
                     && decoded.first?.steps.first?.count == 45 && decoded.first?.steps[1].argument == "#FF0000"
                     && decoded.first?.steps.allSatisfy({ $0.method == nil && $0.body == nil && $0.contentType == nil }) == true
                     && decoded.first?.minute == 15 && decoded.first?.scheduled == true,
                     "a routine saved before the automation steps still decodes intact")
        let rawValues = ["fireplace", "hueScene", "roomOff", "keyboardLightsOff", "mouseLightOff", "dockLightOff",
                         "restoreLighting", "focus", "keepAwake", "endKeepAwake", "wallpaper", "quitApp",
                         "sleepDisplays", "nightSwitch", "mouseColor"]
        suite.expect(Array(HomeRoutine.Action.allCases.prefix(rawValues.count)).map(\.rawValue) == rawValues,
                     "existing step raw values and their order are kept")
        var hook = HomeRoutine.Step.new(.webhook)
        hook.argument = "https://example.com/hook"
        hook.body = "{}"
        let routine = HomeRoutine(title: "Round trip", steps: [hook, .new(.wait)])
        let encoded = try? JSONEncoder().encode([routine])
        suite.expect(HomeRoutine.decode(encoded).first?.steps == routine.steps,
                     "webhook fields and new actions survive saving")

        let none = HomeDevicePresence(checked: true)
        let offered = HomeRoutine.Action.offered(with: none)
        suite.expect(!offered.contains(.mouseLightOff) && !offered.contains(.mouseColor) && !offered.contains(.dockLightOff)
                     && offered.contains(.keyboardLightsOff) && offered.contains(.webhook) && offered.contains(.wait),
                     "without the accessories, their steps aren't offered; keyboard and automation steps are")
        let all = HomeDevicePresence(checked: true, galaxyKeyboard: true, mouse: true, dockLight: true)
        suite.expect(HomeRoutine.Action.offered(with: all) == HomeRoutine.Action.allCases,
                     "with every accessory present, every step is offered")
        suite.expect(HomeRoutine.Action.mouseColor.isMissingDevice(in: none)
                     && !HomeRoutine.Action.mouseColor.isMissingDevice(in: HomeDevicePresence())
                     && !HomeRoutine.Action.keyboardLightsOff.isMissingDevice(in: none),
                     "a step is flagged missing only after a check that didn't find its device")

        cues(suite)
        let bare = HomeRoutine.lightsOut(for: none, huePaired: false)
        suite.expect(bare.steps.map(\.action) == [.sleepDisplays] && bare.title == "Lights Out",
                     "Lights Out on a Mac with no accessories or Hue only sleeps the displays")
        let laptop = HomeRoutine.lightsOut(for: HomeDevicePresence(checked: true, macKeyboardBacklight: true),
                                           huePaired: true)
        suite.expect(laptop.steps.map(\.action) == [.fireplace, .keyboardLightsOff, .sleepDisplays],
                     "Lights Out keeps the fireplace when Hue is paired and the keyboard step for a backlit Mac")
        let full = HomeRoutine.lightsOut(for: all, huePaired: true)
        suite.expect(full.steps.map(\.action) == HomeRoutine.lightsOut.steps.map(\.action) && full.id != HomeRoutine.lightsOut.id,
                     "with everything present Lights Out matches the original template")

        let post = try? HomeWebhook.request(url: " https://ha.local:8123/api/webhook/abc ", method: "POST",
                                            body: #"{"a":1}"#, contentType: "application/json")
        suite.expect(post?.httpMethod == "POST" && post?.url?.absoluteString == "https://ha.local:8123/api/webhook/abc"
                     && post?.httpBody == Data(#"{"a":1}"#.utf8)
                     && post?.value(forHTTPHeaderField: "Content-Type") == "application/json"
                     && post?.timeoutInterval == HomeWebhook.timeout,
                     "a POST webhook sends its body as-is with its content type")
        let get = try? HomeWebhook.request(url: "http://maker.example/trigger", method: "GET", body: "ignored",
                                           contentType: "text/plain")
        suite.expect(get?.httpMethod == "GET" && get?.httpBody == nil && get?.value(forHTTPHeaderField: "Content-Type") == nil,
                     "a GET webhook sends no body")
        suite.expect((try? HomeWebhook.request(url: "https://x.example", method: nil, body: nil, contentType: nil))?.httpMethod
                     == "POST", "a webhook without a method posts")
        suite.expect((try? HomeWebhook.request(url: "https://example.com/", method: "PATCH", body: "x",
                                               contentType: nil)) == nil,
                     "an unsupported saved method cannot silently send a POST")
        for bad in ["", "ftp://x.example/hook", "file:///etc/hosts", "javascript:alert(1)", "homeassistant.local/hook",
                    "https://", "https://fixture.invalid:65536/hook"] {
            suite.expect((try? HomeWebhook.request(url: bad, method: "POST", body: nil, contentType: nil)) == nil,
                         "webhook rejects \(bad.isEmpty ? "an empty address" : bad)")
        }
        suite.expect((try? HomeWebhook.request(url: "https://x.example", method: "POST", body: nil,
                                               contentType: "text/plain\r\nX-Evil: 1")) == nil,
                     "a content type can't add header lines")
        suite.expect(HomeWebhook.failure(status: 200) == nil && HomeWebhook.failure(status: 204) == nil
                     && HomeWebhook.failure(status: 404) == "The webhook answered HTTP 404."
                     && HomeWebhook.failure(status: 301) != nil, "only a 2xx webhook reply succeeds")

        suite.expect(HomeScript.arguments(for: "echo hi").first == "-c" && HomeScript.arguments(for: "echo hi").last == "echo hi",
                     "a script runs through zsh -c with the command passed untouched")
        suite.expect(HomeScript.failure(status: 0, timedOut: false, output: Data("warning\n".utf8)) == nil
                     && HomeScript.failure(status: 1, timedOut: false, output: Data("\n  boom: no such file \nmore\n".utf8))
                         == "boom: no such file"
                     && HomeScript.failure(status: 3, timedOut: false, output: Data()) == "The script exited with status 3."
                     && HomeScript.failure(status: -1, timedOut: true, output: Data())?.contains("30 seconds") == true,
                     "a failing script reports its first error line")
        let path = HomeScript.environment(from: ["PATH": "/usr/bin:/bin:/usr/local/bin"])["PATH"]
        suite.expect(path == "/opt/homebrew/bin:/usr/bin:/bin:/usr/local/bin",
                     "scripts find Homebrew commands without duplicating PATH entries")
        suite.expect(HomeShortcuts.arguments(for: "--help") == ["run", "--", "--help"],
                     "a shortcut named like an option is passed as a literal name")
        suite.expect(HomeShortcuts.names(fromList: Data("Office Lights\n\nAlpha \nOffice Lights\n".utf8)) == ["Alpha", "Office Lights"],
                     "the Shortcuts list is trimmed, de-duplicated and sorted")
        suite.expect((try? HomeLink.url(from: "home://"))?.scheme == "home"
                     && (try? HomeLink.url(from: "shortcuts://run-shortcut?name=Night"))?.scheme == "shortcuts"
                     && (try? HomeLink.url(from: "example.com")) == nil && (try? HomeLink.url(from: " ")) == nil,
                     "links accept app schemes and require a scheme")
        suite.expect((try? HomeLink.url(from: "https://")) == nil
                     && (try? HomeLink.url(from: "http:fixture.invalid")) == nil
                     && (try? HomeLink.url(from: "https://fixture.invalid:65536/")) == nil
                     && (try? HomeLink.url(from: "https://fixture.invalid:8123/"))?.port == 8123,
                     "web links require a host and a valid port before Open URL can run")
        suite.expect(HomeWait.seconds(0) == 1 && HomeWait.seconds(90) == 90 && HomeWait.seconds(99_999) == 3_600,
                     "waits are clamped to one second through an hour")

        let listing = """
        Current status for hub 2-1.3 [05e3:0608 USB2.0 Hub, USB 2.00, 4 ports, ppps]
          Port 1: 0103 power enable connect [06c4:c411 Bizlink D6000 Controller 206B39824D41]
          Port 2: 0100 power
        Current status for hub 2-1.2 [05e3:0610 GenesysLogic USB2.1 Hub, USB 2.10, 4 ports, ppps]
          Port 1: 0100 power
        Current status for hub 2-2.2 [05e3:0620 GenesysLogic USB3.1 Hub, USB 3.10, 4 ports, ppps]
          Port 1: 02a0 power 5gbps Rx.Detect
        """
        suite.expect(HomeDockLight.hubIdentities(in: listing)["2-1.3"] == "05e3:0608",
                     "uhubctl hub headers parse to location and identity")
        suite.expect(HomeDockLight.matchingCandidates(in: listing) == HomeDockLight.candidates,
                     "the owner's dock matches both light bar hubs")
        let someoneElse = listing.replacingOccurrences(of: "06c4:c411 Bizlink D6000 Controller", with: "046d:c52b Logitech")
        suite.expect(HomeDockLight.matchingCandidates(in: someoneElse).isEmpty,
                     "the same hub chips at the same locations without the dock are left alone")
        let swapped = listing.replacingOccurrences(of: "hub 2-2.2 [05e3:0620", with: "hub 2-2.2 [2109:0817")
        suite.expect(HomeDockLight.matchingCandidates(in: swapped).map(\.hub.location) == ["2-1.3"],
                     "a hub whose USB 3 companion differs is never switched")
        let ports = [HomeDockLight.Ports(hub: "2-1.2", number: 1)]
        var commands: [[String]] = []
        func restore(_ topology: String) -> [HomeDockLight.Ports] {
            commands.removeAll()
            return HomeDockLight.powerOn(ports, tool: "fixture") { _, arguments in
                commands.append(arguments)
                return arguments.isEmpty ? topology : "New status for hub 2-1.2\nPort 1: 0100 power"
            }
        }
        suite.expect(restore(swapped) == ports && commands == [[]],
                     "a swapped dock receives no restore command and the original port stays pending")
        suite.expect(restore(listing).isEmpty && commands.last == ["-l", "2-1.2", "-p", "1", "-a", "on"],
                     "the original dock can be restored when it returns")
        suite.expect(HomeDockLight.toolPath(isExecutable: { $0 == "/usr/local/bin/uhubctl" }) == "/usr/local/bin/uhubctl"
                     && HomeDockLight.toolPath(isExecutable: { _ in false }) == nil,
                     "uhubctl is found under either Homebrew prefix")
    }

    // Bento: cues — Lights Out's defaults, playlist buttons and Alexa.
    private static func cues(_ suite: TestSuite) {
        let bedtime = HomeRoutine.lightsOut(for: HomeDevicePresence(checked: true), huePaired: true)
        suite.expect(bedtime.steps.first?.count == 15 && HomeRoutine.lightsOut.steps.first?.count == 15
                     && HueOperation.windDownBrightness == 5 && HomeRoutine.Step.new(.keepAwake).count == 30,
                     "Lights Out dims to 5% and turns the room off after 15 minutes; other steps keep their defaults")

        let id = "37i9dQZF1DX4WYpdgoIcn6"
        for link in ["https://open.spotify.com/playlist/\(id)?si=abc", " open.spotify.com/intl-de/playlist/\(id) ",
                     "spotify:playlist:\(id)", "spotify:user:someone:playlist:\(id)"] {
            let target = try? HomeMusic.target(from: link)
            suite.expect(target?.app == .spotify && target?.url?.absoluteString == "spotify:playlist:\(id)"
                         && target?.playArguments?.last == "spotify:playlist:\(id)",
                         "\(link) opens and plays the playlist")
        }
        for bad in ["", "  ", "https://open.spotify.com/", "https://open.spotify.com/playlist/short",
                    "spotify:playlist:\(id)\" & quit", "https://spotify.link/abc", "https://"] {
            suite.expect((try? HomeMusic.target(from: bad)) == nil, "“\(bad)” is not something to play")
        }
        let apple = try? HomeMusic.target(from: "https://music.apple.com/us/playlist/chill/pl.123")
        suite.expect(apple?.url?.absoluteString == "music://music.apple.com/us/playlist/chill/pl.123"
                     && apple?.playArguments == nil, "an Apple Music link opens in Music rather than the browser")
        let named = try? HomeMusic.target(from: "Rain \"sounds\"")
        suite.expect(named?.app == .music && named?.url == nil && named?.playArguments?.last == "Rain \"sounds\""
                     && named?.playArguments?.dropLast().contains { $0.contains("sounds") } == false,
                     "a playlist name reaches the script as an argument, never as script text")
        suite.expect((try? HomeMusic.target(from: "https://youtu.be/abc"))?.app == .other,
                     "any other link opens where links open")
        suite.expect(HomeMusic.failure(status: 0, timedOut: false, output: Data(), app: .spotify) == nil
                     && HomeMusic.failure(status: 1, timedOut: false, output: Data("Not authorized (-1743)".utf8),
                                          app: .spotify)?.contains("Automation") == true
                     && HomeMusic.failure(status: 1, timedOut: false, output: Data("(-1728)".utf8), app: .music)
                         == "Music has no playlist with that name.",
                     "a refusal says where to allow it, and a missing playlist says so")

        suite.expect((try? HomeAlexa.phrase(for: " play  rain\nsounds ")) == "Alexa, play rain sounds"
                     && (try? HomeAlexa.phrase(for: "Alexa play jazz")) == "Alexa play jazz"
                     && (try? HomeAlexa.phrase(for: "Hey Alexa, stop")) == "Hey Alexa, stop"
                     && (try? HomeAlexa.phrase(for: "Computer, good night")) == "Computer, good night"
                     && (try? HomeAlexa.phrase(for: "echo sounds of the sea")) == "Alexa, echo sounds of the sea",
                     "the request is addressed to Alexa once, by whichever name the Echo answers to")
        suite.expect((try? HomeAlexa.phrase(for: " ")) == nil
                     && (try? HomeAlexa.phrase(for: "play [[volm 0]] rain"))?.contains("[[") == false,
                     "an empty request is refused and voice commands are taken out")
        suite.expect(HomeAlexa.arguments(phrase: "Alexa, hi", device: 42) == ["-a", "42", "Alexa, hi"]
                     && HomeAlexa.spokenVolume(current: 0.1) == 0.6 && HomeAlexa.spokenVolume(current: 0.9) == 0.9,
                     "Alexa is asked through the chosen speakers, loud enough to hear")

        let button = HomeRoutine.playlist(named: "  Focus ", link: " spotify:playlist:\(id) ", menuBar: true)
        suite.expect(button.title == "Focus" && button.runTitle == "Play Focus" && button.isPlaylist
                     && button.menuBar == true && button.scheduling == .manual && !button.scheduled,
                     "a playlist button only plays when it is clicked")
        for (link, plays) in [("https://music.apple.com/us/playlist/chill/pl.123", true), ("Rain sounds", true),
                              ("shortcuts://run-shortcut?name=Erase", false), ("https://example.com/list", false), ("", false)] {
            suite.expect(HomeRoutine.playlist(named: "x", link: link, menuBar: false).isPlaylist == plays,
                         "“\(link)” \(plays ? "plays at once" : "asks first")")
        }
        suite.expect(!HomeRoutine.lightsOut.isPlaylist && HomeRoutine.lightsOut.menuBar == nil
                     && HomeRoutine.lightsOut.runTitle == "Run Lights Out", "other routines keep Run and stay out of the menu bar")
        let saved = HomeRoutine.decode(try? JSONEncoder().encode([button]))
        suite.expect(saved == [button], "a playlist button survives saving")
    }

    private static func clicker(_ suite: TestSuite) {
        let service = Clicker.shared
        func press(_ key: Int, down: Bool = true) -> Bool {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(key), keyDown: down)!
            return EventTapStandIn.send(event) === event
        }
        suite.expect(service.installEscapeTap() && press(kVK_Return) && press(kVK_Escape, down: false)
                     && service.stops.isEmpty, "the clicker runs on while other keys are used")
        suite.expect(press(kVK_Escape) && service.stops.count == 1, "an Esc key-down stops it, and still reaches its app")
        service.tap?.turnOff()
        suite.expect(service.stops.count == 2 && service.tap?.isEnabled == false,
                     "losing the key that stops it stops it too")
        EventTapStandIn.refuses = true
        suite.expect(!service.installEscapeTap(), "and without that key it does not start")
        EventTapStandIn.reset()
        var configuration = AutoClickerConfiguration()
        suite.expect(!configuration.limitReached(clicks: 0, elapsed: 0), "an explicit start begins below either limit")
        suite.expect(configuration.limitReached(clicks: 50, elapsed: 2), "count limit ends a session")
        suite.expect(configuration.limitReached(clicks: 5, elapsed: 30), "time limit also ends a session")
        configuration.intervalMS = -2
        configuration.countLimit = 0
        configuration.timeLimitSeconds = 0
        configuration.startDelaySeconds = 999
        let safe = configuration.sanitized
        suite.expect(safe.intervalMS == 25 && safe.startDelaySeconds == 30, "invalid click timings are bounded")
        suite.expect(safe.countLimit == 0 && safe.timeLimitSeconds == 30, "a run always has at least one limit")
        suite.expect(!AppFeature.autoClicker.installedByDefault, "Auto Clicker must be explicitly enabled")
    }

    private static func displays(_ suite: TestSuite) {
        let high = DisplayModeChoice(width: 1920, height: 1080, pixelWidth: 3840, pixelHeight: 2160, refreshHz: 60)
        let standard = DisplayModeChoice(width: 1920, height: 1080, pixelWidth: 1920, pixelHeight: 1080, refreshHz: 60)
        suite.expect(high.isHiDPI && !standard.isHiDPI && high != standard, "HiDPI modes remain distinct from standard modes")
        suite.expect(DisplayModeSupport.overlayOpacity(1) == 0, "maximum level clears the software shade")
        suite.expect(DisplayModeSupport.overlayOpacity(0) < 1, "software dimming leaves a visible image to recover from")
        suite.expect(DisplayModeSupport.overlayOpacity(.nan) == 0, "invalid values do not apply an overlay")
        let preset = DisplayPreset(name: "Focus", brightness: 0.42, mode: high)
        let packed = try? JSONEncoder().encode(["display": [preset, preset]])
        suite.expect(DisplayPreset.decode(packed)["display"] == [preset], "a display's presets round-trip with mode and brightness")
        let brightnessOnly = DisplayPreset(name: "Night", brightness: 0.2, mode: nil)
        let encoded = try! JSONEncoder().encode(["display": [preset], "second": [brightnessOnly]])
        var saved = try! JSONSerialization.jsonObject(with: encoded) as! [String: Any]
        let goodRecords = saved["display"] as! [[String: Any]]
        var incomplete = goodRecords[0]
        incomplete["brightness"] = "unreadable"
        saved["display"] = Array(repeating: incomplete, count: 20) + goodRecords
        saved["disconnected"] = "unreadable"
        let mixed = try! JSONSerialization.data(withJSONObject: saved)
        let recovered = DisplayPreset.decode(mixed)
        suite.expect(recovered["display"] == [preset] && recovered["second"] == [brightnessOnly]
                        && recovered["disconnected"]?.isEmpty == true,
                     "Malformed presets and display groups leave valid saved presets available for editing")
    }

    private static func radial(_ suite: TestSuite) {
        var specific = RadialMenuProfile(name: "Finder")
        specific.applicationID = "com.apple.finder"
        specific.swipe = .down
        specific.runsFirstAction = true
        specific.mouseButton = RadialMenuMouseTrigger.button(3).rawValue
        let universal = RadialMenuProfile(name: "All apps")
        suite.expect(RadialMenuSupport.matchingProfile(in: [universal, specific], activeApp: "com.apple.finder") == specific,
                     "active app uses its own profile even when the fallback is first")
        suite.expect(RadialMenuSupport.matchingProfile(in: [specific], activeApp: "com.apple.mail") == nil,
                     "unmatched app-specific trigger falls through")
        let stored = RadialMenuSupport.encodeProfiles([specific, universal])
        let decoded = RadialMenuSupport.decodeProfiles(stored)
        suite.expect(decoded.first == specific, "app scope and swipe survive a radial profile backup")
        suite.expect(RadialMenuSupport.claimedMouseButtons(stored, activeApp: { "com.apple.mail" }).isEmpty,
                     "unmatched scoped mouse button is available to other tools")
        suite.expect(RadialMenuSupport.claimedMouseButtons(stored, activeApp: { "com.apple.finder" }) == [3],
                     "matching app claims the scoped mouse button")
        suite.expect(RadialMenuSupport.isValidPayload(.init(kind: .appleScript, payload: "return 42")),
                     "AppleScript runs as a radial action")
        suite.expect(!RadialMenuSupport.isValidPayload(.init(kind: .appleScript, payload: "")),
                     "empty AppleScript cannot be saved")

        var sequence = specific
        sequence.triggerBehavior = .sequence
        suite.expect(RadialMenuSupport.decodeProfiles(RadialMenuSupport.encodeProfiles([sequence])).first?.triggerBehavior == .sequence,
                     "profiles persist the direct action sequence choice")
        suite.expect(RadialMenuSupport.delaySeconds("0.5") == 0.5 && RadialMenuSupport.delaySeconds("NaN") == nil
                     && RadialMenuSupport.delaySeconds("31") == nil, "delay actions use bounded finite seconds")

        var three = RadialSwipeRecognizer(fingerCounts: [3, 4])
        _ = three.consume(device: 1, count: 3, geometry: ((0.5, 0.5), 0.08), at: 0)
        _ = three.consume(device: 1, count: 3, geometry: ((0.7, 0.5), 0.08), at: 0.2)
        _ = three.consume(device: 1, count: 2, geometry: ((0.3, 0.5), 0.06), at: 0.3)
        suite.expect(three.consume(device: 1, count: 0, geometry: nil, at: 0.35) == .threeRight,
                     "a three-finger swipe uses movement before fingers start lifting")
        _ = three.consume(device: 1, count: 3, geometry: ((0.5, 0.5), 0.08), at: 1)
        _ = three.consume(device: 1, count: 4, geometry: ((0.5, 0.5), 0.1), at: 1.1)
        _ = three.consume(device: 1, count: 4, geometry: ((0.7, 0.5), 0.1), at: 1.35)
        suite.expect(three.consume(device: 1, count: 0, geometry: nil, at: 1.4) == .right,
                     "a fourth finger landing early promotes it to a four-finger swipe")
        _ = three.consume(device: 1, count: 3, geometry: ((0.5, 0.5), 0.08), at: 2)
        _ = three.consume(device: 1, count: 3, geometry: ((0.7, 0.5), 0.08), at: 2.2)
        three.pointerPressed()
        suite.expect(three.consume(device: 1, count: 0, geometry: nil, at: 2.3) == nil,
                     "a pointer click cancels the swipe")

        var gesture = RadialSwipeRecognizer()
        _ = gesture.consume(device: 1, count: 4, geometry: ((0.5, 0.5), 0.08), at: 0)
        _ = gesture.consume(device: 1, count: 4, geometry: ((0.5, 0.28), 0.08), at: 0.2)
        suite.expect(gesture.consume(device: 2, count: 0, geometry: nil, at: 0.3) == nil,
                     "another trackpad cannot end an active swipe")
        suite.expect(gesture.consume(device: 1, count: 0, geometry: nil, at: 0.35) == .down,
                     "fingers lifting fires a deliberate downward gesture once")
        suite.expect(gesture.consume(device: 1, count: 0, geometry: nil, at: 0.4) == nil, "a swipe does not repeat")
        _ = gesture.consume(device: 1, count: 4, geometry: ((0.5, 0.5), 0.08), at: 1)
        _ = gesture.consume(device: 1, count: 4, geometry: ((0.28, 0.5), 0.25), at: 1.2)
        suite.expect(gesture.consume(device: 1, count: 0, geometry: nil, at: 1.3) == nil, "a pinch is not a swipe")
    }
}
