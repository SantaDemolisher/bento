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

    @Published private(set) var routines: [HomeRoutine] = [] {
        didSet { if oldValue != routines { HomeRoutineMenuBar.shared.sync(routines) } } // Bento: cues
    }
    @Published private(set) var nextRun: Date?
    @Published private(set) var runningID: UUID?
    @Published private(set) var status: HomeRoutineStatus?
    @Published private(set) var snapshot: HueSnapshot?
    @Published private(set) var hueHost: String?
    @Published private(set) var hueStatus: String? {
        didSet { if hueStatus == nil { hueNeedsPairing = false } }
    }
    /// The current Hue setup needs link-button pairing before it can be used.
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
    private var mouseColor: HomeMouseColor?
    private struct LightingHold {
        var mouse: HomeMouseColor?
        var night = false
        var keyboard = false
        var galaxy = false
        var ports: [HomeDockLight.Ports] = []
    }
    private var heldDevices: LightingHold {
        LightingHold(mouse: mouseColor, night: nightAssertion != 0, keyboard: keyboardLevel != nil,
                     galaxy: galaxyLevel != nil, ports: dockPorts)
    }
    private var nightAssertion = IOPMAssertionID(0)
    private var galaxyLevel: UInt8?
    private var keyboardLevel: Float?
    private var dockPorts: [HomeDockLight.Ports] = []
    /// Bento: cues — the ones among them that only a light test cut.
    private var testedPorts: [HomeDockLight.Ports] = []
    private var restoreGeneration = 0
    private var restoreAfterRoutine = false
    private var canRestoreDuringStep = false
    private var pendingScheduled: [UUID: HomeRoutine.PendingRun] = [:]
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
            HomeRoutineMenuBar.shared.sync([]) // Bento: cues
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
        HomeRoutineMenuBar.shared.sync(routines) // Bento: cues — back after the feature was off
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

    // Bento: cues
    func setMenuBar(_ shown: Bool, for id: UUID) {
        guard var routine = routines.first(where: { $0.id == id }) else { return }
        routine.menuBar = shown ? true : nil
        save(routine)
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
        // Saving a routine or handling a clock notification can reach the
        // main actor ahead of an already-due timer's callback.
        if let fire = nextRun, fire <= now, AppFeature.homeRoutines.isAvailable, !shuttingDown {
            fireScheduled(at: fire)
            return
        }
        timer?.invalidate()
        timer = nil
        nextRun = nil
        guard AppFeature.homeRoutines.isAvailable, !shuttingDown else {
            removeClockObservers()
            return
        }
        // Without an active timer, only one-shots have a specific missed
        // deadline. Repeating schedules start at their next occurrence.
        let overdue = routines.filter {
            $0.scheduling == .once && $0.scheduled && !$0.steps.isEmpty
                && $0.date <= now && pendingScheduled[$0.id] == nil
        }
        if !overdue.isEmpty {
            deliverSchedules(overdue.map { ($0, $0.date) }, now: now)
            return
        }
        guard let fire = routines.compactMap({ $0.nextRun(after: now) }).min() else {
            removeClockObservers()
            return
        }
        scheduleTimer(at: fire)
    }

    private func scheduleTimer(at fire: Date) {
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
        nextRun = nil
        let now = Date()
        let due = routines.compactMap { routine in
            routine.dueRun(from: fire, through: now).map { (routine, $0) }
        }
        deliverSchedules(due, now: now)
    }

    private func deliverSchedules(_ due: [(HomeRoutine, Date)], now: Date) {
        var expired = Set<UUID>()
        for (routine, deadline) in due {
            if HomeRoutine.isTimely(deadline, now: now) {
                pendingScheduled[routine.id] = .init(deadline: deadline, receivedAtUptime: ProcessInfo.processInfo.systemUptime)
            } else if routine.scheduling == .once {
                expired.insert(routine.id)
            }
        }
        if expired.isEmpty {
            reschedule(after: now)
        } else {
            save(routines.map { item in
                var item = item
                if expired.contains(item.id) { item.scheduled = false }
                return item
            })
        }
        runPendingSchedules()
    }

    private func runPendingSchedules(now: Date = Date()) {
        guard AppFeature.homeRoutines.isAvailable, !shuttingDown, routineTask == nil, hardwareTask == nil,
              !connecting, !pendingScheduled.isEmpty else { return }
        let due = routines.compactMap { routine -> (HomeRoutine, HomeRoutine.PendingRun)? in
            guard let pending = pendingScheduled[routine.id],
                  routine.nextRun(after: pending.deadline.addingTimeInterval(-1)) == pending.deadline else { return nil }
            return (routine, pending)
        }.sorted { $0.1.deadline < $1.1.deadline }
        let uptime = ProcessInfo.processInfo.systemUptime
        var consumed = Set<UUID>()
        var needsReschedule = false
        for (routine, pending) in due {
            pendingScheduled.removeValue(forKey: routine.id)
            // A clock change can put a queued deadline back in the future.
            // Leave it armed so the timer can deliver it when it is due again.
            if pending.deadline > now {
                needsReschedule = true
                continue
            }
            if routine.scheduling == .once { consumed.insert(routine.id) }
            if pending.isTimely(now: now, uptime: uptime) {
                // Reserve one run so canceling it cannot consume its siblings.
                run(routine)
                break
            }
        }
        if routineTask == nil { pendingScheduled.removeAll() }
        if !consumed.isEmpty {
            save(routines.map { item in
                var item = item
                if consumed.contains(item.id) { item.scheduled = false }
                return item
            })
        } else if needsReschedule {
            reschedule(after: now)
        }
    }

    /// `announcing` shows a failure on screen, for a run started where the
    /// panel's status line can't be seen.
    func runSaved(_ shown: HomeRoutine, announcing: Bool = false) {
        // A timer can consume a one-shot while its confirmation is open.
        // Compare what the user approved, including the exact action text.
        if let current = routines.first(where: { $0.id == shown.id }) {
            var confirmed = current
            confirmed.title = shown.title
            confirmed.steps = shown.steps
            if SettingsBackupSupport.sameRoutines([current], [confirmed]) {
                run(current, announcing: announcing)
                return
            }
        }
        status = .init(text: "This routine changed. Choose it again to run the current version.")
    }

    private func run(_ routine: HomeRoutine, announcing: Bool = false) {
        guard AppFeature.homeRoutines.isAvailable, !shuttingDown, !routine.steps.isEmpty else { return }
        guard routineTask == nil, hardwareTask == nil, !connecting else {
            status = .init(text: "Bento is already running a routine or a lighting operation.")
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
            var previous = self.heldDevices
            let tested = self.testedPorts // Bento: cues
            var failures: [String] = []
            var announced = false
            self.runningID = routine.id
            for step in routine.steps {
                guard !Task.isCancelled, AppFeature.homeRoutines.isAvailable else { break }
                if step.action == .restoreLighting { previous = LightingHold() }
                if step.action == .keyboardLightsOff {
                    self.bounceTask?.cancel()
                    await self.bounceTask?.value
                    previous.galaxy = previous.galaxy && self.galaxyLevel != nil
                    if Task.isCancelled { break }
                }
                if step.action == .sleepDisplays, announcing, !announced, let first = failures.first {
                    // On a dark display nobody would see it.
                    announced = true
                    self.announce(first)
                    do { try await Task.sleep(for: self.announcementTime) } catch { break }
                }
                self.canRestoreDuringStep = !step.action.changesDeviceLighting
                let generation = self.restoreGeneration
                do {
                    try await self.perform(step)
                } catch {
                    failures.append("\(step.action.title) · \(error.localizedDescription)")
                    if (error as? HueError)?.needsPairing == true { self.hueNeedsPairing = true }
                }
                let allowedRestore = self.canRestoreDuringStep
                self.canRestoreDuringStep = false
                await self.hardwareTask?.value
                if allowedRestore && generation != self.restoreGeneration { previous = LightingHold() }
                if self.restoreAfterRoutine {
                    self.restoreAfterRoutine = false
                    previous = LightingHold()
                    await self.restoreDevices()
                }
            }
            if Task.isCancelled || !AppFeature.homeRoutines.isAvailable {
                // Bento: cues — a light test this routine took over ends with it.
                if self.testedPorts.isEmpty { previous.ports.removeAll { tested.contains($0) } }
                if self.lightingHeld { await self.restoreDevices(keeping: previous) }
                self.status = .init(text: "Routine canceled.")
            } else {
                self.status = failures.isEmpty ? .init(text: "\(routine.title) completed.")
                    : .init(text: failures.joined(separator: "\n"), failed: true)
                if announcing, !announced, let first = failures.first { self.announce(first) } // Bento: cues
            }
        }
    }

    func cancel() { routineTask?.cancel() }

    private let announcementTime: Duration = .seconds(4)

    // Bento: cues
    private func announce(_ failure: String) {
        QuickToolHUD.show(icon: "exclamationmark.triangle", message: failure, showsFullMessage: true)
    }

    /// Cuts the dock's empty sockets so someone can look at their light.
    /// `endDockLightTest` ends it, as do waking the displays, turning the
    /// feature off and quitting.
    func testDockLight() async -> Bool {
        guard AppFeature.homeRoutines.isAvailable, !shuttingDown,
              routineTask == nil, hardwareTask == nil, dockPorts.isEmpty else { return false }
        // Nothing else may use the dock until it has answered, and quitting waits for it.
        let cut = Task { [weak self] in
            let ports = await Task.detached(priority: .userInitiated) { HomeDockLight.powerOffEmpty() }.value
            guard let self else { return }
            self.dockPorts = ports
            self.testedPorts = ports
            self.watchForWake()
            if !AppFeature.homeRoutines.isAvailable { await self.restoreDevices() }
            self.hardwareTask = nil
            self.runPendingSchedules()
        }
        hardwareTask = cut
        await cut.value
        return !testedPorts.isEmpty && !dockPorts.isEmpty
    }

    /// Powers the sockets the test cut, and leaves what a routine holds alone.
    func endDockLightTest() {
        guard !testedPorts.isEmpty else { return }
        Task { [weak self] in
            while let busy = self?.routineTask ?? self?.hardwareTask { await busy.value }
            // Waking the displays or a routine may have ended the test since.
            guard let self, !self.shuttingDown, !self.testedPorts.isEmpty else { return }
            self.hardwareTask = Task {
                var held = self.heldDevices
                held.ports.removeAll { self.testedPorts.contains($0) }
                await self.restoreDevices(keeping: held)
                self.hardwareTask = nil
                self.runPendingSchedules()
            }
        }
    }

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
        guard !connecting, routineTask == nil else { return }
        do {
            try HueCredentialStore.disconnect()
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
        guard let pairing = try HueCredentialStore.load() else {
            throw hueHost == nil ? HueError.disconnected : HueError.missingCredentials
        }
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
            let saved = defaults.string(forKey: DefaultsKey.homeFireplaceScene)
            guard let scene = snapshot.fireplace(chosen: step.argument, saved: saved),
                  let group = snapshot.offTimerGroup(for: scene)
            else { throw HomeStepError("Choose a Hue scene with a room off timer for this action.") }
            try Task.checkCancellation()
            try await bridge.send(.scene(id: scene.id, dynamic: scene.auto_dynamic == true,
                                         brightness: Double(step.brightness ?? HueOperation.windDownBrightness),
                                         fadeSeconds: HueOperation.fadeSeconds))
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
                  let light = snapshot.switchableLight(for: room) else {
                throw HomeStepError("Choose an available Hue room with switchable lights.")
            }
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
            testedPorts = [] // Bento: cues — what a light test cut is this routine's now
            watchForWake()
            guard !dockPorts.isEmpty else { throw HomeStepError("The supported dock light ports were unavailable.") }
        case .restoreLighting:
            await restoreDevices()
            if lightingHeld { throw HomeStepError("Some lighting is still pending. Wake or reconnect the device and try Restore Device Lighting.") }
        case .focus:
            guard !step.argument.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw HomeStepError("Enter the name of a Shortcuts shortcut that sets your Focus.")
            }
            // Before it runs, so a Focus session ending meanwhile leaves this Focus alone.
            FocusService.focusSetElsewhere()
            try await Self.runProcess("/usr/bin/shortcuts", arguments: HomeShortcuts.arguments(for: step.argument))
        case .keepAwake:
            guard AppFeature.keepAwake.isAvailable else { throw HomeStepError("Install Keep Awake in Features.") }
            KeepAwakeManager.shared.activateForRoutine(minutes: min(max(step.count, 0), 720))
        case .endKeepAwake:
            guard AppFeature.keepAwake.isAvailable else { throw HomeStepError("Install Keep Awake in Features.") }
            if KeepAwakeManager.shared.isActive { KeepAwakeManager.shared.toggle() }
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
            let result = try await Self.runBounded("/usr/bin/shortcuts", arguments: HomeShortcuts.arguments(for: name),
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
            let session = HomeWebhook.makeSession()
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
        // Bento: cues
        case .playMusic:
            try await playMusic(HomeMusic.target(from: step.argument))
        case .askAlexa:
            try await HomeAlexaSpeaker.say(HomeAlexa.phrase(for: step.argument)) { arguments in
                let result = try await Self.runBounded(HomeAlexa.tool, arguments: arguments,
                                                       timeout: HomeAlexa.timeout, maxOutputBytes: 1_024)
                guard result.status == 0, !result.timedOut else { throw HomeStepError("Bento couldn't speak to Alexa.") }
            }
        }
    }

    // Bento: cues
    /// Opens the music where it belongs, then starts it if the app takes
    /// commands. A link still opens when macOS has not allowed the second part.
    private func playMusic(_ target: HomeMusic.Target) async throws {
        if let url = target.url, !NSWorkspace.shared.open(url) {
            throw HomeStepError(target.app == .spotify ? "Install Spotify to play this." : "No app could open this link.")
        }
        guard let arguments = target.playArguments else { return }
        let result = try await Self.runBounded("/usr/bin/osascript", arguments: arguments,
                                               timeout: HomeMusic.timeout, maxOutputBytes: 2_048)
        if let failure = HomeMusic.failure(status: result.status, timedOut: result.timedOut,
                                           output: result.output, app: target.app) {
            throw HomeStepError(failure)
        }
    }

    private func holdMouseLight(_ color: HomeMouseColor) async throws {
        let mouse = mouse ?? HomeMouseLight()
        guard await mouse.start(color: color) else {
            throw HomeStepError("HyperX Pulsefire Haste lighting was unavailable. Check Input Monitoring and the mouse connection.")
        }
        self.mouse = mouse
        mouseColor = color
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
        let previous = heldDevices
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
            await restoreDevices(keeping: previous)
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
        if routineTask != nil, !canRestoreDuringStep {
            restoreAfterRoutine = true
            return
        }
        hardwareTask = Task { [weak self] in
            await self?.restoreDevices()
            self?.hardwareTask = nil
            self?.runPendingSchedules()
        }
    }

    private func restoreDevices(keeping held: LightingHold = LightingHold()) async {
        if !held.galaxy {
            restoreGeneration += 1
            bounceTask?.cancel()
            await bounceTask?.value
        }
        let generation = restoreGeneration
        stopWatchingWake()
        if nightAssertion != 0, !held.night {
            IOPMAssertionRelease(nightAssertion)
            nightAssertion = 0
        }
        if let color = held.mouse {
            if color != mouseColor, let mouse {
                await mouse.restore(color: color)
                mouseColor = color
            }
        } else {
            await mouse?.stop()
            mouse = nil
            mouseColor = nil
        }
        if let keyboardLevel, !held.keyboard {
            if BrightnessService.shared.restoreTemporaryKeyboardLight(keyboardLevel) {
                self.keyboardLevel = nil
            }
        }
        let ports = dockPorts.filter { !held.ports.contains($0) }
        if !ports.isEmpty {
            let failed = await Task.detached(priority: .utility) { HomeDockLight.powerOn(ports) }.value
            dockPorts.removeAll { ports.contains($0) && !failed.contains($0) }
            testedPorts.removeAll { !dockPorts.contains($0) } // Bento: cues
        }
        watchForWake()
        guard let galaxyLevel, !held.galaxy else { return }
        let restored = await Task.detached(priority: .utility) {
            HomeGalaxyKeyboard.restoreBrightness(galaxyLevel)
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
                    HomeGalaxyKeyboard.restoreBrightness(galaxyLevel)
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
            self?.status = .init(text: "Wake the Galaxy keyboard and try Restore Lighting again.", failed: true)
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
