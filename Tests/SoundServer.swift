// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import CoreAudio
import Foundation

/// A made-up sound server that answers through `AudioPort` instead of Core
/// Audio. No device, tap or setting of this Mac is touched.
final class SoundServer {
    /// The channels of each stream, as a stream configuration tells them.
    struct Channels { var counts: [Int] }

    private let lock = NSRecursiveLock()
    private var listeners: [(property: AudioProperty, callback: AudioObjectPropertyListenerProc, client: UnsafeMutableRawPointer?)] = []

    private var held: [AudioProperty: Any] = [:]

    /// What each property holds. A property without a value does not exist.
    /// Watches read on queues of their own while a test changes this.
    var values: [AudioProperty: Any] {
        get { lock.withLock { held } }
        _modify {
            lock.lock()
            defer { lock.unlock() }
            yield &held
        }
    }
    var readOnly: Set<AudioProperty> = []
    var refusesListening: (AudioProperty) -> Bool = { _ in false }
    var removalStatus: (AudioProperty) -> OSStatus = { _ in noErr }
    /// Runs once a listener is in, before whoever added it hears so.
    var onListen: ((AudioProperty) -> Void)?
    /// Runs after the answer was taken and before it is given.
    var onRead: ((AudioProperty) -> Void)?
    private var reads: [AudioProperty] = []
    private var removals: [AudioProperty] = []
    private(set) var writes: [(property: AudioProperty, value: Any)] = []

    var listened: [AudioProperty] { lock.withLock { listeners.map(\.property) } }
    var removalAttempts: [AudioProperty] { lock.withLock { removals } }
    func readCount(_ property: AudioProperty? = nil) -> Int {
        lock.withLock { reads.filter { property == nil || $0 == property }.count }
    }

    /// Answers every test that did not ask for a server of its own, so none
    /// reaches the audio system of this Mac.
    static let silent = SoundServer()

    func forgetReads() { lock.withLock { reads = [] } }

    static func use(_ body: (SoundServer) -> Void) {
        let saved = AudioPort.current
        let server = SoundServer()
        AudioPort.current = server.port
        defer {
            settle()
            AudioPort.current = saved
        }
        body(server)
    }

    /// Dropped listeners are taken out on a queue of their own.
    static func settle() { AudioListeners.removals.waitUntilAllOperationsAreFinished() }

    /// Tells every listener of `property` that it changed.
    func announce(_ property: AudioProperty) {
        for listener in lock.withLock({ listeners.filter { $0.property == property } }) {
            var address = property.address
            _ = listener.callback(property.object, 1, &address, listener.client)
        }
    }

    var port: AudioPort {
        var port = AudioPort()
        port.has = { [unowned self] property in lock.withLock { values[property] != nil } }
        port.canSet = { [unowned self] property in !readOnly.contains(property) }
        port.size = { [unowned self] property in lock.withLock { values[property] }.map(Self.size) }
        port.read = { [unowned self] property, key, buffer in
            let value = lock.withLock {
                reads.append(property)
                return key.map { find(property.selector, $0) } ?? values[property]
            }
            onRead?(property)
            return value.map { Self.store($0, in: buffer) }
        }
        port.write = { [unowned self] property, bytes in
            lock.withLock {
                let value: Any
                switch values[property] {
                case is UInt32: value = bytes.load(as: UInt32.self)
                case is Float32: value = bytes.load(as: Float32.self)
                default: return kAudioHardwareUnknownPropertyError
                }
                writes.append((property, value))
                values[property] = value
                return noErr
            }
        }
        port.listen = { [unowned self] property, callback, client in
            guard !refusesListening(property) else { return kAudioHardwareUnspecifiedError }
            lock.withLock { listeners.append((property, callback, client)) }
            onListen?(property)
            return noErr
        }
        // Dropped listeners can outlive the test that made them.
        port.stopListening = { [self] property, _, client in
            lock.withLock {
                removals.append(property)
                let status = removalStatus(property)
                if status == noErr || status == kAudioHardwareBadObjectError {
                    listeners.removeAll { $0.property == property && $0.client == client }
                }
                return status
            }
        }
        return port
    }

    /// The device with a UID, or the process with a PID.
    private func find(_ selector: AudioObjectPropertySelector, _ key: UnsafeRawBufferPointer) -> Any {
        let uid = selector == kAudioHardwarePropertyTranslateUIDToDevice
            ? key.load(as: Unmanaged<CFString>.self).takeUnretainedValue() as String : nil
        let found = values.first { property, value in
            uid.map { property.selector == kAudioDevicePropertyDeviceUID && value as? String == $0 }
                ?? (property.selector == kAudioProcessPropertyPID && value as? pid_t == key.load(as: pid_t.self))
        }
        return found?.key.object ?? AudioObjectID(kAudioObjectUnknown)
    }

    private static func size(_ value: Any) -> Int {
        switch value {
        case let channels as Channels:
            MemoryLayout<AudioBufferList>.size + (channels.counts.count - 1) * MemoryLayout<AudioBuffer>.stride
        case let objects as [AudioObjectID]: objects.count * MemoryLayout<AudioObjectID>.size
        case is AudioStreamBasicDescription: MemoryLayout<AudioStreamBasicDescription>.size
        case is Float64, is String, is [String]: 8
        default: 4
        }
    }

    private static func store(_ value: Any, in buffer: UnsafeMutableRawBufferPointer) -> Int {
        func put<Value>(_ value: Value) { buffer.storeBytes(of: value, as: Value.self) }
        switch value {
        case let channels as Channels:
            let list = buffer.baseAddress!.assumingMemoryBound(to: AudioBufferList.self)
            list.pointee.mNumberBuffers = UInt32(channels.counts.count)
            for (index, count) in channels.counts.enumerated() {
                UnsafeMutableAudioBufferListPointer(list)[index] =
                    AudioBuffer(mNumberChannels: UInt32(count), mDataByteSize: 0, mData: nil)
            }
        case let objects as [AudioObjectID]: objects.withUnsafeBytes { buffer.copyMemory(from: $0) }
        case let format as AudioStreamBasicDescription: put(format)
        case let number as Float64: put(number)
        case let number as Float32: put(number)
        case let number as pid_t: put(number)
        case let number as UInt32: put(number)
        case let text as String: put(Unmanaged.passRetained(text as CFString))
        case let texts as [String]: put(Unmanaged.passRetained(texts as CFArray))
        default: preconditionFailure("no way to store \(value)")
        }
        return size(value)
    }
}
