// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AudioToolbox
import Combine
import CoreAudio
import Foundation

/// Production input and mute services use controlled HAL data, queues and
/// preferences. No microphone, hotkey or real user preference is changed.
enum MixerInputVolumeContract {
    final class DispatchQueue {
        static let main = DispatchQueue(label: "main", qos: .default)
        static var queues: [DispatchQueue] = []
        var work: [() -> Void] = []
        var timedEnqueues = 0
        init(label: String, qos: DispatchQoS) { Self.queues.append(self) }
        func async(execute: @escaping () -> Void) { work.append(execute) }
        func asyncAfter(deadline: DispatchTime, execute: @escaping () -> Void) {
            timedEnqueues += 1
            work.append(execute)
        }
        func sync<T>(execute: () -> T) -> T {
            while !work.isEmpty { run() }
            return execute()
        }
        func run() { if !work.isEmpty { work.removeFirst()() } }
        static func drain() {
            for _ in 0..<100 {
                if queues.allSatisfy({ $0.work.isEmpty }) { return }
                for q in queues { q.run() }
            }
            fatalError("queue did not settle")
        }
    }
    enum AppFeature {
        case mixer, audioPriority, micMute
        static var micMuteAvailable = true
        var isAvailable: Bool {
            switch self {
            case .micMute: return Self.micMuteAvailable
            default: return true
            }
        }
    }
    enum DefaultsKey {
        static let preferredInputDevice = "preferred"
        static let audioPriorityInputEnabled = "audioPriorityInputEnabled"
        static let micMuteActive = "mute"
        static let micMuteReleasePending = "releasePending"
        static let micMuteFollowCallApps = "followCallApps"
        static let micMuteSavedVolumes = "savedVolumes"
        static let micMuteSavedChannelVolumes = "savedChannelVolumes"
        static let micMuteSavedControls = "savedControls"
        static let micMuteProtectedChannels = "protectedChannels"
        static let micMuteManualCheckNeeded = "manualCheckNeeded"
        static let micMuteMutedDevices = "owned"
        static let micMuteShortcutEnabled = "shortcutEnabled"
        static let micMuteShortcut = "shortcut"
    }
    enum Defaults { static func sanitizedPreferredInputDeviceUID(_ s: String?) -> String? { s } }
    enum UserDefaults {
        static let standard = Store()
        final class Store {
            var values: [String: Any] = [:]
            var writtenKeys: [String] = []
            var afterChange: ((String) -> Void)?
            func object(forKey k: String) -> Any? { values[k] }
            func data(forKey k: String) -> Data? { values[k] as? Data }
            func string(forKey k: String) -> String? { values[k] as? String }
            func bool(forKey k: String) -> Bool { values[k] as? Bool ?? false }
            func double(forKey k: String) -> Double { values[k] as? Double ?? 0 }
            func dictionary(forKey k: String) -> [String: Any]? { values[k] as? [String: Any] }
            func stringArray(forKey k: String) -> [String]? { values[k] as? [String] }
            func set(_ v: Any, forKey k: String) {
                values[k] = v
                writtenKeys.append(k)
                afterChange?(k)
            }
            func removeObject(forKey k: String) {
                values[k] = nil
                afterChange?(k)
            }
        }
    }
    final class QuickToolHotkey {
        var onPress: (() -> Void)?
        init(id: Int) {}
        func sync(enabled: Bool, shortcut: GlobalShortcut, storageKey: String) -> Bool { true }
        func unregister() {}
    }
    struct GlobalShortcut {
        static let micMuteDefault = GlobalShortcut()
        static func saved(for key: String, fallback: GlobalShortcut) -> GlobalShortcut { fallback }
    }
    enum QuickToolHUD {
        static var messages: [String] = []
        static var showedFullMessage = false
        static func show(icon: String, message: String, showsFullMessage: Bool = false) {
            messages.append(message)
            showedFullMessage = showsFullMessage
        }
    }
    final class NotchService {
        static let shared = NotchService()
        var showsMicrophone = false
        var microphone: [Bool] = []
        func showMicrophone(muted: Bool) -> Bool {
            guard showsMicrophone else { return false }
            microphone.append(muted)
            return true
        }
        var retractions = 0
        func retractMicrophoneNotice() { retractions += 1 }
        var reactions: [NotchMascotReaction] = []
        func reactMascot(_ reaction: NotchMascotReaction) { reactions.append(reaction) }
    }
    enum L10n {
        static let shared = Strings()
        struct Strings {
            var s: Strings { self }
            let micMutedHUD = "muted"
            let micUnmutedHUD = "unmuted"
            let micMutePartialHUD = "mute partial"
            let micUnmutePartialHUD = "unmute partial"
        }
    }
    struct Key: Hashable {
        let d: UInt32
        let s: UInt32
        let e: UInt32
        let scope: AudioObjectPropertyScope
        init(_ d: UInt32, _ a: AudioObjectPropertyAddress) {
            self.d = d
            s = a.mSelector
            e = a.mElement
            scope = a.mScope
        }
    }
    enum HAL {
        static var levels: [Key: Float] = [:]
        static var minimumGain: [Key: Float] = [:]
        static var readOnly: Set<Key> = []
        static var readFails: Set<Key> = []
        static var writeFails: Set<Key> = []
        static var mute: [UInt32: UInt32] = [:]
        static var muteElements: [Key: UInt32] = [:]
        static var writes: [Key] = []
        private struct ListenerIdentity: Hashable {
            let procedure: UInt
            let client: UnsafeMutableRawPointer?

            init(_ callback: @escaping AudioObjectPropertyListenerProc, _ client: UnsafeMutableRawPointer?) {
                procedure = unsafeBitCast(callback, to: UInt.self)
                self.client = client
            }
        }
        private static var notifications: [Key: [ListenerIdentity: AudioObjectPropertyListenerProc]] = [:]
        static var listeners: Set<Key> { Set(notifications.keys) }
        static var listenerFails = false
        static var ignoreWrites = false
        static var ignoredWrites: Set<Key> = []
        static var devices: [UInt32] = [10]
        static var deviceListReads = 0
        static var streamChannels: [UInt32: [UInt32]] = [:]
        static var streamReadFails = false
        static var afterWrite: (() -> Void)?
        static var beforeControlWrite: ((Key, Double) -> Void)?
        static var afterUIDRead: (() -> Void)?
        /// The audio server's process list: each process, whether it is
        /// recording, and from which devices.
        static var processes: [(object: UInt32, pid: Int32, recording: Bool, devices: [UInt32])] = []
        static var afterProcessListRead: (() -> Void)?
        static var current: UInt32 = 10
        static var uids: [UInt32: String] = [:]
        static var aggregates: Set<UInt32> = []
        static var aggregateMembers: [UInt32: [UInt32]] = [:]
        static var virtual: Set<UInt32> = []
        static var running: Set<UInt32> = []
        static func key(_ d: UInt32, _ e: UInt32 = 0, _ s: UInt32 = kAudioDevicePropertyVolumeScalar,
                        scope: AudioObjectPropertyScope = kAudioDevicePropertyScopeInput)
            -> Key
        {
            Key(
                d,
                AudioObjectPropertyAddress(
                    mSelector: s, mScope: scope, mElement: e))
        }
        static func reset() {
            levels = [:]
            minimumGain = [:]
            readOnly = []
            readFails = []
            writeFails = []
            mute = [:]
            muteElements = [:]
            writes = []
            listenerFails = false
            ignoreWrites = false
            ignoredWrites = []
            devices = [10]
            deviceListReads = 0
            current = 10
            uids = [:]
            aggregates = []
            aggregateMembers = [:]
            virtual = []
            running = []
            streamChannels = [:]
            streamReadFails = false
            afterWrite = nil
            beforeControlWrite = nil
            afterUIDRead = nil
            processes = []
            afterProcessListRead = nil
            UserDefaults.standard.afterChange = nil
            UserDefaults.standard.values = [:]
            AppFeature.micMuteAvailable = true
            relaunchClient()
        }
        static func relaunchClient() {
            notifications.removeAll()
            MicMuteService.shared = MicMuteService()
        }
        static func HasProperty(_ d: UInt32, _ a: UnsafePointer<AudioObjectPropertyAddress>) -> Bool {
            let key = Key(d, a.pointee)
            switch key.s {
            case kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultInputDevice,
                 kAudioHardwarePropertyServiceRestarted:
                return d == AudioObjectID(kAudioObjectSystemObject) && key.e == 0
                    && key.scope == kAudioObjectPropertyScopeGlobal
            case kAudioObjectPropertyControlList, kAudioDevicePropertyDeviceHasChanged,
                 kAudioDevicePropertyDeviceIsRunningSomewhere, kAudioDevicePropertyDeviceIsAlive:
                return devices.contains(d) && key.e == 0 && key.scope == kAudioObjectPropertyScopeGlobal
            case kAudioDevicePropertyStreamConfiguration, kAudioDevicePropertyStreams:
                return devices.contains(d) && key.e == 0 && key.scope == kAudioDevicePropertyScopeInput
            case kAudioAggregateDevicePropertyActiveSubDeviceList:
                return aggregates.contains(d) && key.e == 0 && key.scope == kAudioObjectPropertyScopeGlobal
            case kAudioDevicePropertyMute:
                return muteElements[key] != nil
                    || (key.e == 0 && key.scope == kAudioDevicePropertyScopeInput && mute[d] != nil)
            default:
                return levels[key] != nil
            }
        }
        static func IsPropertySettable(
            _ d: UInt32, _ a: UnsafePointer<AudioObjectPropertyAddress>,
            _ v: UnsafeMutablePointer<DarwinBoolean>
        ) -> OSStatus {
            let key = Key(d, a.pointee)
            v.pointee = DarwinBoolean(!readOnly.contains(key))
            return noErr
        }
        static func GetPropertyDataSize(
            _ d: UInt32, _ a: UnsafePointer<AudioObjectPropertyAddress>, _ q: UInt32,
            _ qp: UnsafeRawPointer?, _ size: UnsafeMutablePointer<UInt32>
        ) -> OSStatus {
            if a.pointee.mSelector == kAudioAggregateDevicePropertyActiveSubDeviceList {
                guard let members = aggregateMembers[d] else { return -1 }
                size.pointee = UInt32(members.count * MemoryLayout<AudioObjectID>.size)
                return noErr
            }
            if a.pointee.mSelector == kAudioDevicePropertyStreams {
                size.pointee = UInt32(MemoryLayout<AudioStreamID>.size)
                return noErr
            }
            if a.pointee.mSelector == kAudioDevicePropertyStreamConfiguration {
                size.pointee = UInt32(
                    MemoryLayout<AudioBufferList>.size + max(0, (streamChannels[d] ?? [2]).count - 1)
                        * MemoryLayout<AudioBuffer>.stride)
                return streamReadFails ? -1 : noErr
            }
            if a.pointee.mSelector == kAudioHardwarePropertyProcessObjectList {
                size.pointee = UInt32(processes.count * 4)
                return noErr
            }
            if a.pointee.mSelector == kAudioProcessPropertyDevices {
                guard a.pointee.mScope == kAudioObjectPropertyScopeInput else { return -1 }
                size.pointee = UInt32((processes.first { $0.object == d }?.devices.count ?? 0) * 4)
                return noErr
            }
            size.pointee =
                a.pointee.mSelector == kAudioHardwarePropertyDevices ? UInt32(devices.count * 4) : 4
            return noErr
        }
        static func GetPropertyData(
            _ d: UInt32, _ a: UnsafePointer<AudioObjectPropertyAddress>, _ q: UInt32,
            _ qp: UnsafeRawPointer?, _ size: UnsafeMutablePointer<UInt32>, _ p: UnsafeMutableRawPointer
        ) -> OSStatus {
            let k = Key(d, a.pointee)
            if readFails.contains(k) { return -1 }
            if let v = levels[k] {
                p.storeBytes(of: v, as: Float.self)
                return noErr
            }
            switch a.pointee.mSelector {
            case kAudioAggregateDevicePropertyActiveSubDeviceList:
                guard let members = aggregateMembers[d] else { return -1 }
                for (i, id) in members.enumerated() {
                    p.storeBytes(of: id, toByteOffset: i * MemoryLayout<AudioObjectID>.size, as: UInt32.self)
                }
            case kAudioDevicePropertyStreamConfiguration:
                if streamReadFails { return -1 }
                let channels = streamChannels[d] ?? [2]
                let list = p.assumingMemoryBound(to: AudioBufferList.self)
                list.pointee.mNumberBuffers = UInt32(channels.count)
                let buffers = UnsafeMutableAudioBufferListPointer(list)
                for (i, n) in channels.enumerated() {
                    buffers[i] = AudioBuffer(mNumberChannels: n, mDataByteSize: 0, mData: nil)
                }
            case kAudioHardwarePropertyDevices:
                deviceListReads += 1
                for (i, v) in devices.enumerated() {
                    p.storeBytes(of: v, toByteOffset: i * 4, as: UInt32.self)
                }
            case kAudioHardwarePropertyDefaultInputDevice: p.storeBytes(of: current, as: UInt32.self)
            case kAudioHardwarePropertyProcessObjectList:
                for (i, process) in processes.enumerated() {
                    p.storeBytes(of: process.object, toByteOffset: i * 4, as: UInt32.self)
                }
                let callback = afterProcessListRead
                afterProcessListRead = nil
                callback?()
            case kAudioProcessPropertyPID:
                guard let process = processes.first(where: { $0.object == d }) else { return -1 }
                p.storeBytes(of: process.pid, as: Int32.self)
            case kAudioProcessPropertyIsRunningInput:
                guard let process = processes.first(where: { $0.object == d }) else { return -1 }
                p.storeBytes(of: UInt32(process.recording ? 1 : 0), as: UInt32.self)
            case kAudioProcessPropertyDevices:
                guard a.pointee.mScope == kAudioObjectPropertyScopeInput,
                      let process = processes.first(where: { $0.object == d }) else { return -1 }
                for (i, device) in process.devices.enumerated() {
                    p.storeBytes(of: device, toByteOffset: i * 4, as: UInt32.self)
                }
            case kAudioDevicePropertyDeviceUID, kAudioObjectPropertyName:
                p.assumingMemoryBound(to: CFString.self).pointee = (uids[d] ?? "device-\(d)") as CFString
                let callback = afterUIDRead
                afterUIDRead = nil
                callback?()
            case kAudioDevicePropertyDeviceIsAlive:
                p.storeBytes(of: UInt32(1), as: UInt32.self)
            case kAudioDevicePropertyDeviceCanBeDefaultDevice:
                p.storeBytes(of: UInt32(1), as: UInt32.self)
            case kAudioDevicePropertyIsHidden: p.storeBytes(of: UInt32(0), as: UInt32.self)
            case kAudioDevicePropertyTransportType:
                if virtual.contains(d) {
                    p.storeBytes(of: kAudioDeviceTransportTypeVirtual, as: UInt32.self)
                } else if aggregates.contains(d) {
                    p.storeBytes(of: kAudioDeviceTransportTypeAggregate, as: UInt32.self)
                } else {
                    return -1
                }
            case kAudioDevicePropertyDeviceIsRunningSomewhere:
                p.storeBytes(of: UInt32(running.contains(d) ? 1 : 0), as: UInt32.self)
            case kAudioDevicePropertyMute:
                guard let v = muteElements[k] ?? (a.pointee.mElement == 0 ? mute[d] : nil) else { return -1 }
                p.storeBytes(of: v, as: UInt32.self)
            default: return -1
            }
            return noErr
        }
        static func SetPropertyData(
            _ d: UInt32, _ a: UnsafePointer<AudioObjectPropertyAddress>, _ q: UInt32,
            _ qp: UnsafeRawPointer?, _ size: UInt32, _ p: UnsafeRawPointer
        ) -> OSStatus {
            let k = Key(d, a.pointee)
            writes.append(k)
            if let beforeControlWrite {
                if k.s == kAudioDevicePropertyMute {
                    beforeControlWrite(k, Double(p.load(as: UInt32.self)))
                } else if levels[k] != nil {
                    beforeControlWrite(k, Double(p.load(as: Float.self)))
                }
            }
            if writeFails.contains(k) { return -1 }
            if ignoreWrites || ignoredWrites.contains(k) { return noErr }
            if a.pointee.mSelector == kAudioHardwarePropertyDefaultInputDevice {
                current = p.load(as: UInt32.self)
                return noErr
            }
            if a.pointee.mSelector == kAudioDevicePropertyMute {
                if muteElements[k] != nil {
                    muteElements[k] = p.load(as: UInt32.self)
                } else if a.pointee.mElement == 0, mute[d] != nil {
                    mute[d] = p.load(as: UInt32.self)
                } else {
                    return -1
                }
                return noErr
            }
            guard levels[k] != nil else { return -1 }
            levels[k] = max(p.load(as: Float.self), minimumGain[k] ?? 0)
            let callback = afterWrite
            afterWrite = nil
            callback?()
            return noErr
        }
        static func AddPropertyListener(
            _ d: UInt32, _ a: UnsafePointer<AudioObjectPropertyAddress>,
            _ cb: @escaping AudioObjectPropertyListenerProc, _ client: UnsafeMutableRawPointer?
        ) -> OSStatus {
            let key = Key(d, a.pointee)
            if listenerFails { return -1 }
            notifications[key, default: [:]][ListenerIdentity(cb, client)] = cb
            return noErr
        }
        @discardableResult
        static func RemovePropertyListener(
            _ d: UInt32, _ a: UnsafePointer<AudioObjectPropertyAddress>,
            _ cb: @escaping AudioObjectPropertyListenerProc, _ client: UnsafeMutableRawPointer?
        ) -> OSStatus {
            let key = Key(d, a.pointee)
            if notifications[key] != nil {
                guard notifications[key]?.removeValue(forKey: ListenerIdentity(cb, client)) != nil
                else { return kAudioHardwareIllegalOperationError }
                if notifications[key]?.isEmpty == true { notifications.removeValue(forKey: key) }
            }
            return noErr
        }
        static func pendingNotification(for key: Key, changes: [Key]? = nil) -> (() -> Void)? {
            guard let callbacks = notifications[key] else { return nil }
            let changed = changes ?? [key]
            guard !changed.isEmpty, changed.allSatisfy({ $0.d == key.d }) else { return nil }
            let addresses = changed.map { AudioObjectPropertyAddress(mSelector: $0.s, mScope: $0.scope, mElement: $0.e) }
            return {
                addresses.withUnsafeBufferPointer { buffer in
                    guard let first = buffer.baseAddress else { return }
                    for (identity, callback) in callbacks {
                        _ = callback(key.d, UInt32(buffer.count), first, identity.client)
                    }
                }
            }
        }
        @discardableResult
        static func notifyIfRegistered(_ key: Key, changes: [Key]? = nil) -> Bool {
            guard let notify = pendingNotification(for: key, changes: changes) else { return false }
            notify()
            return true
        }
        @discardableResult
        static func restartAudioService() -> Bool {
            let reset = key(AudioObjectID(kAudioObjectSystemObject), 0, kAudioHardwarePropertyServiceRestarted,
                            scope: kAudioObjectPropertyScopeGlobal)
            let notify = pendingNotification(for: reset)
            notifications.removeAll()
            notify?()
            return notify != nil
        }
    }
    static func run(_ suite: TestSuite) {
        func check(_ condition: @autoclosure () -> Bool, _ name: String) {
            suite.expect(condition(), name)
        }
        func signal(_ key: Key) {
            check(HAL.notifyIfRegistered(key), "the HAL delivers the registered property notification")
        }
        func near(_ x: Double?, _ y: Double) -> Bool { x.map { abs($0 - y) < 0.0001 } ?? false }
        func silenced(_ device: UInt32) -> Bool { MicMuteSupport.isSilenced(MicMuteService.controls(of: device)) }
        func owed() -> Bool { !MicMuteService.savedDevices.isEmpty }
        func manager() -> AudioInputDeviceManager {
            let m = AudioInputDeviceManager()
            m.start()
            DispatchQueue.drain()
            return m
        }
        HAL.reset()
        HAL.levels[HAL.key(10)] = 0.4
        var m = manager()
        check(near(m.inputVolume, 0.4), "initial discovery publishes gain")
        m.setInputVolume(0.7)
        DispatchQueue.drain()
        check(near(m.inputVolume, 0.7), "normal write and readback")
        HAL.ignoreWrites = true
        m.setInputVolume(0.8)
        DispatchQueue.drain()
        check(near(m.inputVolume, 0.7), "successful ignored write reads back")
        HAL.ignoreWrites = false
        HAL.writeFails.insert(HAL.key(10))
        m.setInputVolume(0.9)
        DispatchQueue.drain()
        check(near(m.inputVolume, 0.7), "failed write reads back")
        m.stop()
        DispatchQueue.drain()
        check(m.inputVolume == nil && HAL.listeners.isEmpty, "stop clears volume and observers")
        HAL.reset()
        HAL.levels[HAL.key(10)] = 0.6
        HAL.readOnly.insert(HAL.key(10))
        m = manager()
        check(m.inputVolume == nil, "read-only gain hidden")
        m.stop()
        for (label, bad) in [("positive infinity", Float.infinity),
                             ("negative infinity", -Float.infinity),
                             ("NaN", Float.nan)] {
            HAL.reset()
            HAL.levels[HAL.key(10)] = bad
            m = manager()
            check(m.inputVolume == nil, "\(label) main gain is hidden")
            m.stop()
            HAL.reset()
            HAL.levels[HAL.key(10, 1)] = 0.4
            HAL.levels[HAL.key(10, 2)] = bad
            m = manager()
            check(m.inputVolume == nil, "\(label) on one channel hides the gain")
            m.stop()
        }
        HAL.reset()
        HAL.levels[HAL.key(10)] = -0.5
        m = manager()
        check(near(m.inputVolume, 0), "negative gain clamps to 0")
        m.stop()
        HAL.reset()
        HAL.levels[HAL.key(10)] = 1.5
        m = manager()
        check(near(m.inputVolume, 1), "gain above 1 clamps to 1")
        m.stop()
        HAL.reset()
        HAL.levels[HAL.key(10, 1)] = 0.2
        HAL.levels[HAL.key(10, 2)] = 0.8
        m = manager()
        check(near(m.inputVolume, 0.5), "channel mean")
        m.setInputVolume(0.6)
        DispatchQueue.drain()
        check(HAL.levels.values.allSatisfy { abs($0 - 0.6) < 0.0001 }, "writes both channels")
        m.stop()
        HAL.reset()
        HAL.levels[HAL.key(10, 0, kAudioHardwareServiceDeviceProperty_VirtualMainVolume)] = 0.5
        HAL.levels[HAL.key(10)] = 0.5
        HAL.levels[HAL.key(10, 1)] = 0.2
        HAL.levels[HAL.key(10, 2)] = 0.8
        m = manager()
        m.setInputVolume(0.6)
        DispatchQueue.drain()
        check(
            HAL.writes.count == 1
                && HAL.writes[0].s == kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            "virtual master preferred and channel balance intact")
        m.stop()
        HAL.reset()
        HAL.levels[HAL.key(10)] = 0.3
        m = manager()
        HAL.devices = [10, 20]
        HAL.current = 20
        m.refreshAndApply()
        m.setInputVolume(0.8)
        DispatchQueue.drain()
        check(
            m.effectiveInputDeviceUID == "device-20" && m.inputVolume == nil,
            "device changes during drag clear unsupported volume")
        m.stop()
        HAL.reset()
        HAL.levels[HAL.key(10)] = 0.4
        m = manager()
        m.scheduleVolumeRefresh(for: 10)
        DispatchQueue.main.run()
        m.halQueue.run()
        m.setInputVolume(0.9)
        DispatchQueue.main.run()
        check(near(m.inputVolume, 0.9), "older volume result cannot undo latest drag")
        DispatchQueue.drain()
        m.stop()
        HAL.reset()
        HAL.levels[HAL.key(10)] = 0.4
        HAL.listenerFails = true
        HAL.ignoreWrites = true
        m = manager()
        m.setInputVolume(0.9)
        DispatchQueue.drain()
        check(near(m.inputVolume, 0.4), "listener failure still reads back ignored writes")
        m.stop()
        HAL.reset()
        HAL.streamChannels[10] = [1, 3]
        for channel: UInt32 in 1...4 { HAL.levels[HAL.key(10, channel)] = 0.5 }
        m = manager()
        m.setInputVolume(0)
        DispatchQueue.drain()
        check(
            near(m.inputVolume, 0) && HAL.levels[HAL.key(10, 3)] == 0 && HAL.levels[HAL.key(10, 4)] == 0,
            "all input channels across multiple streams follow the slider")
        m.stop()
        HAL.reset()
        HAL.levels[HAL.key(10)] = 0.5
        m = manager()
        MicMuteService.shared.setMuted(true)
        DispatchQueue.drain()
        check(
            MicMuteService.shared.isMuted && silenced(10),
            "production mute falls back to zero gain")
        m.setInputVolume(0.8)
        DispatchQueue.drain()
        check(
            silenced(10) && MicMuteService.shared.isMuted,
            "slider preserves the active gain mute")
        MicMuteService.shared.setMuted(false)
        DispatchQueue.drain()
        check(
            !MicMuteService.shared.isMuted && HAL.levels[HAL.key(10)] == 0.5,
            "explicit unmute restores the saved gain")
        m.setInputVolume(0.8)
        DispatchQueue.drain()
        check(near(m.inputVolume, 0.8), "gain remains adjustable after unmute")
        m.stop()
        HAL.reset()
        HAL.levels[HAL.key(10)] = 0.5
        HAL.mute[10] = 0
        m = manager()
        MicMuteService.shared.setMuted(true)
        DispatchQueue.drain()
        m.setInputVolume(0.8)
        DispatchQueue.drain()
        check(silenced(10), "hardware mute switch remains silent after gain gesture")
        m.stop()
        HAL.reset()
        HAL.levels[HAL.key(10)] = 0.5
        m = manager()
        m.setInputVolume(0.8)
        m.stop()
        DispatchQueue.drain()
        check(
            HAL.levels[HAL.key(10)] == 0.5 && m.inputVolume == nil, "stop cancels queued volume writes")

        HAL.reset()
        HAL.levels[HAL.key(10)] = 0.2
        m = manager()
        HAL.devices = [20]
        HAL.current = 20
        HAL.uids[20] = "device-10"
        HAL.levels[HAL.key(20)] = 0.7
        m.refreshAndApply()
        m.halQueue.run()
        m.scheduleVolumeRefresh(for: 10)
        DispatchQueue.main.run()
        DispatchQueue.drain()
        check(
            m.inputDevices.first?.audioObjectID == 20 && near(m.inputVolume, 0.7),
            "same UID reconnect publishes new gain despite old notification")
        m.stop()
        HAL.reset()
        HAL.levels[HAL.key(10)] = 0.2
        m = manager()
        HAL.devices = [20]
        HAL.current = 20
        HAL.levels[HAL.key(20)] = 0.7
        m.refreshAndApply()
        m.halQueue.run()
        m.scheduleVolumeRefresh(for: 10)
        DispatchQueue.main.run()
        DispatchQueue.drain()
        check(
            near(m.inputVolume, 0.7),
            "different UID reconnect publishes new gain despite old notification")
        m.stop()
        HAL.reset()
        HAL.streamChannels[10] = [4]
        HAL.levels[HAL.key(10, 3)] = 0.7
        m = manager()
        check(near(m.inputVolume, 0.7), "gain on channel 3 is discovered")
        m.stop()
        HAL.reset()
        HAL.levels[HAL.key(10, 1)] = 0.5
        HAL.levels[HAL.key(10, 2)] = 0.7
        HAL.readOnly.insert(HAL.key(10, 2))
        m = manager()
        m.setInputVolume(0.4)
        DispatchQueue.drain()
        check(
            HAL.levels[HAL.key(10, 2)] == 0.7 && near(m.inputVolume, 0.4), "read-only channel left intact"
        )
        m.stop()
        HAL.reset()
        HAL.levels[HAL.key(10)] = 0.5
        m = manager()
        m.setInputVolume(-1)
        DispatchQueue.drain()
        check(near(m.inputVolume, 0), "negative volume clamped")
        m.setInputVolume(2)
        DispatchQueue.drain()
        check(near(m.inputVolume, 1), "volume above one clamped")
        m.stop()
        HAL.reset()
        HAL.levels[HAL.key(10)] = 0.5
        m = manager()
        m.scheduleVolumeRefresh(for: 10)
        m.stop()
        DispatchQueue.drain()
        check(m.inputVolume == nil && HAL.listeners.isEmpty, "pending read canceled by stop")
        m.start()
        DispatchQueue.drain()
        check(near(m.inputVolume, 0.5), "restart rediscovers volume")
        m.stop()
        HAL.reset()
        HAL.levels[HAL.key(10)] = 0.5
        m = manager()
        m.setPreferredInputDeviceUID("missing")
        DispatchQueue.drain()
        check(
            m.preferredUnavailable && m.effectiveInputDeviceUID == "device-10"
                && near(m.inputVolume, 0.5), "missing preference uses active input")
        m.setPreferredInputDeviceUID(nil)
        DispatchQueue.drain()
        check(
            !m.preferredUnavailable && near(m.inputVolume, 0.5), "clear missing preference preserves gain"
        )
        m.stop()
        HAL.reset()
        HAL.levels[HAL.key(10)] = 0.5
        m = manager()
        HAL.devices = [10, 20]
        HAL.levels[HAL.key(20)] = 0.8
        m.setPreferredInputDeviceUID("device-20")
        DispatchQueue.drain()
        check(
            HAL.current == 20 && near(m.inputVolume, 0.8), "preferred input selected with its own gain")
        m.stop()
        check(HAL.current == 10, "stop restores original input selection")

        // Audio device priority: a microphone it puts in use becomes the
        // system's own choice, so quitting leaves it there. Only a change made
        // by the saved preferred microphone is undone.
        func priorityManager() -> AudioInputDeviceManager {
            HAL.reset()
            HAL.devices = [10, 20, 30]
            HAL.levels[HAL.key(10)] = 0.5
            HAL.levels[HAL.key(20)] = 0.5
            HAL.levels[HAL.key(30)] = 0.5
            let m = manager()
            m.setInputPriorityActive(true)
            DispatchQueue.drain()
            m.setCurrentInputDeviceUID("device-20")
            DispatchQueue.drain()
            return m
        }
        m = priorityManager()
        check(HAL.current == 20, "a priority pick becomes the system input")
        m.stop()
        check(HAL.current == 20, "quitting keeps the microphone the priority list picked")
        m = priorityManager()
        m.setInputPriorityActive(false)
        DispatchQueue.drain()
        m.stop()
        check(HAL.current == 20, "turning priority off does not make quitting undo its pick")
        m = priorityManager()
        m.setInputPriorityActive(false)
        DispatchQueue.drain()
        m.setPreferredInputDeviceUID("device-30")
        DispatchQueue.drain()
        check(HAL.current == 30, "the saved preferred microphone takes over once priority is off")
        m.stop()
        check(HAL.current == 20, "quitting then goes back to the microphone the priority list picked")

        HAL.reset()
        HAL.levels[HAL.key(10)] = 0.6
        m = manager()
        for _ in 0..<20 { m.scheduleVolumeRefresh(for: 10) }
        DispatchQueue.main.run()
        check(m.halQueue.work.isEmpty, "superseded callback burst does not issue stale read")
        DispatchQueue.drain()
        check(
            near(m.inputVolume, 0.6) && m.halQueue.work.isEmpty,
            "callback burst settles without recurring work")
        m.stop()
        HAL.reset()
        HAL.levels[HAL.key(10)] = 0.6
        HAL.readFails.insert(HAL.key(10))
        m = manager()
        check(m.inputVolume == nil, "unreadable gain hidden")
        m.stop()
        HAL.reset()
        HAL.levels[HAL.key(10, 0, kAudioHardwareServiceDeviceProperty_VirtualMainVolume)] = 0.6
        HAL.levels[HAL.key(10)] = 0.6
        HAL.writeFails.insert(HAL.key(10, 0, kAudioHardwareServiceDeviceProperty_VirtualMainVolume))
        m = manager()
        m.setInputVolume(0.2)
        DispatchQueue.drain()
        check(
            HAL.writes.count == 2 && HAL.levels[HAL.key(10)] == 0.2,
            "failed virtual master falls back to scalar")
        m.stop()

        HAL.reset()
        HAL.levels[HAL.key(10)] = 0.5
        m = manager()
        m.setInputVolume(0.8)
        MicMuteService.shared.setMuted(true)
        DispatchQueue.drain()
        check(
            MicMuteService.shared.isMuted && HAL.levels[HAL.key(10)] == 0,
            "mute requested after a queued adjustment wins")
        m.stop()
        HAL.reset()
        HAL.levels[HAL.key(10)] = 0.5
        m = manager()
        m.setInputVolume(0.8)
        MicMuteService.shared.setMuted(true)
        MicMuteService.shared.halQueue.run()
        DispatchQueue.main.run()
        MicMuteService.shared.setMuted(false)
        MicMuteService.shared.halQueue.run()
        DispatchQueue.main.run()
        DispatchQueue.drain()
        check(
            !MicMuteService.shared.isMuted && HAL.levels[HAL.key(10)] == 0.5,
            "mute and unmute invalidate a drag from before the mute")
        m.stop()
        HAL.reset()
        HAL.levels[HAL.key(10)] = 0.5
        m = manager()
        HAL.afterWrite = { MicMuteService.shared.setMuted(true) }
        m.setInputVolume(0.8)
        DispatchQueue.drain()
        check(
            MicMuteService.shared.isMuted && HAL.levels[HAL.key(10)] == 0,
            "mute serializes after an adjustment already writing")
        m.stop()
        HAL.reset()
        HAL.levels[HAL.key(10)] = 0.5
        m = manager()
        MicMuteService.shared.setMuted(true)
        MicMuteService.shared.syncWithPreferences()
        m.setInputVolume(0.8)
        DispatchQueue.drain()
        check(
            HAL.levels[HAL.key(10)] == 0 && MicMuteService.shared.isMuted,
            "preference sync cannot reopen a pending mute")
        m.stop()
        HAL.reset()
        HAL.levels[HAL.key(10)] = 0.5
        m = manager()
        HAL.writeFails.insert(HAL.key(10))
        MicMuteService.shared.setMuted(true)
        DispatchQueue.drain()
        HAL.writeFails = []
        m.setInputVolume(0.8)
        DispatchQueue.drain()
        check(
            !MicMuteService.shared.isMuted && near(m.inputVolume, 0.8),
            "a failed mute does not permanently disable gain control")
        m.stop()
        HAL.reset()
        HAL.levels[HAL.key(10)] = 0.5
        m = manager()
        m.setInputVolume(0.8)
        m.stop()
        m.start()
        DispatchQueue.drain()
        check(
            HAL.levels[HAL.key(10)] == 0.5 && near(m.inputVolume, 0.5),
            "stop and restart do not revive an old gain adjustment")
        m.stop()
        HAL.reset()
        HAL.levels[HAL.key(10)] = 0.5
        m = manager()
        m.setInputVolume(0.8)
        HAL.current = 20
        HAL.devices = [10, 20]
        HAL.levels[HAL.key(20)] = 0.2
        DispatchQueue.drain()
        check(HAL.writes.isEmpty, "current hardware input overrides an outdated cached selection")
        m.stop()
        HAL.reset()
        HAL.levels[HAL.key(10)] = 0.5
        m = manager()
        m.setInputVolume(0.8)
        HAL.uids[10] = "replacement"
        DispatchQueue.drain()
        check(HAL.writes.isEmpty, "recycled audio object cannot receive an old gain adjustment")
        m.stop()
        HAL.reset()
        HAL.levels[HAL.key(10)] = 0.5
        m = manager()
        m.setInputVolume(0.8)
        m.setPreferredInputDeviceUID("missing")
        DispatchQueue.drain()
        check(
            HAL.writes.isEmpty && near(m.inputVolume, 0.5),
            "a new preference cancels earlier adjustments even if effective input stays the same")
        m.stop()
        HAL.reset()
        HAL.levels[HAL.key(10)] = 0.5
        m = manager()
        m.setInputVolume(.nan)
        m.setInputVolume(.infinity)
        DispatchQueue.drain()
        check(
            HAL.writes.isEmpty && near(m.inputVolume, 0.5),
            "nonfinite gain requests do not write or publish")
        m.stop()
        HAL.reset()
        HAL.levels[HAL.key(10)] = 0.5
        m = manager()
        m.setInputVolume(0.8)
        HAL.afterUIDRead = { m.stop() }
        DispatchQueue.drain()
        check(
            HAL.writes.isEmpty && m.inputVolume == nil,
            "stop during hardware identity validation cancels the pending gain write")
        m.stop()

        HAL.reset()
        HAL.streamChannels[10] = []
        m = manager()
        check(m.inputVolume == nil, "zero input channels expose no gain control")
        m.stop()
        HAL.reset()
        HAL.streamReadFails = true
        HAL.levels[HAL.key(10)] = 0.5
        m = manager()
        m.setInputVolume(0.8)
        DispatchQueue.drain()
        check(near(m.inputVolume, 0.8), "master gain works even if channel discovery fails")
        m.stop()
        HAL.reset()
        HAL.streamReadFails = true
        HAL.levels[HAL.key(10, 1)] = 0.5
        m = manager()
        check(m.inputVolume == nil, "channel discovery failure does not guess channel addresses")
        m.stop()
        HAL.reset()
        HAL.levels[HAL.key(10)] = 0.5
        HAL.readOnly.insert(HAL.key(10))
        HAL.running = [10]
        NotchService.shared.showsMicrophone = true
        NotchService.shared.microphone = []
        NotchService.shared.reactions = []
        NotchService.shared.retractions = 0
        QuickToolHUD.messages = []
        MicMuteService.shared.setMuted(true)
        DispatchQueue.drain()
        check(QuickToolHUD.messages == ["mute partial"]
                && NotchService.shared.microphone.isEmpty
                && NotchService.shared.reactions.isEmpty
                && NotchService.shared.retractions == 1,
              "a wholly refused mute warns and retracts an older island confirmation")
        check(!MicMuteService.shared.isMuted
                && !UserDefaults.standard.bool(forKey: DefaultsKey.micMuteActive)
                && !owed()
                && MicMuteService.shared.inputVolumeToken != nil
                && HAL.levels[HAL.key(10)] == 0.5,
              "a wholly refused mute keeps its state off and the original gain unclaimed")
        HAL.reset()
        HAL.mute[10] = 0
        MicMuteService.shared.setMuted(true)
        DispatchQueue.drain()
        HAL.writeFails.insert(HAL.key(10, 0, kAudioDevicePropertyMute))
        NotchService.shared.microphone = []
        NotchService.shared.reactions = []
        NotchService.shared.retractions = 0
        QuickToolHUD.messages = []
        MicMuteService.shared.setMuted(false)
        DispatchQueue.drain()
        check(QuickToolHUD.messages == ["unmute partial"]
                && NotchService.shared.microphone.isEmpty
                && NotchService.shared.reactions.isEmpty
                && NotchService.shared.retractions == 1,
              "a wholly refused unmute warns without announcing that mute is off")
        check(!MicMuteService.shared.isMuted && !(MicMuteService.shared.warning == .muteUnconfirmed)
                && owed()
                && !UserDefaults.standard.bool(forKey: DefaultsKey.micMuteActive)
                && MicMuteService.shared.inputVolumeToken != nil
                && HAL.mute[10] == 1,
              "a wholly refused manual release keeps the switch owed and the mixer available")
        HAL.writeFails = []
        MicMuteService.shared.setMuted(false)
        DispatchQueue.drain()
        check(!MicMuteService.shared.isMuted && !owed()
                && HAL.mute[10] == 0,
              "retrying a refused unmute releases the device still owned by the app")
        HAL.reset()
        HAL.mute[10] = 0
        MicMuteService.shared.setMuted(true)
        DispatchQueue.drain()
        HAL.mute[10] = 0
        HAL.running = [10]
        HAL.writeFails.insert(HAL.key(10, 0, kAudioDevicePropertyMute))
        NotchService.shared.microphone = []
        NotchService.shared.retractions = 0
        QuickToolHUD.messages = []
        MicMuteService.shared.syncWithPreferences()
        DispatchQueue.drain()
        check(QuickToolHUD.messages.isEmpty && NotchService.shared.microphone.isEmpty
                && NotchService.shared.retractions == 1,
              "a failed background reapply retracts a stale confirmation without repeating the warning")
        NotchService.shared.showsMicrophone = false
        HAL.reset()
        HAL.devices = [10, 20]
        HAL.levels[HAL.key(10)] = 0.5
        HAL.levels[HAL.key(20)] = 0.5
        HAL.readOnly.insert(HAL.key(20))
        HAL.running = [20]
        QuickToolHUD.messages = []
        MicMuteService.shared.setMuted(true)
        DispatchQueue.drain()
        check(
            QuickToolHUD.messages == ["mute partial"] && HAL.levels[HAL.key(20)] == 0.5,
            "a microphone left open is announced instead of a plain mute")
        HAL.reset()
        HAL.devices = [10, 20]
        HAL.mute[10] = 0
        HAL.mute[20] = 0
        QuickToolHUD.messages = []
        MicMuteService.shared.setMuted(true)
        DispatchQueue.drain()
        HAL.writeFails.insert(HAL.key(20, 0, kAudioDevicePropertyMute))
        MicMuteService.shared.setMuted(false)
        DispatchQueue.drain()
        check(
            QuickToolHUD.messages == ["muted", "unmute partial"] && HAL.mute[10] == 0 && HAL.mute[20] == 1,
            "a claimed microphone that stays muted is announced instead of a plain unmute")
        HAL.reset()
        HAL.devices = [10, 20]
        HAL.levels[HAL.key(10)] = 0.5
        HAL.mute[20] = 1
        QuickToolHUD.messages = []
        MicMuteService.shared.setMuted(true)
        DispatchQueue.drain()
        check(
            QuickToolHUD.messages == ["muted"] && silenced(10),
            "every microphone silent, one by the user, still announces a plain mute")
        HAL.reset()
        HAL.devices = [10, 30]
        HAL.levels[HAL.key(10)] = 0.5
        HAL.aggregates = [30]
        HAL.aggregateMembers[30] = [10]
        HAL.running = [30]
        QuickToolHUD.messages = []
        MicMuteService.shared.setMuted(true)
        DispatchQueue.drain()
        check(
            QuickToolHUD.messages == ["muted"] && !(MicMuteService.shared.warning == .muteUnconfirmed)
                && silenced(10),
            "an aggregate with no mute or level of its own does not make the mute partial")
        HAL.reset()
        HAL.devices = [10, 40]
        HAL.levels[HAL.key(10)] = 0.5
        QuickToolHUD.messages = []
        MicMuteService.shared.setMuted(true)
        DispatchQueue.drain()
        check(
            QuickToolHUD.messages == ["mute partial"] && (MicMuteService.shared.warning == .muteUnconfirmed)
                && silenced(10)
                && Array(MicMuteService.savedDevices.keys) == ["device-10"],
            "an idle input without controls warns without being claimed for restoration")
        HAL.reset()
        HAL.levels[HAL.key(10)] = 0.5
        NotchService.shared.showsMicrophone = true
        NotchService.shared.reactions = []
        QuickToolHUD.messages = []
        MicMuteService.shared.setMuted(true)
        DispatchQueue.drain()
        MicMuteService.shared.setMuted(false)
        DispatchQueue.drain()
        check(
            QuickToolHUD.messages.isEmpty && NotchService.shared.microphone == [true, false],
            "with Dynamic Island showing it, the switch reports there instead of a floating confirmation")
        check(NotchService.shared.reactions == [.hush, .perk],
              "the companion hushes as the microphone mutes and perks up as it opens")
        HAL.reset()
        HAL.devices = [10, 20]
        HAL.levels[HAL.key(10)] = 0.5
        HAL.levels[HAL.key(20)] = 0.5
        HAL.readOnly.insert(HAL.key(20))
        HAL.running = [20]
        NotchService.shared.microphone = []
        NotchService.shared.retractions = 0
        QuickToolHUD.messages = []
        MicMuteService.shared.setMuted(true)
        DispatchQueue.drain()
        check(
            QuickToolHUD.messages == ["mute partial"] && NotchService.shared.microphone.isEmpty,
            "a microphone left open keeps its whole warning in the floating confirmation")
        check(NotchService.shared.retractions == 1,
              "a partial result takes back the island notice of the press before it")
        NotchService.shared.showsMicrophone = false
        NotchService.shared.microphone = []
        HAL.reset()
        HAL.levels[HAL.key(10)] = 0.5
        HAL.levels[HAL.key(10, 1)] = 1
        HAL.levels[HAL.key(10, 2)] = 0.6
        MicMuteService.shared.setMuted(true)
        DispatchQueue.drain()
        check(
            MicMuteService.shared.isMuted && HAL.levels[HAL.key(10)] == 0
                && HAL.levels[HAL.key(10, 1)] == 0 && HAL.levels[HAL.key(10, 2)] == 0,
            "a gain mute lowers the main level and every channel")
        MicMuteService.shared.setMuted(false)
        DispatchQueue.drain()
        check(
            HAL.levels[HAL.key(10)] == 0.5 && HAL.levels[HAL.key(10, 1)] == 1
                && HAL.levels[HAL.key(10, 2)] == 0.6,
            "a gain unmute puts back the main level and the balance between channels")
        HAL.reset()
        HAL.levels[HAL.key(10, 1)] = 0.8
        HAL.levels[HAL.key(10, 2)] = 0.4
        MicMuteService.shared.setMuted(true)
        DispatchQueue.drain()
        MicMuteService.shared.setMuted(false)
        DispatchQueue.drain()
        check(
            HAL.levels[HAL.key(10, 1)] == 0.8 && HAL.levels[HAL.key(10, 2)] == 0.4,
            "a device with channel levels only keeps their balance through a gain mute")

        HAL.reset()
        HAL.mute[10] = 1
        HAL.levels[HAL.key(10)] = 0.5
        MicMuteService.shared.setMuted(true)
        DispatchQueue.drain()
        check(HAL.mute[10] == 1 && HAL.levels[HAL.key(10)] == 0,
              "mute also zeros gain when the user already engaged the hardware switch")
        MicMuteService.shared.setMuted(false)
        DispatchQueue.drain()
        check(HAL.mute[10] == 1 && HAL.levels[HAL.key(10)] == 0.5
                && !owed(),
              "unmute preserves the user's pre-existing hardware mute while restoring gain")

        let firstMute = HAL.key(10, 1, kAudioDevicePropertyMute)
        let secondMute = HAL.key(10, 2, kAudioDevicePropertyMute)
        HAL.reset()
        HAL.muteElements = [firstMute: 1, secondMute: 0]
        check(!silenced(10), "one muted channel does not silence the whole input")
        MicMuteService.shared.setMuted(true)
        DispatchQueue.drain()
        check(HAL.muteElements[firstMute] == 1 && HAL.muteElements[secondMute] == 1
                && silenced(10), "channel-only mute closes every input channel")
        MicMuteService.shared.setMuted(false)
        DispatchQueue.drain()
        check(HAL.muteElements[firstMute] == 1 && HAL.muteElements[secondMute] == 0,
              "channel-only unmute preserves independently muted channels")

        HAL.reset()
        HAL.streamChannels[10] = [1]
        HAL.muteElements[firstMute] = 0
        MicMuteService.shared.setMuted(true)
        DispatchQueue.drain()
        check(silenced(10), "a mono input needs no nonexistent second mute switch")
        MicMuteService.shared.setMuted(false)
        DispatchQueue.drain()
        check(HAL.muteElements[firstMute] == 0, "a mono channel mute restores normally")

        HAL.reset()
        HAL.devices = [10, 20]
        HAL.mute[10] = 0
        HAL.levels[HAL.key(10)] = 0.5
        HAL.readOnly.insert(HAL.key(10))
        HAL.levels[HAL.key(20)] = 0.4
        QuickToolHUD.messages = []
        MicMuteService.shared.setMuted(true)
        DispatchQueue.drain()
        check(HAL.mute[10] == 1 && HAL.levels[HAL.key(10)] == 0.5
                && QuickToolHUD.messages == ["mute partial"]
                && MicMuteService.savedDevices["device-10"] != nil,
              "a successful switch with refused gain retains its partial change for restore")
        MicMuteService.shared.setMuted(false)
        DispatchQueue.drain()
        check(HAL.mute[10] == 0 && HAL.levels[HAL.key(20)] == 0.4
                && !owed(),
              "partial mute releases both the changed switch and the other microphone")

        for ignoredControl in [HAL.key(10, 0, kAudioDevicePropertyMute), HAL.key(10)] {
            HAL.reset()
            HAL.mute[10] = 0
            HAL.levels[HAL.key(10)] = 0.5
            MicMuteService.shared.setMuted(true)
            DispatchQueue.drain()
            HAL.ignoredWrites.insert(ignoredControl)
            MicMuteService.shared.setMuted(false)
            DispatchQueue.drain()
            check(!MicMuteService.shared.isMuted && owed()
                    && !(MicMuteService.shared.warning == .muteUnconfirmed)
                    && (HAL.mute[10] == 1 || HAL.levels[HAL.key(10)] == 0),
                  "an ignored restore keeps the obligation while mute enforcement is off")
            HAL.ignoredWrites = []
            MicMuteService.shared.setMuted(false)
            DispatchQueue.drain()
            check(HAL.mute[10] == 0 && HAL.levels[HAL.key(10)] == 0.5
                    && !owed(),
                  "retry restores the original state after an ignored control write")
        }

        HAL.reset()
        HAL.muteElements = [firstMute: 0, secondMute: 0]
        MicMuteService.shared.setMuted(true)
        DispatchQueue.drain()
        HAL.writeFails.insert(secondMute)
        MicMuteService.shared.setMuted(false)
        DispatchQueue.drain()
        check(HAL.muteElements[firstMute] == 0 && HAL.muteElements[secondMute] == 1
                && owed(),
              "a later channel failure cannot be hidden by an earlier successful unmute")
        HAL.writeFails = []
        MicMuteService.shared.setMuted(false)
        DispatchQueue.drain()
        check(HAL.muteElements[secondMute] == 0 && !owed(),
              "a later channel can be restored on retry without losing its snapshot")

        HAL.reset()
        HAL.mute[10] = 0
        HAL.levels[HAL.key(10)] = 0.5
        MicMuteService.shared.setMuted(true)
        DispatchQueue.drain()
        HAL.readFails.insert(HAL.key(10))
        MicMuteService.shared.setMuted(false)
        DispatchQueue.drain()
        check(HAL.levels[HAL.key(10)] == 0.5 && HAL.mute[10] == 0 && owed()
                && MicMuteService.shared.warning == .restoreUnconfirmed,
              "an unreadable volume is restored blind and stays owed until it reads back")
        HAL.readFails = []
        MicMuteService.shared.setMuted(false)
        DispatchQueue.drain()
        check(HAL.levels[HAL.key(10)] == 0.5 && HAL.mute[10] == 0
                && !owed(),
              "the original volume returns once the property can be read again")

        HAL.reset()
        HAL.mute[10] = 0
        HAL.levels[HAL.key(10)] = 0.5
        HAL.levels[HAL.key(10, 1)] = 0
        HAL.levels[HAL.key(10, 2)] = 0.6
        MicMuteService.shared.setMuted(true)
        DispatchQueue.drain()
        HAL.relaunchClient()
        MicMuteService.shared.syncWithPreferences()
        DispatchQueue.drain()
        MicMuteService.shared.setMuted(false)
        DispatchQueue.drain()
        check(HAL.levels[HAL.key(10)] == 0.5 && HAL.levels[HAL.key(10, 1)] == 0
                && HAL.levels[HAL.key(10, 2)] == 0.6 && HAL.mute[10] == 0,
              "the exact zero channel and other levels survive a relaunch while muted")

        HAL.reset()
        HAL.streamChannels[10] = [4]
        for channel in 1...4 { HAL.levels[HAL.key(10, UInt32(channel))] = Float(channel) / 10 }
        MicMuteService.shared.setMuted(true)
        DispatchQueue.drain()
        let raisedChannel = HAL.key(10, 3)
        check(HAL.listeners.contains(raisedChannel), "mute watches channels beyond the stereo pair")
        HAL.levels[raisedChannel] = 0.9
        signal(raisedChannel)
        DispatchQueue.drain()
        check(HAL.levels[raisedChannel] == 0 && silenced(10),
              "a listener reasserts mute when a later channel rises while the first stays at zero")
        MicMuteService.shared.setMuted(false)
        DispatchQueue.drain()
        check((1...4).allSatisfy { HAL.levels[HAL.key(10, UInt32($0))] == Float($0) / 10 },
              "reapplying an external gain change preserves every original channel level")

        HAL.reset()
        let virtualMain = HAL.key(10, 0, kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        HAL.levels[virtualMain] = 0.5
        HAL.levels[HAL.key(10, 1)] = 0
        HAL.levels[HAL.key(10, 2)] = 0.5
        HAL.afterWrite = {
            HAL.levels[HAL.key(10, 1)] = 0
            HAL.levels[HAL.key(10, 2)] = 0
        }
        MicMuteService.shared.setMuted(true)
        DispatchQueue.drain()
        MicMuteService.shared.setMuted(false)
        DispatchQueue.drain()
        check(HAL.levels[virtualMain] == 0.5 && HAL.levels[HAL.key(10, 1)] == 0
                && HAL.levels[HAL.key(10, 2)] == 0.5,
              "channel snapshots precede the virtual master write that also changes their levels")

        HAL.reset()
        HAL.mute[10] = 0
        HAL.levels[HAL.key(10)] = 0.5
        MicMuteService.shared.setMuted(true)
        DispatchQueue.drain()
        HAL.devices = []
        MicMuteService.shared.setMuted(false)
        DispatchQueue.drain()
        check(!MicMuteService.shared.isMuted && owed(),
              "an unplugged microphone keeps its control snapshot after mute is switched off")
        HAL.devices = [20]
        HAL.uids[20] = "device-10"
        HAL.mute[20] = 1
        HAL.levels[HAL.key(20)] = 0
        MicMuteService.shared.reapply()
        DispatchQueue.drain()
        check(HAL.mute[20] == 0 && HAL.levels[HAL.key(20)] == 0.5
                && !owed(),
              "a returning device restores by stable uid even after its audio object id changes")

        HAL.reset()
        HAL.levels[HAL.key(10)] = 0.5
        MicMuteService.shared.setMuted(true)
        DispatchQueue.drain()
        HAL.devices = []
        AppFeature.micMuteAvailable = false
        MicMuteService.shared.syncWithPreferences()
        DispatchQueue.drain()
        let system = AudioObjectID(kAudioObjectSystemObject)
        let devicesChanged = HAL.key(system, 0, kAudioHardwarePropertyDevices, scope: kAudioObjectPropertyScopeGlobal)
        check(HAL.listeners.contains(devicesChanged),
              "disabling mic mute keeps device discovery until an unplugged microphone is restored")
        HAL.devices = [10]
        signal(devicesChanged)
        DispatchQueue.drain()
        check(HAL.levels[HAL.key(10)] == 0.5 && !owed() && HAL.listeners.isEmpty,
              "a claimed microphone regains its volume on reconnection with the feature disabled")

        HAL.reset()
        HAL.mute[10] = 1
        HAL.levels[HAL.key(10)] = 0.5
        MicMuteService.shared.setMuted(true)
        DispatchQueue.drain()
        AppFeature.micMuteAvailable = false
        MicMuteService.shared.syncWithPreferences()
        DispatchQueue.drain()
        check(!MicMuteService.shared.isMuted && !owed()
                && HAL.mute[10] == 1 && HAL.levels[HAL.key(10)] == 0.5 && HAL.listeners.isEmpty,
              "disabling the feature restores only its own changes and removes all listeners")


        HAL.reset()
        HAL.mute[10] = 0
        HAL.levels[HAL.key(10)] = 0.5
        MicMuteService.shared.setMuted(true)
        MicMuteService.shared.unmuteForTeardown()
        DispatchQueue.drain()
        check(HAL.mute[10] == 0 && HAL.levels[HAL.key(10)] == 0.5
                && !owed() && HAL.listeners.isEmpty,
              "teardown drains an in-flight combined mute and restores its exact controls")




        HAL.reset()
        HAL.levels[HAL.key(10)] = 0.5
        MicMuteService.shared.setMuted(true)
        DispatchQueue.drain()
        HAL.levels[HAL.key(10)] = 0.5
        HAL.afterWrite = { HAL.levels[HAL.key(10)] = 0.5 }
        signal(HAL.key(10))
        DispatchQueue.drain()
        check(HAL.listeners.contains(HAL.key(10)),
              "a gain raised again right after the re-mute keeps the microphone watched")

        HAL.reset()
        HAL.levels[HAL.key(10)] = 0.5
        MicMuteService.shared.setMuted(true)
        DispatchQueue.drain()
        let gain = HAL.key(10)
        let sweepsBefore = HAL.deviceListReads
        UserDefaults.standard.writtenKeys = []
        for _ in 0..<5 {
            signal(gain)
        }
        DispatchQueue.drain()
        check(HAL.deviceListReads == sweepsBefore + 1,
              "a burst of device changes is answered by one sweep")
        check(UserDefaults.standard.writtenKeys.isEmpty,
              "a re-assert that finds everything muted writes no preferences")
        let service = MicMuteService.shared
        service.nextControlReapply = 0 // Past the echo throttle of the burst above.
        let timersBefore = DispatchQueue.main.timedEnqueues
        HAL.levels[HAL.key(10)] = 0.5
        signal(gain)
        DispatchQueue.main.run()
        check(DispatchQueue.main.timedEnqueues == timersBefore && service.halQueue.work.count == 1,
              "the first callback queues an audio sweep immediately, without a mute delay")
        let firstSweep = HAL.deviceListReads
        // Let main handle each arrival separately while the audio queue is busy.
        for _ in 0..<8 {
            signal(gain)
            DispatchQueue.main.run()
        }
        check(HAL.deviceListReads == firstSweep && service.halQueue.work.count == 1,
              "a busy audio queue never accumulates additional listener sweeps")
        service.halQueue.run()
        HAL.levels[HAL.key(10)] = 0.75
        DispatchQueue.drain()
        check(HAL.deviceListReads == firstSweep + 2 && HAL.levels[HAL.key(10)] == 0,
              "the busy sweep and one trailing sweep cover changes the busy sweep missed")

        HAL.writeFails.insert(HAL.key(10))
        QuickToolHUD.messages = []
        signal(gain)
        service.setMuted(false)
        DispatchQueue.main.run()
        service.syncWithPreferences()
        DispatchQueue.drain()
        check(QuickToolHUD.messages == ["unmute partial"] && !service.isMuted && owed(),
              "an older device notification or preference sync cannot hide a failed manual unmute")
        HAL.writeFails = []
        service.setMuted(false)
        DispatchQueue.drain()
        check(!service.isMuted && HAL.levels[HAL.key(10)] == 0.5,
              "a later manual retry restores the original input gain")

        HAL.reset()
        let stopped = MicMuteService.shared
        HAL.levels[HAL.key(10)] = 0.65
        HAL.mute[20] = 1
        HAL.devices = [10, 20]
        stopped.toggle()
        stopped.toggle()
        check(!stopped.muteRequested, "a second toggle cancels a mute that is still on the audio queue")
        QuickToolHUD.messages = []
        stopped.halQueue.run() // The queued mute starts following device changes.
        signal(devicesChanged)
        stopped.unmuteForTeardown()
        check(stopped.halQueue.work.isEmpty && HAL.levels[HAL.key(10)] == 0.65 && HAL.mute[20] == 1,
              "teardown drains a queued mute and unmute without opening a user-muted input")
        DispatchQueue.drain()
        check(HAL.listeners.isEmpty && !stopped.isMuted && QuickToolHUD.messages.isEmpty,
              "old callbacks cannot publish, remute or reinstall listeners after teardown")

        HAL.reset()
        let removed = MicMuteService.shared
        HAL.levels[HAL.key(10)] = 0.6
        removed.setMuted(true)
        DispatchQueue.drain()
        let lateDeviceChange = HAL.pendingNotification(for: devicesChanged)
        check(lateDeviceChange != nil, "the HAL retained the device-list delivery before teardown")
        HAL.devices = []
        removed.unmuteForTeardown()
        lateDeviceChange?()
        DispatchQueue.drain()
        check(owed() && HAL.listeners.isEmpty,
              "a late HAL callback for an absent claim cannot reinstall listeners after teardown")

        // Deliver a topology callback before the manual sweep, and change the
        // device list after that sweep but before it can publish on main.
        for mute in [true, false] {
            HAL.reset()
            HAL.levels[HAL.key(10)] = 0.5
            HAL.levels[HAL.key(20)] = 0.75
            let pending = MicMuteService.shared
            if !mute {
                HAL.devices = [10, 20]
                pending.setMuted(true)
                DispatchQueue.drain()
                HAL.devices = [10]
            }
            pending.setMuted(mute)
            HAL.notifyIfRegistered(devicesChanged)
            DispatchQueue.main.run()
            check(UserDefaults.standard.bool(forKey: DefaultsKey.micMuteActive) == mute
                    && pending.halQueue.work.count == 1,
                  "a device change during a manual request queues no sweep for the old state")
            pending.halQueue.run()
            HAL.devices = [10, 20]
            signal(devicesChanged)
            DispatchQueue.drain()
            check(pending.isMuted == mute
                    && UserDefaults.standard.bool(forKey: DefaultsKey.micMuteActive) == mute
                    && HAL.levels[HAL.key(10)] == (mute ? 0 : 0.5)
                    && HAL.levels[HAL.key(20)] == (mute ? 0 : 0.75),
                  "the requested mute or unmute reaches a device that arrives before publication")
        }

        runMuteBehaviourTests(suite)
    }

    private static func runMuteBehaviourTests(_ suite: TestSuite) {
        func check(_ condition: @autoclosure () -> Bool, _ name: String) { suite.expect(condition(), name) }
        func owed() -> Bool { !MicMuteService.savedDevices.isEmpty }
        func signal(_ key: Key) {
            check(HAL.notifyIfRegistered(key), "the HAL delivers the registered property notification")
            DispatchQueue.drain()
        }
        let system = AudioObjectID(kAudioObjectSystemObject)
        let devicesChanged = HAL.key(system, 0, kAudioHardwarePropertyDevices, scope: kAudioObjectPropertyScopeGlobal)
        let defaultInput = HAL.key(system, 0, kAudioHardwarePropertyDefaultInputDevice, scope: kAudioObjectPropertyScopeGlobal)
        let switch10 = HAL.key(10, 0, kAudioDevicePropertyMute)
        func mute() {
            MicMuteService.shared.setMuted(true)
            DispatchQueue.drain()
            MicMuteService.shared.nextControlReapply = 0
        }

        // A call app's own unmute button, with the option on, releases every microphone.
        for (follow, recording) in [(true, true), (false, true), (true, false)] {
            HAL.reset()
            HAL.devices = [10, 20]
            HAL.mute[10] = 0
            HAL.levels[HAL.key(10)] = 0.5
            HAL.levels[HAL.key(20)] = 0.7
            UserDefaults.standard.set(follow, forKey: DefaultsKey.micMuteFollowCallApps)
            HAL.processes = [(object: 90, pid: 4242, recording: recording, devices: [10])]
            mute()
            QuickToolHUD.messages = []
            HAL.mute[10] = 0
            signal(switch10)
            let released = follow && recording
            check(MicMuteService.shared.isMuted == !released
                    && !UserDefaults.standard.bool(forKey: DefaultsKey.micMuteActive) == released
                    && HAL.mute[10] == (released ? 0 : 1) && HAL.levels[HAL.key(10)] == (released ? 0.5 : 0)
                    && HAL.levels[HAL.key(20)] == (released ? 0.7 : 0)
                    && QuickToolHUD.messages == (released ? ["unmuted"] : []),
                  released ? "a call app's unmute releases every microphone and says so"
                      : "without the option or a recording app, a reopened microphone is muted again")
            if released {
                check(HAL.listeners.isEmpty && !owed(), "a followed call unmute leaves nothing owed or watched")
            }
        }
        HAL.reset()
        UserDefaults.standard.set(true, forKey: DefaultsKey.micMuteFollowCallApps)
        HAL.processes = [(object: 90, pid: 4242, recording: true, devices: [10])]
        HAL.levels[HAL.key(10)] = 0.5
        HAL.minimumGain[HAL.key(10)] = 0.005
        mute()
        signal(HAL.key(10))
        check(MicMuteService.shared.isMuted, "a driver's tiny rebound after the zero is not a call's unmute")

        // Muted at quit, still muted at launch, and a new device joins it.
        HAL.reset()
        HAL.levels[HAL.key(10)] = 0.5
        mute()
        HAL.relaunchClient()
        MicMuteService.shared.syncWithPreferences()
        check(MicMuteService.shared.isMuted, "a mute saved at quit shows as soon as the app starts")
        DispatchQueue.drain()
        HAL.devices = [10, 20]
        HAL.levels[HAL.key(20)] = 0.3
        signal(devicesChanged)
        check(HAL.levels[HAL.key(20)] == 0 && MicMuteService.shared.warning == nil,
              "a device plugged in after a relaunch joins the saved mute")
        HAL.current = 20
        HAL.levels[HAL.key(20)] = 0.6
        signal(defaultInput)
        check(HAL.levels[HAL.key(20)] == 0, "a change of default input re-applies the mute")
        MicMuteService.shared.setMuted(false)
        DispatchQueue.drain()
        check(HAL.levels[HAL.key(10)] == 0.5 && HAL.levels[HAL.key(20)] == 0.3 && !owed() && HAL.listeners.isEmpty,
              "unmute gives each device the level it had before it was muted")

        // Upgrading from Bento 3.6.8 while muted.
        HAL.reset()
        HAL.devices = [10]
        HAL.mute[10] = 1
        HAL.levels[HAL.key(10)] = 0
        let master = "\(kAudioDevicePropertyVolumeScalar):0"
        let mainSwitch = "\(kAudioDevicePropertyMute):0"
        let legacy: [String: Any] = [
            DefaultsKey.micMuteActive: true,
            DefaultsKey.micMuteReleasePending: "6B9C1E52-0F0A-4C1B-9E55-3A7D7A1F0C11",
            DefaultsKey.micMuteMutedDevices: ["device-10", "headset"],
            DefaultsKey.micMuteSavedControls: ["device-10": [master: 0.62, mainSwitch: 0.0], "headset": [master: 0.4]],
            DefaultsKey.micMuteSavedVolumes: ["device-10": 0.62, "headset": 0.4],
            DefaultsKey.micMuteSavedChannelVolumes: ["device-10": ["1": 0.62]],
            DefaultsKey.micMuteProtectedChannels: ["device-10": [1]],
            DefaultsKey.micMuteManualCheckNeeded: false,
        ]
        UserDefaults.standard.values = legacy
        HAL.relaunchClient()
        MicMuteService.shared.syncWithPreferences()
        DispatchQueue.drain()
        let leftovers = [DefaultsKey.micMuteReleasePending, DefaultsKey.micMuteMutedDevices, DefaultsKey.micMuteSavedVolumes,
                         DefaultsKey.micMuteSavedChannelVolumes, DefaultsKey.micMuteProtectedChannels,
                         DefaultsKey.micMuteManualCheckNeeded].filter { UserDefaults.standard.values[$0] != nil }
        check(MicMuteService.shared.isMuted && HAL.levels[HAL.key(10)] == 0 && leftovers.isEmpty,
              "a 3.6.8 mute is still on after the upgrade, and its old bookkeeping is gone")
        MicMuteService.shared.setMuted(false)
        DispatchQueue.drain()
        check(HAL.levels[HAL.key(10)] == 0.62 && HAL.mute[10] == 0
                && MicMuteService.savedDevices == ["headset": [master: 0.4]],
              "unmuting after the upgrade gives the microphone back, and an unplugged headset stays owed")
        HAL.devices = [10, 30]
        HAL.uids[30] = "headset"
        HAL.levels[HAL.key(30)] = 0
        signal(devicesChanged)
        check(HAL.levels[HAL.key(30)] == 0.4 && !owed() && MicMuteService.shared.warning == nil,
              "the headset muted by 3.6.8 gets its level back when it returns")
        HAL.reset()
        UserDefaults.standard.values = legacy.merging([DefaultsKey.micMuteSavedControls:
            ["device-10": [master: 0.62], "": "6B9C1E52-0F0A-4C1B-9E55-3A7D7A1F0C11"]]) { $1 }
        HAL.levels[HAL.key(10)] = 0
        HAL.relaunchClient()
        MicMuteService.shared.syncWithPreferences()
        DispatchQueue.drain()
        check(!MicMuteService.shared.isMuted && HAL.levels[HAL.key(10)] == 0.62 && !owed(),
              "a release 3.6.8 had accepted finishes on the next launch")

        // Drivers that answer writes with notifications cannot make the mute loop.
        HAL.reset()
        HAL.levels[HAL.key(10)] = 0.5
        HAL.ignoredWrites = [HAL.key(10)]
        mute()
        let refusedWrites = HAL.writes.count
        for _ in 0..<5 {
            MicMuteService.shared.nextControlReapply = 0
            signal(HAL.key(10))
        }
        check(HAL.writes.count == refusedWrites && MicMuteService.shared.warning == .muteUnconfirmed,
              "a control that refuses its write is not written again until it moves")
        HAL.ignoredWrites = []
        HAL.levels[HAL.key(10)] = 0.8
        signal(HAL.key(10))
        check(HAL.levels[HAL.key(10)] == 0 && MicMuteService.shared.warning == nil,
              "once that control moves, it is muted again")
        HAL.reset()
        HAL.virtual = [10]
        HAL.levels[HAL.key(10)] = 1
        mute()
        for _ in 0..<5 {
            HAL.levels[HAL.key(10)] = 1
            MicMuteService.shared.nextControlReapply = 0
            signal(HAL.key(10))
        }
        check(HAL.writes.filter { $0 == HAL.key(10) }.count == 1,
              "an idle virtual input that resets its level after each write is not chased")
        HAL.running = [10]
        signal(HAL.key(10, 0, kAudioDevicePropertyDeviceIsRunningSomewhere, scope: kAudioObjectPropertyScopeGlobal))
        check(HAL.levels[HAL.key(10)] == 0, "the virtual input is muted again once something records from it")

        // A level the user sets while an older one is still owed replaces it.
        HAL.reset()
        HAL.mute[10] = 0
        HAL.levels[HAL.key(10)] = 0.5
        let m = AudioInputDeviceManager()
        m.start()
        DispatchQueue.drain()
        mute()
        HAL.writeFails = [switch10, HAL.key(10)]
        MicMuteService.shared.setMuted(false)
        DispatchQueue.drain()
        check(owed() && MicMuteService.shared.warning == .restoreUnconfirmed, "a refused restore stays owed")
        HAL.writeFails = []
        m.refreshAndApply()
        DispatchQueue.drain()
        m.setInputVolume(0.3)
        DispatchQueue.drain()
        check(HAL.levels[HAL.key(10)] == 0.3 && MicMuteService.savedDevices["device-10"] == [mainSwitch: 0],
              "the user's own level replaces the owed one, while the switch is still owed")
        MicMuteService.shared.setMuted(false)
        DispatchQueue.drain()
        check(HAL.levels[HAL.key(10)] == 0.3 && HAL.mute[10] == 0 && !owed() && MicMuteService.shared.warning == nil,
              "the next restore opens the switch and keeps the user's level")
        m.stop()

        // A restarted audio server drops every registration.
        HAL.reset()
        HAL.levels[HAL.key(10)] = 0.5
        mute()
        check(HAL.restartAudioService(), "the restart is delivered")
        DispatchQueue.drain()
        check(HAL.listeners.contains(devicesChanged) && HAL.listeners.contains(HAL.key(10)),
              "after the audio server restarts, the mute follows devices and levels again")
        HAL.levels[HAL.key(10)] = 0.4
        MicMuteService.shared.nextControlReapply = 0
        signal(HAL.key(10))
        check(HAL.levels[HAL.key(10)] == 0, "a level raised after the restart is muted again")
    }
}
