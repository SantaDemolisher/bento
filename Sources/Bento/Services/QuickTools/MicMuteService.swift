// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
// Copyright (C) 2026 Bento contributors

import AudioToolbox
import CoreAudio
import Foundation

/// Mutes every microphone: closes each input's mute switch and drops its
/// input volume to zero, because on many Macs the switch alone does not stop
/// capture. Apps can pick their own input, so this covers every device, not
/// just the default. It is not a privacy lock: Siri and some voice-processing
/// paths may ignore these controls.
///
/// Each device's previous values are saved by UID before anything is written,
/// so unmute puts them back, even for a device unplugged while muted and
/// plugged in later. The mute survives relaunches. While muted, a device
/// arriving, the default input moving or a level being raised re-applies it.
final class MicMuteService: ObservableObject {
    static let shared = MicMuteService()

    @Published private(set) var isMuted = false
    @Published private(set) var warning: Warning?
    @Published private(set) var shortcutRegistrationFailed = false

    /// Shown when reading the controls back could not confirm the result.
    enum Warning {
        case muteUnconfirmed, restoreUnconfirmed

        var message: String {
            switch self {
            case .muteUnconfirmed: L10n.shared.s.micMutePartialHUD
            case .restoreUnconfirmed: L10n.shared.s.micUnmutePartialHUD
            }
        }

        func showHUD() {
            QuickToolHUD.show(icon: "exclamationmark.triangle", message: message, showsFullMessage: true)
        }
    }

    var controlSymbol: String {
        if warning != nil { return "exclamationmark.triangle" }
        return isMuted ? "mic.slash.fill" : "mic"
    }

    private typealias Control = MicMuteSupport.Control

    private struct InputDevice {
        let id: AudioDeviceID
        let uid: String
    }

    private struct SweepResult {
        var muted: Bool
        /// A mute reached at least one microphone, or found it already silent.
        var applied = false
        var unconfirmed = false
        /// Saved values are still owed to some device, present or not.
        var outstanding = false
        var followedCall = false
    }

    private let hotkey = QuickToolHotkey(id: 12)
    /// Every Core Audio read and write happens here, one sweep at a time. A
    /// property call can block while a device reconnects, which is exactly when
    /// the listeners fire, so none of it runs on the main thread.
    private let halQueue = DispatchQueue(label: "com.sachinmitra.bento.micmute.hal", qos: .userInitiated)

    /// Shared with Core Audio's callback threads and the input manager's queue.
    private let lock = NSLock()
    private var wantsMute: Bool
    /// Bumped by every mute request, so a slider drag from before it can't land after it.
    private var muteEpoch = 0
    private var reapplyQueued = false
    private var controlsChanged = false
    private var serviceRestarted = false
    private var nextControlReapply: TimeInterval = 0
    /// When the device list last changed. A device that just arrived can list
    /// its streams and controls late, so for a few seconds afterwards levels
    /// it can't take yet stay owed, and follow-up passes check it again.
    private var lastDeviceListChange: TimeInterval = -.infinity
    private static let deviceSettleTime: TimeInterval = 5

    // Main thread.
    private var generation = 0
    private var sweepInFlight = false
    private var reapplyPending = false
    private var tornDown = false

    // `halQueue` only.
    private lazy var listeners = AudioListeners { [weak self] object, selectors in
        self?.audioChanged(controls: object != AudioProperty.server,
                           restarted: selectors.contains(kAudioHardwarePropertyServiceRestarted))
    }
    /// Each owned device's readings after the last mute, to spot a call app reopening it.
    private var closedReadings: [String: [String: Double]] = [:]
    /// "uid|key" to the value a driver kept after refusing our write. It is
    /// not written again until it moves, so a refusing driver can't loop.
    private var refused: [String: Double] = [:]
    /// Controls written during this mute. A driver may bounce one back to a
    /// tiny level after a zero; chasing that would loop on its own echo.
    private var written: Set<String> = []

    private var muteRequested: Bool { lock.withLock { wantsMute } }

    private init() {
        wantsMute = Self.loadSavedState().muted
        hotkey.onPress = { [weak self] in self?.toggle() }
    }

    // MARK: - Requests

    func syncWithPreferences() {
        let available = AppFeature.micMute.isAvailable
        let enabled = available && UserDefaults.standard.bool(forKey: DefaultsKey.micMuteShortcutEnabled)
        let failed = !hotkey.sync(.micMute, enabled: enabled)
        if shortcutRegistrationFailed != failed { shortcutRegistrationFailed = failed }

        if available {
            // A mute saved at quit shows at once; the sweep confirms it.
            if muteRequested && !isMuted { isMuted = true }
            reapply()
        } else {
            // Switching the feature off must not strand a muted microphone
            // with no control left to unmute it.
            if muteRequested { apply(muted: false, announce: false) } else { reapply() }
            if isMuted { isMuted = false }
        }
    }

    func suspend() {
        hotkey.unregister()
    }

    func toggle() {
        setMuted(!muteRequested)
    }

    func setMuted(_ muted: Bool) {
        apply(muted: muted, announce: true)
    }

    /// Unmutes and waits for it, for a caller about to tear the app down: a
    /// microphone left cut by an app that no longer exists is the one failure
    /// this feature cannot afford.
    func unmuteForTeardown() {
        tornDown = true
        lock.withLock {
            wantsMute = false
            muteEpoch += 1
        }
        Self.setActive(false)
        generation += 1
        sweepInFlight = false
        reapplyPending = false
        // Runs after any sweep already queued, so a mute still on its way is undone too.
        let result = halQueue.sync { () -> SweepResult in
            let result = Self.savedDevices.isEmpty ? SweepResult(muted: false) : restoreSweep()
            listen(to: [])
            return result
        }
        if isMuted { isMuted = false }
        let next: Warning? = result.outstanding ? .restoreUnconfirmed : nil
        if warning != next {
            warning = next
            next?.showHUD()
        }
    }

    // MARK: - Input volume

    /// Nil while muted. Otherwise a token for `adjustInputVolume`.
    var inputVolumeToken: Int? {
        lock.withLock { wantsMute ? nil : muteEpoch }
    }

    /// Runs a user's input-volume change on the mute queue, unless a mute was
    /// requested after `token` was taken. A level the user sets themselves
    /// replaces any older one still owed to that device.
    func adjustInputVolume(uid: String, token: Int, _ write: () -> Bool) {
        halQueue.sync {
            guard inputVolumeToken == token, write() else { return }
            var saved = Self.savedDevices
            if let owed = saved[uid] {
                let switches = MicMuteSupport.droppingGains(owed)
                saved[uid] = switches.isEmpty ? nil : switches
                Self.save(saved)
                let outstanding = !saved.isEmpty
                DispatchQueue.main.async { [weak self] in
                    guard let self, !self.isMuted else { return }
                    let next: Warning? = outstanding ? .restoreUnconfirmed : nil
                    if self.warning != next { self.warning = next }
                }
            }
        }
    }

    // MARK: - Applying

    /// Re-asserts the wanted state after a change: mutes what came back
    /// open, or puts back a device still owed its levels.
    private func reapply() {
        guard !tornDown else { return }
        if sweepInFlight {
            reapplyPending = true
            return
        }
        let muted = muteRequested
        guard muted || !Self.savedDevices.isEmpty else { return }
        apply(muted: muted, announce: false)
    }

    private func apply(muted: Bool, announce: Bool) {
        guard !tornDown else { return }
        let epoch = lock.withLock {
            wantsMute = muted
            if muted { muteEpoch += 1 }
            return muteEpoch
        }
        Self.setActive(muted)
        generation += 1
        let generation = generation
        sweepInFlight = true
        reapplyPending = false
        halQueue.async { [self] in
            let result = muted ? muteSweep(manual: announce, epoch: epoch) : restoreSweep()
            DispatchQueue.main.async {
                self.finish(result, requested: muted, announce: announce, generation: generation)
            }
        }
    }

    /// Main thread. Publishes one sweep.
    private func finish(_ result: SweepResult, requested muted: Bool, announce: Bool, generation: Int) {
        guard generation == self.generation else { return }
        sweepInFlight = false
        defer {
            if reapplyPending {
                reapplyPending = false
                reapply()
            }
        }
        if isMuted != result.muted { isMuted = result.muted }
        let next: Warning? = result.muted ? (result.unconfirmed ? .muteUnconfirmed : nil)
            : (result.outstanding ? .restoreUnconfirmed : nil)
        // A manual mute that reached no microphone leaves mute off.
        let refused = muted && !result.muted && !result.followedCall
        if warning != next {
            warning = next
            if next != nil { NotchService.shared.retractMicrophoneNotice() }
        } else if announce && (refused || next != nil) {
            // Take back the island notice of the press before this one.
            NotchService.shared.retractMicrophoneNotice()
        }
        guard announce || result.followedCall else { return }
        if let failure = refused ? .muteUnconfirmed : next {
            failure.showHUD()
            return
        }
        let shownInIsland = NotchService.shared.showMicrophone(muted: result.muted)
        NotchService.shared.reactMascot(result.muted ? .hush : .perk)
        guard !shownInIsland else { return }
        QuickToolHUD.show(icon: result.muted ? "mic.slash.fill" : "mic.fill",
                          message: result.muted ? L10n.shared.s.micMutedHUD : L10n.shared.s.micUnmutedHUD)
    }

    /// Runs on `halQueue`.
    private func muteSweep(manual: Bool, epoch: Int) -> SweepResult {
        let controlsMoved = lock.withLock {
            defer { controlsChanged = false }
            return controlsChanged
        }
        if manual {
            refused.removeAll()
            written.removeAll()
        }
        // Follow device changes before listing the devices, so one arriving
        // during this sweep gets a sweep of its own.
        listen(to: listeners.properties.union(Self.systemListeners(muted: true, owed: false)))
        var saved = Self.savedDevices
        let devices = Self.inputDevices().map { ($0, Self.controls(of: $0.id)) }

        if controlsMoved && !manual && UserDefaults.standard.bool(forKey: DefaultsKey.micMuteFollowCallApps),
           followCallApp(devices, epoch: epoch) {
            var result = restoreSweep()
            result.followedCall = true
            return result
        }

        var result = SweepResult(muted: true)
        var watched: Set<AudioProperty> = []
        closedReadings.removeAll()
        for (device, controls) in devices {
            for control in controls {
                watched.insert(Self.property(of: control, on: device.id))
            }
            if controls.isEmpty {
                // An aggregate without controls of its own is silenced through
                // its member devices. Anything else simply can't be muted.
                if !Self.isAggregate(device.id) { result.unconfirmed = true }
                continue
            }
            guard let plan = MicMuteSupport.mutePlan(controls, saved: saved[device.uid]) else {
                result.applied = true
                continue
            }
            // A virtual input (Teams' loopback, for one) may put its level back
            // after every write. While nothing records from it, a re-apply
            // leaves it be rather than loop; it closes again once in use.
            let virtual = Self.isVirtual(device)
            if virtual {
                watched.insert(AudioProperty(device.id, kAudioDevicePropertyDeviceIsRunningSomewhere))
            }
            let idleVirtual = !manual && virtual && !Self.isRunning(device.id)
            let owned = saved[device.uid] != nil
            if !plan.saved.isEmpty && plan.saved != saved[device.uid] {
                saved[device.uid] = plan.saved
                Self.save(saved)
            }
            var changed = false
            var attempted: [Control] = []
            for control in plan.writes {
                let key = device.uid + "|" + control.key
                if let kept = refused[key], control.value == kept { continue }
                if idleVirtual && written.contains(key) { continue }
                if !manual, written.contains(key), control.isGain,
                   (control.value ?? 1) <= MicMuteSupport.residualGainLimit { continue }
                written.insert(key)
                attempted.append(control)
                if Self.write(control.closedValue, to: control, on: device.id) == noErr { changed = true }
            }
            let after = Self.controls(of: device.id)
            for control in attempted {
                let reading = after.first { $0.key == control.key }
                refused[device.uid + "|" + control.key] = reading?.isClosed == false ? reading?.value : nil
            }
            let silenced = MicMuteSupport.isSilenced(after)
            if !silenced { result.unconfirmed = true }
            if owned || changed || silenced {
                result.applied = true
                closedReadings[device.uid] = after.reduce(into: [:]) { $0[$1.key] = $1.value }
            } else if saved.removeValue(forKey: device.uid) != nil {
                // Nothing was changed, so nothing is owed back.
                Self.save(saved)
            }
        }
        if manual && !result.applied && lock.withLock({ () -> Bool in
            guard muteEpoch == epoch else { return false }
            wantsMute = false
            return true
        }) {
            Self.setActive(false)
            result.muted = false
            listen(to: Self.systemListeners(muted: false, owed: !saved.isEmpty))
        } else {
            listen(to: Self.systemListeners(muted: true, owed: !saved.isEmpty).union(watched))
        }
        result.outstanding = !saved.isEmpty
        return result
    }

    /// With "allow call apps to unmute" on: if a microphone this app closed
    /// was reopened while another app records from it, the user pressed
    /// unmute in that app, so the whole mute is released.
    private func followCallApp(_ devices: [(InputDevice, [Control])], epoch: Int) -> Bool {
        let reopened = devices.filter { device, controls in
            closedReadings[device.uid].map { MicMuteSupport.reopened(controls, since: $0) } ?? false
        }
        guard !reopened.isEmpty else { return false }
        let recording = Self.devicesCapturedByOtherProcesses()
        guard reopened.contains(where: { recording.contains($0.0.id) }) else { return false }
        let released = lock.withLock { () -> Bool in
            guard muteEpoch == epoch, wantsMute else { return false }
            wantsMute = false
            return true
        }
        if released { Self.setActive(false) }
        return released
    }

    /// Runs on `halQueue`. Puts back what each present device is owed.
    private func restoreSweep() -> SweepResult {
        refused.removeAll()
        written.removeAll()
        closedReadings.removeAll()
        var saved = Self.savedDevices
        for device in Self.inputDevices() {
            guard let owed = saved[device.uid] else { continue }
            for (control, value) in MicMuteSupport.restoreWrites(owed, controls: Self.controls(of: device.id)) {
                Self.write(value, to: control, on: device.id)
            }
            let settling = lock.withLock {
                ProcessInfo.processInfo.systemUptime - lastDeviceListChange < Self.deviceSettleTime
            }
            let left = MicMuteSupport.outstanding(owed, after: Self.controls(of: device.id),
                                                  keepingUnavailable: settling)
            saved[device.uid] = left.isEmpty ? nil : left
        }
        Self.save(saved)
        // A device still owed its levels is put back when it returns.
        listen(to: Self.systemListeners(muted: muteRequested, owed: !saved.isEmpty))
        return SweepResult(muted: false, applied: true, outstanding: !saved.isEmpty)
    }

    // MARK: - Saved state

    private static var savedDevices: [String: [String: Double]] {
        UserDefaults.standard.dictionary(forKey: DefaultsKey.micMuteSavedControls) as? [String: [String: Double]] ?? [:]
    }

    private static func save(_ devices: [String: [String: Double]]) {
        let defaults = UserDefaults.standard
        guard devices != savedDevices else { return }
        if devices.isEmpty {
            defaults.removeObject(forKey: DefaultsKey.micMuteSavedControls)
        } else {
            defaults.set(devices, forKey: DefaultsKey.micMuteSavedControls)
        }
    }

    private static func setActive(_ active: Bool) {
        if UserDefaults.standard.bool(forKey: DefaultsKey.micMuteActive) != active {
            UserDefaults.standard.set(active, forKey: DefaultsKey.micMuteActive)
        }
    }

    /// Reads the saved state and, once, converts what Bento 3.6.8 kept.
    /// The mute flag is settled before the 3.6.8 request is removed, so an
    /// interrupted conversion is simply repeated on the next launch.
    private static func loadSavedState() -> MicMuteSupport.SavedState {
        let defaults = UserDefaults.standard
        let stored = defaults.dictionary(forKey: DefaultsKey.micMuteSavedControls)
        let state = MicMuteSupport.savedState(
            active: defaults.bool(forKey: DefaultsKey.micMuteActive),
            releasePending: defaults.object(forKey: DefaultsKey.micMuteReleasePending),
            mutedDevices: defaults.stringArray(forKey: DefaultsKey.micMuteMutedDevices),
            savedControls: stored)
        setActive(state.muted)
        if defaults.object(forKey: DefaultsKey.micMuteReleasePending) != nil {
            defaults.removeObject(forKey: DefaultsKey.micMuteReleasePending)
        }
        if stored as? [String: [String: Double]] != state.devices {
            if state.devices.isEmpty {
                defaults.removeObject(forKey: DefaultsKey.micMuteSavedControls)
            } else {
                defaults.set(state.devices, forKey: DefaultsKey.micMuteSavedControls)
            }
        }
        for key in [DefaultsKey.micMuteMutedDevices, DefaultsKey.micMuteProtectedChannels,
                    DefaultsKey.micMuteSavedVolumes, DefaultsKey.micMuteSavedChannelVolumes,
                    DefaultsKey.micMuteManualCheckNeeded] where defaults.object(forKey: key) != nil {
            defaults.removeObject(forKey: key)
        }
        return state
    }

    // MARK: - Listeners

    /// The system-wide changes to follow: a device arriving or leaving, and
    /// while muted, the default input moving. A restarted audio server drops
    /// every registration, so that is followed too.
    private static func systemListeners(muted: Bool, owed: Bool) -> Set<AudioProperty> {
        var selectors: [AudioObjectPropertySelector] = []
        if muted || owed { selectors += [kAudioHardwarePropertyDevices, kAudioHardwarePropertyServiceRestarted] }
        if muted { selectors.append(kAudioHardwarePropertyDefaultInputDevice) }
        return Set(selectors.map { AudioProperty(AudioProperty.server, $0) })
    }

    /// Runs on `halQueue`.
    private func listen(to wanted: Set<AudioProperty>) {
        let restarted = lock.withLock {
            defer { serviceRestarted = false }
            return serviceRestarted
        }
        if restarted { listeners.serverRestarted() }
        listeners.follow(wanted)
    }

    /// Core Audio decides which thread this arrives on, so it only notes what
    /// changed and asks the main thread for one re-apply per burst.
    private func audioChanged(controls: Bool, restarted: Bool) {
        if !controls {
            let now = ProcessInfo.processInfo.systemUptime
            let first = lock.withLock {
                defer { lastDeviceListChange = now }
                return now - lastDeviceListChange >= 1
            }
            // Follow-up passes for devices that finish connecting late; the
            // last one runs after the settle window so unavailable levels go.
            if first {
                for wait in [1, 3, Self.deviceSettleTime + 1] {
                    DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in self?.reapply() }
                }
            }
        }
        let delay: TimeInterval? = lock.withLock {
            if controls { controlsChanged = true }
            if restarted { serviceRestarted = true }
            guard !reapplyQueued else { return nil }
            reapplyQueued = true
            guard controls else { return 0 }
            // A driver that answers each write with another notification
            // gets at most four re-applies a second.
            let now = ProcessInfo.processInfo.systemUptime
            let wait = max(0, nextControlReapply - now)
            nextControlReapply = now + wait + 0.25
            return wait
        }
        guard let delay else { return }
        let run = { [weak self] in
            guard let self else { return }
            self.lock.withLock { self.reapplyQueued = false }
            self.reapply()
        }
        if delay > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: run)
        } else {
            DispatchQueue.main.async(execute: run)
        }
    }

    // MARK: - Core Audio

    /// Live input devices with a UID, minus this app's own private devices.
    private static func inputDevices() -> [InputDevice] {
        AudioProperty.devices(kAudioDevicePropertyScopeInput).map { InputDevice(id: $0.id, uid: $0.uid) }
    }

    /// Every mute switch and level the device exposes, on its main element
    /// and each input channel.
    private static func controls(of device: AudioDeviceID) -> [Control] {
        let elements = MicMuteSupport.elements(channelCount: inputChannelCount(of: device))
        let layout: [(Control.Kind, [UInt32])] = [(.muteSwitch, elements), (.virtualMainVolume, [0]),
                                                  (.volume, elements)]
        var controls: [Control] = []
        for (kind, elements) in layout {
            for element in elements {
                var control = Control(kind: kind, element: element, value: nil, writable: false)
                let property = property(of: control, on: device)
                guard property.exists else { continue }
                control.writable = property.canSet
                control.value = value(of: control, on: device)
                controls.append(control)
            }
        }
        return controls
    }

    private static func property(of control: Control, on device: AudioDeviceID) -> AudioProperty {
        AudioProperty(device, control.kind.rawValue, kAudioDevicePropertyScopeInput, element: control.element)
    }

    private static func value(of control: Control, on device: AudioDeviceID) -> Double? {
        let property = property(of: control, on: device)
        if control.kind == .muteSwitch { return property.value(UInt32(0)).flatMap { $0 <= 1 ? Double($0) : nil } }
        // A device can report infinity or NaN, which is in no range.
        return property.value(Float32(0)).flatMap { (0...1).contains($0) ? Double($0) : nil }
    }

    @discardableResult
    private static func write(_ value: Double, to control: Control, on device: AudioDeviceID) -> OSStatus {
        let property = property(of: control, on: device)
        return control.kind == .muteSwitch ? property.set(UInt32(value)) : property.set(Float32(value))
    }

    private static func isVirtual(_ device: InputDevice) -> Bool {
        device.uid == "MSLoopbackDriverDevice_UID"
            || AudioProperty.transport(of: device.id) == kAudioDeviceTransportTypeVirtual
    }

    private static func isRunning(_ device: AudioDeviceID) -> Bool {
        AudioProperty(device, kAudioDevicePropertyDeviceIsRunningSomewhere).isOn
    }

    private static func isAggregate(_ device: AudioDeviceID) -> Bool {
        AudioProperty.transport(of: device) == kAudioDeviceTransportTypeAggregate
    }

    /// How many input channels the device has, so a mic array is muted on
    /// every element and not just the stereo pair. Nil when unreadable.
    private static func inputChannelCount(of device: AudioDeviceID) -> Int? {
        AudioProperty(device, kAudioDevicePropertyStreamConfiguration, kAudioDevicePropertyScopeInput)
            .channels?.reduce(0, +)
    }

    /// Input devices some other process is recording from right now.
    private static func devicesCapturedByOtherProcesses() -> Set<AudioDeviceID> {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        return Set(AudioProperty.processes.filter {
            AudioProperty.pid(of: $0).map { $0 != ownPID } == true
                && AudioProperty($0, kAudioProcessPropertyIsRunningInput).isOn
        }.flatMap { AudioProperty($0, kAudioProcessPropertyDevices, kAudioObjectPropertyScopeInput).objects })
    }
}
