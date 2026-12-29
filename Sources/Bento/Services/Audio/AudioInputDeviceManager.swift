// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AudioToolbox
import Combine
import CoreAudio
import Foundation

struct MixerInputDevice: Identifiable, Equatable {
    let id: String
    let uid: String
    let name: String
    let isDefault: Bool
    let priorityTier: MixerRoutingSupport.PriorityTier
    fileprivate let audioObjectID: AudioObjectID
}

/// Keeps Bento's preferred microphone in sync with macOS' global input.
final class AudioInputDeviceManager: ObservableObject {
    static let shared = AudioInputDeviceManager()

    @Published private(set) var inputDevices: [MixerInputDevice] = []
    @Published private(set) var preferredInputDeviceUID: String?
    @Published private(set) var currentInputDeviceUID: String?
    @Published private(set) var effectiveInputDeviceUID: String?
    @Published private(set) var inputVolume: Double?
    @Published private(set) var preferredUnavailable = false
    @Published private(set) var lastError: String?

    private var listenerInstalled = false
    private lazy var systemListeners = AudioListeners { [weak self] _, _ in
        DispatchQueue.main.async { self?.scheduleListenerRefresh() }
    }
    private var volumeDeviceID: AudioObjectID?
    private lazy var volumeListeners = AudioListeners { [weak self] device, _ in
        DispatchQueue.main.async { self?.scheduleVolumeRefresh(for: device) }
    }
    private var volumeRefreshGeneration = 0
    private let volumeWriteLock = NSLock()
    private var volumeWriteLifetime = UUID()
    private var applyingPreferred = false
    private var explicitInputSwitches = 0
    private var refreshPending = false
    private var lastListenerRefreshAt: CFAbsoluteTime = 0
    /// Same arbitration as the mixer: the device sweep reads the audio HAL off
    /// the main thread, one reader at a time, and a sweep the manager no longer
    /// wants is dropped instead of publishing what it saw.
    private var refresh = MixerRefreshCoordinator()
    /// Every CoreAudio call of a refresh runs here, and every HAL notification is delivered here.
    private let halQueue = DispatchQueue(label: "com.sachinmitra.bento.audioinput.hal", qos: .userInitiated)
    /// The system input before the singular preferred-microphone behavior changed it, and the
    /// device that behavior applied.
    private var inputDeviceBeforeOverride: String?
    private var appliedInputDeviceUID: String?
    /// True while Audio device priority is steering the input: the singular
    /// preferred-input enforcement steps aside so the two do not fight.
    private(set) var inputPriorityIsActive = false

    private init() {}

    /// The microphone selector lives in the mixer panel section, so it
    /// follows the mixer's hub availability.
    func syncWithPreferences() {
        inputPriorityIsActive = AppFeature.audioPriority.isAvailable
            && UserDefaults.standard.bool(forKey: DefaultsKey.audioPriorityInputEnabled)
        if AppFeature.mixer.isAvailable || AppFeature.audioPriority.isAvailable {
            start()
        } else {
            stop()
        }
    }

    func start() {
        guard !listenerInstalled else {
            refreshAndApply()
            return
        }
        listenerInstalled = true
        systemListeners.follow([AudioProperty(AudioProperty.server, kAudioHardwarePropertyDevices),
                                AudioProperty(AudioProperty.server, kAudioHardwarePropertyDefaultInputDevice)])
        refreshAndApply()
    }

    func stop() {
        removeVolumeListeners()
        // Priority selections are meant to survive a quit and the next
        // launch. Only the singular preferred-microphone override is restored.
        if !inputPriorityIsActive {
            restoreOriginalInputDevice()
        } else {
            inputDeviceBeforeOverride = nil
            appliedInputDeviceUID = nil
        }
        guard listenerInstalled else { return }
        listenerInstalled = false
        // A sweep already reading the HAL must not publish into a manager that
        // has stopped watching.
        refresh.discardInFlight()
        systemListeners.follow([])
        if !inputDevices.isEmpty { inputDevices = [] }
        if preferredUnavailable { preferredUnavailable = false }
        if lastError != nil { lastError = nil }
        if inputVolume != nil { inputVolume = nil }
        inputPriorityIsActive = false
    }

    func setInputPriorityActive(_ active: Bool) {
        guard inputPriorityIsActive != active else { return }
        inputPriorityIsActive = active
        refresh.discardInFlight()
        if listenerInstalled { refreshAndApply() }
    }

    func setPreferredInputDeviceUID(_ uid: String?) {
        volumeWriteLock.withLock { volumeWriteLifetime = UUID() }
        let sanitized = Defaults.sanitizedPreferredInputDeviceUID(uid)
        // While priority owns input selection, the picker follows the actual current device.
        if inputPriorityIsActive {
            if let sanitized { setCurrentInputDeviceUID(sanitized) }
            return
        }
        if let sanitized {
            UserDefaults.standard.set(sanitized, forKey: DefaultsKey.preferredInputDevice)
        } else {
            UserDefaults.standard.removeObject(forKey: DefaultsKey.preferredInputDevice)
        }
        preferredInputDeviceUID = sanitized
        lastError = nil
        // The choice supersedes a sweep still reading the HAL: that one saw the
        // previous preference and would publish it back for an instant.
        refresh.discardInFlight()
        refreshAndApply()
    }

    /// Points the system input at a concrete device without changing the dormant
    /// preferred-microphone setting. The HAL write runs off-main: a device connecting or
    /// disappearing is exactly when CoreAudio may block.
    func setCurrentInputDeviceUID(_ uid: String, releasingPreferredInput: Bool = false) {
        volumeWriteLock.withLock { volumeWriteLifetime = UUID() }
        guard listenerInstalled,
              uid != currentInputDeviceUID,
              let device = inputDevices.first(where: { $0.uid == uid }) else { return }
        explicitInputSwitches += 1
        refresh.discardInFlight()
        halQueue.async { [weak self] in
            let status = Self.setDefaultInputDevice(device.audioObjectID)
            DispatchQueue.main.async {
                guard let self else { return }
                self.explicitInputSwitches -= 1
                guard self.listenerInstalled else { return }
                if status == noErr {
                    if releasingPreferredInput && !self.inputPriorityIsActive {
                        UserDefaults.standard.removeObject(forKey: DefaultsKey.preferredInputDevice)
                    }
                    self.inputDeviceBeforeOverride = nil
                    self.appliedInputDeviceUID = nil
                    if self.lastError != nil { self.lastError = nil }
                } else {
                    let message = "OSStatus \(status)"
                    if self.lastError != message { self.lastError = message }
                }
                // Do not claim the device synchronously.
                self.refreshAndApply()
            }
        }
    }

    func setInputVolume(_ volume: Double) {
        guard listenerInstalled, volume.isFinite,
              let muteToken = MicMuteService.shared.inputVolumeToken,
              let uid = effectiveInputDeviceUID,
              let device = inputDevices.first(where: { $0.uid == uid }),
              volumeDeviceID == device.audioObjectID, inputVolume != nil else { return }
        let clamped = min(max(volume, 0), 1)
        let lifetime = volumeWriteLock.withLock { volumeWriteLifetime }
        volumeRefreshGeneration &+= 1
        if inputVolume != clamped { inputVolume = clamped }
        halQueue.async { [weak self] in
            guard let self else { return }
            // Serialize with mute itself, including a mute requested while
            // this adjustment was waiting for the audio device.
            let gain = Float32(clamped)
            let mute = MicMuteService.shared
            let deviceID = device.audioObjectID
            mute.adjustInputVolume(uid: uid, token: muteToken) {
                var accepted = false
                Self.writeInputVolume(on: deviceID) { control in
                    guard Self.defaultInputDeviceID() == deviceID && AudioProperty.uid(of: deviceID) == uid
                            && self.volumeWriteLock.withLock({ self.volumeWriteLifetime == lifetime }) else { return nil }
                    let status = control.set(gain)
                    if status == noErr { accepted = true }
                    return status
                }
                return accepted
            }
            DispatchQueue.main.async {
                guard self.volumeWriteLock.withLock({ self.volumeWriteLifetime == lifetime }) else { return }
                // Success may still mean a rounded or ignored adjustment.
                self.scheduleVolumeRefresh(for: device.audioObjectID)
            }
        }
    }

    /// Same coalescing as AppVolumeMixer.scheduleListenerRefresh: one hardware event fires both
    /// listeners back-to-back, and a busy audio HAL keeps the stream going.
    private func scheduleListenerRefresh() {
        guard !refreshPending else { return }
        let now = CFAbsoluteTimeGetCurrent()
        let elapsed = now - lastListenerRefreshAt
        if elapsed >= Self.listenerRefreshInterval {
            lastListenerRefreshAt = now
            refreshAndApply()
            return
        }
        refreshPending = true
        let delay = Self.listenerRefreshInterval - elapsed
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            self.refreshPending = false
            self.lastListenerRefreshAt = CFAbsoluteTimeGetCurrent()
            self.refreshAndApply()
        }
    }

    private static let listenerRefreshInterval: CFAbsoluteTime = 0.2

    /// The main-thread state one sweep needs, copied in.
    private struct RefreshRequest {
        let savedUID: String?
        let inputDeviceBeforeOverride: String?
        let mayApplyPreferred: Bool
        let priorityIsActive: Bool
        let preferredInputIsActive: Bool
        let volumeGeneration: Int
    }

    /// Everything one sweep read from the HAL, handed back to the main thread.
    private struct RefreshSnapshot {
        let savedUID: String?
        let currentUID: String?
        let devices: [MixerInputDevice]
        let resolution: MixerInputRouteResolution
        let inputVolume: Double?
        let volumeGeneration: Int
        /// Non-nil when this sweep actually pointed the system input at the
        /// preferred device; the write has already happened on the HAL.
        let applied: AppliedInput?
    }

    private struct AppliedInput {
        let device: MixerInputDevice
        let status: OSStatus
        let deviceBeforeOverride: String?
    }

    /// Kicks off one sweep.
    private func refreshAndApply() {
        // A throttled refresh can land after stop(); watching is over.
        guard listenerInstalled else { return }
        // One reader at a time; a request that arrives meanwhile is remembered
        // and runs with the values the current sweep is about to publish.
        guard let generation = refresh.begin() else { return }
        let request = RefreshRequest(
            savedUID: Defaults.sanitizedPreferredInputDeviceUID(
                UserDefaults.standard.string(forKey: DefaultsKey.preferredInputDevice)),
            inputDeviceBeforeOverride: inputDeviceBeforeOverride,
            mayApplyPreferred: !applyingPreferred && !inputPriorityIsActive && explicitInputSwitches == 0,
            priorityIsActive: inputPriorityIsActive,
            preferredInputIsActive: AppFeature.mixer.isAvailable,
            volumeGeneration: volumeRefreshGeneration)

        halQueue.async { [weak self] in
            let snapshot = Self.readSnapshot(request)
            DispatchQueue.main.async {
                self?.apply(snapshot, generation: generation)
            }
        }
    }

    /// Runs on `halQueue`. Every CoreAudio call of a sweep happens here.
    private static func readSnapshot(_ request: RefreshRequest) -> RefreshSnapshot {
        let savedUID = request.savedUID
        let currentUID = defaultInputDeviceUID()
        let devices = inputDevices(defaultUID: currentUID)
        let availableUIDs = Set(devices.map(\.uid))
        let resolution = MixerRoutingSupport.resolveInputDevice(
            preferredUID: savedUID,
            availableUIDs: availableUIDs,
            currentUID: currentUID,
            priorityIsActive: request.priorityIsActive,
            preferredInputIsActive: request.preferredInputIsActive)

        guard resolution.shouldApplyPreferred,
              request.mayApplyPreferred,
              let savedUID,
              let device = devices.first(where: { $0.uid == savedUID }) else {
            let volume = resolution.effectiveUID
                .flatMap { uid in devices.first(where: { $0.uid == uid }) }
                .flatMap { volumeReading(on: $0.audioObjectID, uid: $0.uid)?.gain }
            return RefreshSnapshot(savedUID: savedUID,
                                   currentUID: currentUID,
                                   devices: devices,
                                   resolution: resolution,
                                   inputVolume: volume,
                                   volumeGeneration: request.volumeGeneration,
                                   applied: nil)
        }

        // Remembered once, at the first override: what the system had before
        // the app started steering it.
        let before = request.inputDeviceBeforeOverride ?? currentUID
        let status = setDefaultInputDevice(device.audioObjectID)
        let effective = status == noErr ? resolution : MixerInputRouteResolution(
            effectiveUID: currentUID, selectedUnavailable: false, shouldApplyPreferred: false)
        let volume = devices.first { $0.uid == effective.effectiveUID }
            .flatMap { volumeReading(on: $0.audioObjectID, uid: $0.uid)?.gain }
        return RefreshSnapshot(savedUID: savedUID,
                               currentUID: currentUID,
                               devices: devices,
                               resolution: effective,
                               inputVolume: volume,
                               volumeGeneration: request.volumeGeneration,
                               applied: AppliedInput(device: device,
                                                     status: status,
                                                     deviceBeforeOverride: before))
    }

    /// Main thread. Publishes one sweep in the same order the synchronous
    /// version used.
    private func apply(_ snapshot: RefreshSnapshot, generation: Int) {
        guard refresh.finish(generation) else {
            // The sweep is stale (the manager stopped, or the preference
            // changed, while it was reading), but a system input change it
            // already made on the HAL still has to be restorable on quit.
            if let applied = snapshot.applied, applied.status == noErr {
                if inputDeviceBeforeOverride == nil {
                    inputDeviceBeforeOverride = applied.deviceBeforeOverride
                }
                appliedInputDeviceUID = applied.device.uid
            }
            return
        }
        let refreshAgain = refresh.takeRepeatRequest()
        guard listenerInstalled else { return }
        defer { if refreshAgain { refreshAndApply() } }

        // Publish only real changes: refreshes run on every CoreAudio notification, and assigning a
        // @Published property signals SwiftUI even when the value is identical — a chatty HAL would
        // otherwise re-render the mixer panel continuously.
        if preferredInputDeviceUID != snapshot.savedUID {
            preferredInputDeviceUID = snapshot.savedUID
        }
        if currentInputDeviceUID != snapshot.currentUID {
            currentInputDeviceUID = snapshot.currentUID
        }
        let effectiveDeviceChanged = effectiveInputDeviceUID != snapshot.resolution.effectiveUID
        if effectiveDeviceChanged {
            effectiveInputDeviceUID = snapshot.resolution.effectiveUID
        }
        if preferredUnavailable != snapshot.resolution.selectedUnavailable {
            preferredUnavailable = snapshot.resolution.selectedUnavailable
        }
        if inputDevices != snapshot.devices {
            inputDevices = snapshot.devices
        }
        let effectiveDeviceID = snapshot.resolution.effectiveUID
            .flatMap { uid in snapshot.devices.first(where: { $0.uid == uid })?.audioObjectID }
        // Rewiring listeners invalidates pending control reads.
        let sweepVolumeIsCurrent = volumeRefreshGeneration == snapshot.volumeGeneration
        let volumeDeviceChanged = volumeDeviceID != effectiveDeviceID
        updateVolumeListeners(for: effectiveDeviceID)
        if (sweepVolumeIsCurrent || effectiveDeviceChanged || volumeDeviceChanged), inputVolume != snapshot.inputVolume {
            inputVolume = snapshot.inputVolume
        }

        guard let applied = snapshot.applied else { return }
        applyPreferredInputDevice(applied)
    }

    /// Main thread. Records the outcome of a system input change the sweep
    /// already made on the HAL.
    private func applyPreferredInputDevice(_ applied: AppliedInput) {
        applyingPreferred = true
        defer { applyingPreferred = false }

        if inputDeviceBeforeOverride == nil {
            inputDeviceBeforeOverride = applied.deviceBeforeOverride
        }
        let device = applied.device
        guard applied.status == noErr else {
            let message = "OSStatus \(applied.status)"
            if lastError != message {
                lastError = message
            }
            return
        }

        if lastError != nil {
            lastError = nil
        }
        appliedInputDeviceUID = device.uid
        if currentInputDeviceUID != device.uid {
            currentInputDeviceUID = device.uid
        }
        if effectiveInputDeviceUID != device.uid {
            effectiveInputDeviceUID = device.uid
        }
        let updated = inputDevices.map {
            MixerInputDevice(id: $0.id,
                             uid: $0.uid,
                             name: $0.name,
                             isDefault: $0.uid == device.uid,
                             priorityTier: $0.priorityTier,
                             audioObjectID: $0.audioObjectID)
        }
        if inputDevices != updated {
            inputDevices = updated
        }
    }

    /// Hands the system input back the way it was found.
    ///
    /// Deliberately synchronous on the main thread even though it reads and writes the HAL:
    /// `stop()` runs while the app is quitting, so the system setting has to go back before the
    /// process does.
    private func restoreOriginalInputDevice() {
        guard let originalUID = inputDeviceBeforeOverride,
              let appliedUID = appliedInputDeviceUID else { return }
        inputDeviceBeforeOverride = nil
        appliedInputDeviceUID = nil
        let devices = Self.inputDevices(defaultUID: nil)
        guard let restoredUID = MixerRoutingSupport.restorableInputDeviceUID(
            originalUID: originalUID,
            appliedUID: appliedUID,
            currentUID: Self.defaultInputDeviceUID(),
            availableUIDs: Set(devices.map(\.uid))),
            let device = devices.first(where: { $0.uid == restoredUID }) else { return }
        _ = Self.setDefaultInputDevice(device.audioObjectID)
    }

    private static func setDefaultInputDevice(_ deviceID: AudioObjectID) -> OSStatus {
        AudioProperty(AudioProperty.server, kAudioHardwarePropertyDefaultInputDevice).set(deviceID)
    }

    private static let inputVolumeSelectors: [AudioObjectPropertySelector] = [
        kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
        kAudioDevicePropertyVolumeScalar,
    ]

    private static func mainInputVolumes(of device: AudioObjectID) -> [AudioProperty] {
        inputVolumeSelectors.map { AudioProperty(device, $0, kAudioDevicePropertyScopeInput) }
    }

    private static func channelInputVolumes(of device: AudioObjectID) -> [AudioProperty] {
        let layout = AudioProperty(device, kAudioDevicePropertyStreamConfiguration, kAudioDevicePropertyScopeInput)
        return (0..<(layout.channels ?? []).reduce(0, +)).map { channel in
            AudioProperty(device, kAudioDevicePropertyVolumeScalar, kAudioDevicePropertyScopeInput,
                          element: AudioObjectPropertyElement(channel + 1))
        }
    }

    private func updateVolumeListeners(for deviceID: AudioObjectID?) {
        guard volumeDeviceID != deviceID else { return }
        removeVolumeListeners()
        guard let deviceID else { return }

        // The active device is also needed for explicit read-back when a
        // driver cannot install notifications.
        volumeDeviceID = deviceID
        volumeListeners.follow(Set((Self.mainInputVolumes(of: deviceID) + Self.channelInputVolumes(of: deviceID))
            .filter(\.canSet)))
    }

    private func removeVolumeListeners() {
        volumeWriteLock.withLock { volumeWriteLifetime = UUID() }
        volumeRefreshGeneration &+= 1
        volumeListeners.follow([])
        volumeDeviceID = nil
    }

    private func scheduleVolumeRefresh(for deviceID: AudioObjectID) {
        guard listenerInstalled, volumeDeviceID == deviceID, let uid = effectiveInputDeviceUID else { return }
        volumeRefreshGeneration &+= 1
        let generation = volumeRefreshGeneration
        // A drag can emit several property notifications for each step. Read
        // once after the burst, and never let an older read replace newer UI.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in
            guard let self,
                  self.listenerInstalled,
                  self.volumeDeviceID == deviceID,
                  self.effectiveInputDeviceUID == uid,
                  self.volumeRefreshGeneration == generation else { return }
            self.halQueue.async { [weak self] in
                guard let reading = Self.volumeReading(on: deviceID, uid: uid) else { return }
                DispatchQueue.main.async {
                    guard let self,
                          self.listenerInstalled,
                          self.volumeDeviceID == deviceID,
                          self.effectiveInputDeviceUID == reading.uid,
                          self.volumeRefreshGeneration == generation else { return }
                    if self.inputVolume != reading.gain { self.inputVolume = reading.gain }
                }
            }
        }
    }

    /// A matching device can legitimately have no readable gain.
    private static func volumeReading(on deviceID: AudioObjectID, uid: String) -> (uid: String, gain: Double?)? {
        guard AudioProperty.uid(of: deviceID) == uid else { return nil }
        let gain = inputVolume(for: deviceID).map(Double.init)
        guard AudioProperty.uid(of: deviceID) == uid else { return nil }
        return (uid, gain)
    }

    private static func inputVolume(for deviceID: AudioObjectID) -> Float32? {
        for control in mainInputVolumes(of: deviceID) where control.canSet {
            if let volume = control.value(Float32(0)) {
                // A device can report infinity or NaN. Treat that as no
                // usable gain control instead of publishing it to the UI.
                return volume.isFinite ? min(max(volume, 0), 1) : nil
            }
        }

        // Some input devices expose writable gain only on their individual channels.
        let channelVolumes = channelInputVolumes(of: deviceID).filter(\.canSet).compactMap { $0.value(Float32(0)) }
        // One unreadable channel makes the mean meaningless, so the whole
        // control is treated as unavailable.
        guard !channelVolumes.isEmpty, channelVolumes.allSatisfy(\.isFinite) else { return nil }
        return min(max(channelVolumes.reduce(0, +) / Float32(channelVolumes.count), 0), 1)
    }

    private static func writeInputVolume(on deviceID: AudioObjectID,
                                         write: (AudioProperty) -> OSStatus?) {
        // Prefer a master control and stop at the first successful selector so
        // devices exposing both master and channels keep their channel balance.
        for control in mainInputVolumes(of: deviceID) where control.canSet {
            guard let status = write(control), status != noErr else { return }
        }

        // With no usable master, every writable channel must be updated or a
        // channel-only microphone would remain partially unchanged.
        for control in channelInputVolumes(of: deviceID) where control.canSet {
            guard write(control) != nil else { return }
        }
    }

    private static func inputDevices(defaultUID: String?) -> [MixerInputDevice] {
        AudioProperty.devices(kAudioObjectPropertyScopeInput).filter { device in
            !AudioProperty(device.id, kAudioDevicePropertyIsHidden).isOn
                && AudioProperty(device.id, kAudioDevicePropertyDeviceCanBeDefaultDevice,
                                 kAudioObjectPropertyScopeInput).value(UInt32(1)) != 0
        }.map { deviceID, uid, name in
            MixerInputDevice(id: uid, uid: uid, name: name, isDefault: uid == defaultUID,
                             priorityTier: MixerRoutingSupport.PriorityTier(
                                transportType: AudioProperty.transport(of: deviceID) ?? 0),
                             audioObjectID: deviceID)
        }.sorted { lhs, rhs in
            MixerRoutingSupport.deviceDisplayOrderedBefore(
                isDefault: lhs.isDefault, name: lhs.name, uid: lhs.uid,
                otherIsDefault: rhs.isDefault, otherName: rhs.name, otherUID: rhs.uid)
        }
    }

    private static func defaultInputDeviceID() -> AudioObjectID? {
        AudioProperty.defaultDevice(kAudioHardwarePropertyDefaultInputDevice)
    }

    private static func defaultInputDeviceUID() -> String? { defaultInputDeviceID().flatMap(AudioProperty.uid(of:)) }
}

#if BENTO_DEVELOPMENT
extension AudioInputDeviceManager {
    static func soundSnapshot() -> AudioInputDeviceManager {
        let manager = AudioInputDeviceManager()
        manager.inputDevices = [
            MixerInputDevice(id: "microphone", uid: "microphone", name: "MacBook Pro Microphone",
                             isDefault: true, priorityTier: .hardware, audioObjectID: 0),
        ]
        manager.currentInputDeviceUID = "microphone"
        manager.effectiveInputDeviceUID = "microphone"
        manager.inputVolume = 0.76
        return manager
    }
}
#endif
