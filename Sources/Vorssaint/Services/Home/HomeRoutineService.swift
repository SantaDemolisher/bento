// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import IOKit.pwr_mgt

@MainActor
final class HomeRoutineService: ObservableObject {
    private(set) static var existing: HomeRoutineService?

    static let shared: HomeRoutineService = {
        let service = HomeRoutineService()
        existing = service
        return service
    }()

    @Published private(set) var routines: [HomeRoutine] = []
    @Published private(set) var nextRun: Date?
    @Published private(set) var runningID: UUID?
    @Published private(set) var status: String?
    @Published private(set) var snapshot: HueSnapshot?
    @Published private(set) var hueHost: String?
    @Published private(set) var hueStatus: String? {
        didSet { if hueStatus == nil { hueNeedsPairing = false } }
    }
    /// The last Hue failure was the bridge refusing the app key; the panel
    /// and Settings offer "Pair Again…" (link-button pairing) for it.
    @Published private(set) var hueNeedsPairing = false
    /// Set by the panel's "Pair Again…": Settings opens its pairing dialog.
    @Published var hueRepairRequested = false
    @Published private(set) var connecting = false
    @Published private(set) var lightingHeld = false
    // Bento: automation
    /// The supported accessories found by the last check; see `refreshDevices`.
    @Published private(set) var devices = HomeDevicePresence()
    /// The user's Shortcuts, for the Run a Shortcut picker.
    @Published private(set) var shortcutNames: [String] = []
    private var devicesCheckedAt: ContinuousClock.Instant?
    private var deviceCheck: Task<HomeDevicePresence, Never>?
    private var shortcutsLoad: Task<Void, Never>?

    private var bridge: HueBridge?
    private var shuttingDown = false
    private var timer: Timer?
    private var clockObservers: [NSObjectProtocol] = []
    private var wakeObserver: NSObjectProtocol?
    private var bounceTask: Task<Void, Never>?
    private var routineTask: Task<Void, Never>?
    private var mouse: HomeMouseLight?
    private var nightAssertion = IOPMAssertionID(0)
    private var galaxyLevel: UInt8?
    private var keyboardLevel: Float?
    private var dockPorts: [HomeDockLight.Ports] = []
    private var restoreGeneration = 0
    private var restoreAfterRoutine = false
    private var pendingScheduled: [UUID: Date] = [:]
    private var hardwareTask: Task<Void, Never>?
    private let defaults = UserDefaults.standard

    var canImportLightsOut: Bool {
        FileManager.default.isReadableFile(atPath: HueCredentialStore.legacyURL.path)
    }

    private init() {}

    func syncWithPreferences() {
        guard AppFeature.homeRoutines.isAvailable else {
            timer?.invalidate()
            timer = nil
            nextRun = nil
            removeClockObservers()
            pendingScheduled.removeAll()
            routineTask?.cancel()
            bounceTask?.cancel()
            bridge = nil
            snapshot = nil
            if lightingHeld { restoreLighting() }
            return
        }
        routines = HomeRoutine.decode(defaults.data(forKey: DefaultsKey.homeRoutines))
        hueHost = defaults.string(forKey: DefaultsKey.homeHueHost)
        if hueHost == nil, !defaults.bool(forKey: DefaultsKey.homeLightsOutImported), canImportLightsOut {
            _ = storeLegacyPairing()
        }
        reschedule()
    }

    func save(_ routine: HomeRoutine) {
        var updated = routines
        if let index = updated.firstIndex(where: { $0.id == routine.id }) {
            updated[index] = routine
        } else {
            updated.append(routine)
        }
        save(updated)
    }

    func delete(_ id: UUID) {
        save(routines.filter { $0.id != id })
    }

    private func save(_ updated: [HomeRoutine]) {
        guard let encoded = try? JSONEncoder().encode(updated) else { return }
        routines = HomeRoutine.decode(encoded)
        defaults.set(encoded, forKey: DefaultsKey.homeRoutines)
        reschedule()
    }

    private func reschedule(after now: Date = Date()) {
        timer?.invalidate()
        timer = nil
        nextRun = nil
        guard AppFeature.homeRoutines.isAvailable, !shuttingDown,
              let fire = routines.compactMap({ $0.nextRun(after: now) }).min() else {
            removeClockObservers()
            return
        }
        nextRun = fire
        let timer = Timer(fire: fire, interval: 0, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.fireScheduled(at: fire) }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        if clockObservers.isEmpty {
            for name in [Notification.Name.NSSystemClockDidChange, .NSSystemTimeZoneDidChange] {
                let observer = NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    Task { @MainActor in self?.reschedule() }
                }
                clockObservers.append(observer)
            }
        }
    }

    private func removeClockObservers() {
        for observer in clockObservers { NotificationCenter.default.removeObserver(observer) }
        clockObservers.removeAll()
    }

    private func fireScheduled(at fire: Date) {
        guard nextRun == fire else { return }
        let now = Date()
        let due = routines.filter { $0.nextRun(after: fire.addingTimeInterval(-1)) == fire }
        for routine in due { pendingScheduled[routine.id] = fire }
        reschedule(after: max(now, fire))
        runPendingSchedules()
    }

    private func runPendingSchedules() {
        guard AppFeature.homeRoutines.isAvailable, !shuttingDown, routineTask == nil, hardwareTask == nil,
              !connecting, !pendingScheduled.isEmpty else { return }
        let now = Date()
        let pending = pendingScheduled
        pendingScheduled.removeAll()
        let due = routines.compactMap { routine -> (HomeRoutine, Date)? in
            guard let fire = pending[routine.id],
                  routine.nextRun(after: fire.addingTimeInterval(-1)) == fire else { return nil }
            return (routine, fire)
        }
        let once = Set(due.filter { $0.0.scheduling == .once }.map { $0.0.id })
        if !once.isEmpty {
            save(routines.map { routine in
                var routine = routine
                if once.contains(routine.id) { routine.scheduled = false }
                return routine
            })
        }
        // A Mac waking up later skips missed actions.
        run(due.filter { HomeRoutine.isTimely($0.1, now: now) }.sorted { $0.1 < $1.1 }.map { $0.0 })
    }

    func run(_ routine: HomeRoutine) { run([routine]) }

    private func run(_ items: [HomeRoutine]) {
        guard AppFeature.homeRoutines.isAvailable, !shuttingDown, !items.isEmpty else { return }
        guard routineTask == nil, hardwareTask == nil, !connecting else {
            status = "Bento is already running a routine or a lighting operation."
            return
        }
        routineTask = Task { [weak self] in
            guard let self else { return }
            defer {
                self.runningID = nil
                self.routineTask = nil
                if self.restoreAfterRoutine {
                    self.restoreAfterRoutine = false
                    self.restoreLighting()
                }
                self.runPendingSchedules()
            }
            self.bounceTask?.cancel()
            await self.bounceTask?.value
            let hadLighting = self.lightingHeld
            var failures: [String] = []
            for routine in items {
                self.runningID = routine.id
                for step in routine.steps {
                    guard !Task.isCancelled, AppFeature.homeRoutines.isAvailable else {
                        if !hadLighting, self.lightingHeld { await self.restoreDevices() }
                        self.status = "Routine canceled."
                        return
                    }
                    do {
                        try await self.perform(step)
                    } catch {
                        failures.append("\(step.action.title) · \(error.localizedDescription)")
                        if (error as? HueError)?.needsPairing == true { self.hueNeedsPairing = true }
                    }
                }
            }
            if Task.isCancelled {
                if !hadLighting, self.lightingHeld { await self.restoreDevices() }
                self.status = "Routine canceled."
            } else {
                self.status = failures.isEmpty
                    ? "\(items.count == 1 ? items[0].title : "Scheduled routines") completed."
                    : failures.joined(separator: "\n")
            }
        }
    }

    func cancel() { routineTask?.cancel() }

    func importLightsOut() async {
        if storeLegacyPairing() { await refreshLights() }
    }

    @discardableResult
    private func storeLegacyPairing() -> Bool {
        guard hueHost == nil, !connecting, routineTask == nil else { return false }
        do {
            let legacy = try HueCredentialStore.legacySettings()
            guard let pairing = legacy.pairing else { throw HueError.invalidRequest }
            try HueCredentialStore.save(pairing)
            defaults.set(legacy.scene, forKey: DefaultsKey.homeFireplaceScene)
            defaults.set(true, forKey: DefaultsKey.homeLightsOutImported)
            hueHost = pairing.host
            hueStatus = nil
            return true
        } catch {
            hueStatus = error is HueError
                ? error.localizedDescription : "Bento couldn't read the Lights Out pairing file."
            return false
        }
    }

    func connect(host: String, key: String) async -> Bool {
        guard let pairing = HuePairing(host: host, key: key) else {
            hueStatus = HueError.invalidRequest.localizedDescription
            return false
        }
        return await connect(pairing)
    }

    func pairNewBridge(host: String, before deadline: ContinuousClock.Instant,
                       onPaired: () -> Void) async -> Bool {
        guard AppFeature.homeRoutines.isAvailable, !shuttingDown, !connecting, routineTask == nil else { return false }
        connecting = true
        defer {
            connecting = false
            runPendingSchedules()
        }
        do {
            guard let pairing = try await HueBridge.requestAppKey(host: host, before: deadline),
                  AppFeature.homeRoutines.isAvailable, !shuttingDown, !Task.isCancelled,
                  .now < deadline else { return false }
            try install(HueBridge(pairing: pairing))
            onPaired()
            return true
        } catch {
            if !Task.isCancelled, !(error is CancellationError) { reportHue(error) }
            return false
        }
    }

    private func connect(_ pairing: HuePairing) async -> Bool {
        guard AppFeature.homeRoutines.isAvailable, !shuttingDown, !connecting, routineTask == nil else { return false }
        connecting = true
        defer {
            connecting = false
            runPendingSchedules()
        }
        do {
            let candidate = HueBridge(pairing: pairing)
            let loaded = try await candidate.snapshot()
            guard AppFeature.homeRoutines.isAvailable, !shuttingDown, !Task.isCancelled else { return false }
            try install(candidate)
            snapshot = loaded
            return true
        } catch {
            reportHue(error)
            return false
        }
    }

    private func install(_ candidate: HueBridge) throws {
        let pairing = candidate.verifiedPairing
        try HueCredentialStore.save(pairing)
        if hueHost != pairing.host { defaults.removeObject(forKey: DefaultsKey.homeFireplaceScene) }
        bridge = candidate
        snapshot = nil
        hueHost = pairing.host
        hueStatus = nil
    }

    func refreshLights() async {
        guard hueHost != nil, !shuttingDown, !connecting, routineTask == nil, AppFeature.homeRoutines.isAvailable else { return }
        connecting = true
        defer {
            connecting = false
            runPendingSchedules()
        }
        do {
            let bridge = try hueBridge()
            let loaded = try await bridge.snapshot()
            guard AppFeature.homeRoutines.isAvailable, !shuttingDown else { return }
            persistPin(from: bridge)
            snapshot = loaded
            hueStatus = nil
        } catch {
            reportHue(error)
        }
    }

    func disconnect() {
        guard !connecting, runningID == nil else { return }
        do {
            try HueCredentialStore.disconnect()
            defaults.removeObject(forKey: DefaultsKey.homeFireplaceScene)
            bridge = nil
            snapshot = nil
            hueHost = nil
            hueStatus = nil
        } catch {
            reportHue(error)
        }
    }

    func changeLight(_ operation: HueOperation) async {
        guard AppFeature.homeRoutines.isAvailable, !shuttingDown, !connecting, routineTask == nil else { return }
        connecting = true
        defer {
            connecting = false
            runPendingSchedules()
        }
        do {
            let bridge = try hueBridge()
            let _ = try await verifiedSnapshot(from: bridge)
            try Task.checkCancellation()
            try await bridge.send(operation)
            let loaded = try await bridge.snapshot()
            guard AppFeature.homeRoutines.isAvailable, !shuttingDown else { return }
            snapshot = loaded
            hueStatus = nil
        } catch {
            reportHue(error)
        }
    }

    private func verifiedSnapshot(from bridge: HueBridge) async throws -> HueSnapshot {
        let snapshot = try await bridge.snapshot()
        try Task.checkCancellation()
        guard AppFeature.homeRoutines.isAvailable else { throw CancellationError() }
        persistPin(from: bridge)
        return snapshot
    }

    private func reportHue(_ error: Error) {
        hueStatus = error.localizedDescription
        hueNeedsPairing = (error as? HueError)?.needsPairing == true
    }

    private func persistPin(from bridge: HueBridge) {
        let paired = bridge.verifiedPairing
        if let fingerprint = paired.fingerprint, paired.host == hueHost {
            defaults.set(fingerprint, forKey: DefaultsKey.homeHueFingerprint)
        }
    }

    private func hueBridge() throws -> HueBridge {
        if let bridge { return bridge }
        guard let pairing = try HueCredentialStore.load() else { throw HueError.disconnected }
        let bridge = HueBridge(pairing: pairing)
        self.bridge = bridge
        return bridge
    }

    // Bento: automation
    /// Looks for the supported accessories off the main thread. A check
    /// already running is shared; a result newer than `maxAge` is reused.
    @discardableResult
    func refreshDevices(maxAge: Duration = .zero) async -> HomeDevicePresence {
        if let devicesCheckedAt, ContinuousClock.now - devicesCheckedAt < maxAge { return devices }
        if let deviceCheck { return await deviceCheck.value }
        let backlight = BrightnessService.keyboardLightIsSupported
        let check = Task.detached(priority: .utility) {
            HomeDevicePresence(checked: true,
                               galaxyKeyboard: HomeGalaxyKeyboard.isConnected(),
                               mouse: HomeMouseLight.isConnected(),
                               dockLight: HomeDockLight.isConnected(),
                               macKeyboardBacklight: backlight)
        }
        deviceCheck = check
        let found = await check.value
        deviceCheck = nil
        devicesCheckedAt = .now
        if devices != found { devices = found }
        return found
    }

    /// Lists the user's Shortcuts for the editor's picker.
    func refreshShortcuts() {
        guard shortcutsLoad == nil else { return }
        shortcutsLoad = Task { [weak self] in
            let result = await Task.detached(priority: .utility) {
                BoundedProcessRunner.run("/usr/bin/shortcuts", ["list"], timeout: 10, maxOutputBytes: 262_144)
            }.value
            guard let self else { return }
            self.shortcutsLoad = nil
            guard result.status == 0, !result.timedOut else { return }
            let names = HomeShortcuts.names(fromList: result.output)
            if names != self.shortcutNames { self.shortcutNames = names }
        }
    }

    private func perform(_ step: HomeRoutine.Step) async throws {
        switch step.action {
        case .fireplace:
            let bridge = try hueBridge()
            let snapshot = try await verifiedSnapshot(from: bridge)
            guard let scene = snapshot.fireplace(preferred: defaults.string(forKey: DefaultsKey.homeFireplaceScene)),
                  let group = snapshot.rooms.first(where: { $0.id == scene.group?.rid })?.id_v1
            else { throw HomeStepError("Set up a Fireplace scene in Hue first.") }
            try Task.checkCancellation()
            try await bridge.send(.scene(id: scene.id, dynamic: scene.auto_dynamic == true, brightness: 20))
            try Task.checkCancellation()
            try await bridge.scheduleOff(group: group, minutes: min(max(step.count, 1), 1439))
        case .hueScene:
            let bridge = try hueBridge()
            let snapshot = try await verifiedSnapshot(from: bridge)
            guard let scene = snapshot.scenes.first(where: { $0.id == step.argument }) else {
                throw HomeStepError("Choose an available Hue scene.")
            }
            try Task.checkCancellation()
            try await bridge.send(.scene(id: scene.id, dynamic: scene.auto_dynamic == true, brightness: nil))
        case .roomOff:
            let bridge = try hueBridge()
            let snapshot = try await verifiedSnapshot(from: bridge)
            guard let room = snapshot.rooms.first(where: { $0.id == step.argument }),
                  let light = snapshot.light(for: room) else { throw HomeStepError("Choose an available Hue room.") }
            try Task.checkCancellation()
            try await bridge.send(.room(id: light.id, on: false))
        case .keyboardLightsOff:
            let mac = BrightnessService.shared.temporarilyTurnOffKeyboardLight()
            if let mac { keyboardLevel = keyboardLevel ?? mac }
            let previous = await Task.detached(priority: .utility) { () -> (Bool, UInt8?) in
                guard let level = HomeGalaxyKeyboard.brightness() else { return (false, nil) }
                return (level == 0 || HomeGalaxyKeyboard.setBrightness(0), level > 0 ? level : nil)
            }.value
            if previous.0, let level = previous.1 { galaxyLevel = galaxyLevel ?? level }
            watchForWake()
            guard mac != nil || previous.0 else { throw HomeStepError("No supported keyboard lighting was reachable.") }
        case .mouseLightOff:
            try await holdMouseLight(.black)
        case .mouseColor:
            guard let color = HomeMouseColor(hex: step.argument) else { throw HomeStepError("Choose a mouse color.") }
            try await holdMouseLight(color)
        case .dockLightOff:
            let switched = await Task.detached(priority: .utility) { HomeDockLight.powerOffEmpty() }.value
            dockPorts.append(contentsOf: switched.filter { !dockPorts.contains($0) })
            watchForWake()
            guard !switched.isEmpty else { throw HomeStepError("The supported dock light ports were unavailable.") }
        case .restoreLighting:
            await restoreDevices()
        case .focus:
            guard !step.argument.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw HomeStepError("Enter the name of a Shortcuts shortcut that sets your Focus.")
            }
            // Before it runs, so a Focus session ending meanwhile leaves this Focus alone.
            FocusService.focusSetElsewhere()
            try await Self.runProcess("/usr/bin/shortcuts", arguments: ["run", step.argument])
        case .keepAwake:
            guard AppFeature.keepAwake.isAvailable else { throw HomeStepError("Install Keep Awake in Features.") }
            KeepAwakeManager.shared.activateForRoutine(minutes: min(max(step.count, 0), 720))
        case .endKeepAwake:
            guard AppFeature.keepAwake.isAvailable else { throw HomeStepError("Install Keep Awake in Features.") }
            KeepAwakeManager.shared.deactivate(reason: .manual)
        case .wallpaper:
            let url = URL(fileURLWithPath: step.argument)
            guard !step.argument.isEmpty, FileManager.default.isReadableFile(atPath: url.path) else {
                throw HomeStepError("Choose a readable wallpaper image.")
            }
            for screen in NSScreen.screens {
                try NSWorkspace.shared.setDesktopImageURL(url, for: screen, options: [
                    .imageScaling: NSImageScaling.scaleProportionallyUpOrDown.rawValue, .allowClipping: true
                ])
            }
        case .quitApp:
            guard step.argument != Bundle.main.bundleIdentifier, !step.argument.isEmpty else {
                throw HomeStepError("Choose another app to quit.")
            }
            for app in NSRunningApplication.runningApplications(withBundleIdentifier: step.argument) {
                guard app.terminate() else { throw HomeStepError("The app refused the quit request.") }
            }
        case .sleepDisplays:
            try await Self.runProcess("/usr/bin/pmset", arguments: ["displaysleepnow"])
        case .nightSwitch:
            try await runNightSwitch()
        case .shortcut:
            let name = step.argument.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { throw HomeStepError("Choose a shortcut to run.") }
            let result = try await Self.runBounded("/usr/bin/shortcuts", arguments: ["run", name],
                                                   timeout: HomeShortcuts.timeout, maxOutputBytes: 4_096)
            if result.timedOut {
                throw HomeStepError("The shortcut didn't finish within \(Int(HomeShortcuts.timeout)) seconds.")
            }
            guard result.status == 0 else {
                throw HomeStepError(HomeScript.firstLine(of: result.output) ?? "The shortcut didn't complete.")
            }
        case .webhook:
            let request = try HomeWebhook.request(url: step.argument, method: step.method, body: step.body,
                                                  contentType: step.contentType)
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = HomeWebhook.timeout
            configuration.timeoutIntervalForResource = HomeWebhook.timeout
            let session = URLSession(configuration: configuration)
            defer { session.finishTasksAndInvalidate() }
            let response: URLResponse
            do {
                (_, response) = try await session.data(for: request)
            } catch let error as URLError where error.code == .cancelled {
                throw CancellationError()
            } catch let error as URLError {
                throw HomeStepError(error.code == .timedOut ? "The webhook didn't answer in time."
                                    : error.localizedDescription)
            }
            guard let http = response as? HTTPURLResponse else {
                throw HomeStepError("The webhook didn't send an HTTP reply.")
            }
            if let failure = HomeWebhook.failure(status: http.statusCode) { throw HomeStepError(failure) }
        case .script:
            let command = step.argument.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !command.isEmpty else { throw HomeStepError("Enter a command to run.") }
            let result = try await Self.runBounded(HomeScript.shell, arguments: HomeScript.arguments(for: command),
                                                   timeout: HomeScript.timeout, maxOutputBytes: 4_096,
                                                   environment: HomeScript.environment(from: ProcessInfo.processInfo.environment))
            if let failure = HomeScript.failure(status: result.status, timedOut: result.timedOut,
                                                output: result.output) {
                throw HomeStepError(failure)
            }
        case .openURL:
            let url = try HomeLink.url(from: step.argument)
            guard NSWorkspace.shared.open(url) else { throw HomeStepError("No app could open this link.") }
        case .wait:
            try await Task.sleep(for: .seconds(HomeWait.seconds(step.count)))
        }
    }

    private func holdMouseLight(_ color: HomeMouseColor) async throws {
        let mouse = mouse ?? HomeMouseLight()
        guard await mouse.start(color: color) else {
            throw HomeStepError("HyperX Pulsefire Haste lighting was unavailable. Check Input Monitoring and the mouse connection.")
        }
        self.mouse = mouse
        watchForWake()
    }

    private func runNightSwitch() async throws {
        let externalConnected = NSScreen.screens.contains { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            else { return false }
            return CGDisplayIsBuiltin(number.uint32Value) == 0
        }
        guard externalConnected else {
            throw HomeStepError("Skipped because no external display was connected.")
        }
        guard nightAssertion == 0 else { return }
        let assertion = IOPMAssertionCreateWithName("PreventUserIdleSystemSleep" as CFString,
                                                    IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                    "Bento Night Switch" as CFString, &nightAssertion)
        guard assertion == kIOReturnSuccess else {
            nightAssertion = 0
            throw HomeStepError("Bento could not keep the Mac awake.")
        }
        watchForWake()
        var mouseFailure: Error?
        do { try await holdMouseLight(.black) }
        catch { mouseFailure = error }

        do {
            try Task.checkCancellation()
            try await Self.runProcess("/usr/bin/pmset", arguments: ["displaysleepnow"])
        } catch {
            await restoreDevices()
            throw error
        }
        if let mouseFailure { throw mouseFailure }
    }

    private func watchForWake() {
        lightingHeld = nightAssertion != 0 || mouse != nil || galaxyLevel != nil || keyboardLevel != nil || !dockPorts.isEmpty
        guard lightingHeld, !shuttingDown, wakeObserver == nil else { return }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.restoreLighting() }
        }
    }

    func restoreLighting() {
        guard !shuttingDown, hardwareTask == nil, lightingHeld else { return }
        if routineTask != nil {
            restoreAfterRoutine = true
            return
        }
        hardwareTask = Task { [weak self] in
            await self?.restoreDevices()
            self?.hardwareTask = nil
            self?.runPendingSchedules()
        }
    }

    private func restoreDevices() async {
        restoreGeneration += 1
        let generation = restoreGeneration
        bounceTask?.cancel()
        await bounceTask?.value
        stopWatchingWake()
        if nightAssertion != 0 {
            IOPMAssertionRelease(nightAssertion)
            nightAssertion = 0
        }
        await mouse?.stop()
        mouse = nil
        if let keyboardLevel {
            if BrightnessService.shared.restoreTemporaryKeyboardLight(keyboardLevel) {
                self.keyboardLevel = nil
            }
        }
        let ports = dockPorts
        if !ports.isEmpty {
            let failed = await Task.detached(priority: .utility) { HomeDockLight.powerOn(ports) }.value
            dockPorts = failed
        }
        watchForWake()
        guard let galaxyLevel else { return }
        let restored = await Task.detached(priority: .utility) {
            HomeGalaxyKeyboard.setBrightness(galaxyLevel)
        }.value
        guard restoreGeneration == generation else { return }
        if restored {
            self.galaxyLevel = nil
            stopWatchingWake()
            watchForWake()
            return
        }
        guard !shuttingDown else { return }
        // The wireless keyboard may still be sleeping after the screens return.
        bounceTask = Task { [weak self] in
            for _ in 0..<200 {
                guard !Task.isCancelled, self?.restoreGeneration == generation else { return }
                let restored = await Task.detached(priority: .utility) {
                    HomeGalaxyKeyboard.setBrightness(galaxyLevel)
                }.value
                guard let self, self.restoreGeneration == generation else { return }
                if restored {
                    self.galaxyLevel = nil
                    self.stopWatchingWake()
                    self.watchForWake()
                    return
                }
                try? await Task.sleep(for: .seconds(3))
            }
            self?.status = "Wake the Galaxy keyboard and try Restore Lighting again."
        }
    }

    private func stopWatchingWake() {
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        wakeObserver = nil
    }

    var needsTerminationWork: Bool {
        !shuttingDown && (routineTask != nil || hardwareTask != nil || lightingHeld)
    }

    func shutDown() async {
        shuttingDown = true
        timer?.invalidate()
        removeClockObservers()
        pendingScheduled.removeAll()
        stopWatchingWake()
        routineTask?.cancel()
        bounceTask?.cancel()
        await routineTask?.value
        await hardwareTask?.value
        bounceTask?.cancel()
        await bounceTask?.value

        await restoreDevices()
        stopWatchingWake()
    }

    private static func runProcess(_ executable: String, arguments: [String]) async throws {
        let result = try await runBounded(executable, arguments: arguments, timeout: 20, maxOutputBytes: 0)
        guard result.status == 0, !result.timedOut else { throw HomeStepError("The system command didn't complete.") }
    }

    /// Runs a child that a canceled routine stops; throws only on cancellation.
    private static func runBounded(_ executable: String, arguments: [String], timeout: TimeInterval,
                                   maxOutputBytes: Int,
                                   environment: [String: String]? = nil) async throws -> BoundedProcessRunner.Result {
        let cancellation = BoundedProcessCancellation()
        let result = await withTaskCancellationHandler {
            await Task.detached(priority: .utility) {
                BoundedProcessRunner.run(executable, arguments, timeout: timeout, maxOutputBytes: maxOutputBytes,
                                         environment: environment, cancellation: cancellation)
            }.value
        } onCancel: {
            cancellation.cancel()
        }
        try Task.checkCancellation()
        return result
    }
}

private struct HomeStepError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
