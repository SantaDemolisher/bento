// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import CoreAudio
import Foundation

/// The questions Bento asks the Mac's sound server. Tests swap in a made-up one.
struct AudioPort {
    static var current = AudioPort()

    var has: (AudioProperty) -> Bool = { property in
        var address = property.address
        return AudioObjectHasProperty(property.object, &address)
    }
    var canSet: (AudioProperty) -> Bool = { property in
        var address = property.address, settable = DarwinBoolean(false)
        return AudioObjectIsPropertySettable(property.object, &address, &settable) == noErr && settable.boolValue
    }
    /// How many bytes the answer takes, nil when the server refuses.
    var size: (AudioProperty) -> Int? = { property in
        var address = property.address, size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(property.object, &address, 0, nil, &size) == noErr ? Int(size) : nil
    }
    /// Fills the buffer, for the thing asked about when there is one, and
    /// answers how many bytes were written, nil when the server refuses.
    var read: (AudioProperty, UnsafeRawBufferPointer?, UnsafeMutableRawBufferPointer) -> Int? = {
        guard let buffer = $2.baseAddress else { return nil }
        var address = $0.address, size = UInt32($2.count)
        return AudioObjectGetPropertyData($0.object, &address, UInt32($1?.count ?? 0), $1?.baseAddress,
                                          &size, buffer) == noErr ? Int(size) : nil
    }
    var write: (AudioProperty, UnsafeRawBufferPointer) -> OSStatus = {
        guard let value = $1.baseAddress else { return kAudioHardwareBadPropertySizeError }
        var address = $0.address
        return AudioObjectSetPropertyData($0.object, &address, 0, nil, UInt32($1.count), value)
    }
    typealias Listening = (AudioProperty, @escaping AudioObjectPropertyListenerProc, UnsafeMutableRawPointer?) -> OSStatus
    var listen: Listening = {
        var address = $0.address
        return AudioObjectAddPropertyListener($0.object, &address, $1, $2)
    }
    var stopListening: Listening = {
        var address = $0.address
        return AudioObjectRemovePropertyListener($0.object, &address, $1, $2)
    }
}

/// One property of one Core Audio object: a device, a stream, a process, a tap or the server itself.
struct AudioProperty: Hashable {
    static let server = AudioObjectID(kAudioObjectSystemObject)

    let object: AudioObjectID
    let selector: AudioObjectPropertySelector
    let scope: AudioObjectPropertyScope
    let element: AudioObjectPropertyElement

    init(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
         _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
         element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) {
        (self.object, self.selector, self.scope, self.element) = (object, selector, scope, element)
    }

    var address: AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }
    var exists: Bool { AudioPort.current.has(self) }
    var canSet: Bool { exists && AudioPort.current.canSet(self) }

    /// What the property holds, nil when it cannot be read. Core Audio takes
    /// `start` in with the question, which a conversion works from.
    func value<Value: BitwiseCopyable>(_ start: Value) -> Value? {
        var value = start
        return read(into: &value) == nil ? nil : value
    }

    var isOn: Bool { (value(UInt32(0)) ?? 0) != 0 }

    /// The first of these that exists and can be read.
    static func first<Value: BitwiseCopyable>(of properties: [AudioProperty], _ start: Value) -> Value? {
        for property in properties where property.exists {
            if let value = property.value(start) { return value }
        }
        return nil
    }

    /// Answers how many bytes were written, nil when it cannot be read.
    func read<Value>(into value: inout Value, for key: UnsafeRawBufferPointer? = nil) -> Int? {
        withUnsafeMutableBytes(of: &value) { AudioPort.current.read(self, key, $0) }
    }

    /// A Core Foundation value, which Core Audio hands over already retained.
    func reference<Object: AnyObject>(_ type: Object.Type) -> Object? {
        var value: Unmanaged<Object>?
        return read(into: &value) == nil ? nil : value?.takeRetainedValue()
    }

    var text: String? { reference(CFString.self).map { $0 as String } }

    /// The objects in a list, empty when it cannot be read. Only what the
    /// server actually returned counts, and never a zero ID.
    var objects: [AudioObjectID] {
        let stride = MemoryLayout<AudioObjectID>.stride
        guard let size = AudioPort.current.size(self), size >= stride else { return [] }
        var objects = [AudioObjectID](repeating: 0, count: size / stride)
        let written = objects.withUnsafeMutableBytes { AudioPort.current.read(self, nil, $0) } ?? 0
        return objects.prefix(written / stride).filter { $0 != 0 }
    }

    /// How many channels each stream carries, in order, nil when unreadable.
    /// The layout can change between the size query and the read, so the
    /// count is checked against the bytes actually returned before walking it.
    var channels: [Int]? {
        guard let size = AudioPort.current.size(self), size >= MemoryLayout<AudioBufferList>.size,
              let start = MemoryLayout<AudioBufferList>.offset(of: \.mBuffers) else { return nil }
        let storage = UnsafeMutableRawBufferPointer.allocate(byteCount: size,
                                                             alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { storage.deallocate() }
        guard let written = AudioPort.current.read(self, nil, storage), (start...size).contains(written),
              let list = storage.baseAddress?.assumingMemoryBound(to: AudioBufferList.self),
              Int(list.pointee.mNumberBuffers) <= (written - start) / MemoryLayout<AudioBuffer>.stride
        else { return nil }
        return UnsafeMutableAudioBufferListPointer(list).map { Int($0.mNumberChannels) }
    }

    @discardableResult
    func set<Value: BitwiseCopyable>(_ value: Value) -> OSStatus {
        withUnsafeBytes(of: value) { AudioPort.current.write(self, $0) }
    }
}

// MARK: - Facts several features ask for

extension AudioProperty {
    /// The device macOS plays through, or the one another selector names.
    static func defaultDevice(
        _ selector: AudioObjectPropertySelector = kAudioHardwarePropertyDefaultOutputDevice
    ) -> AudioObjectID? {
        AudioProperty(server, selector).value(AudioObjectID(0)).flatMap { $0 == 0 ? nil : $0 }
    }

    /// The name a device keeps between connections.
    static func uid(of device: AudioObjectID) -> String? {
        AudioProperty(device, kAudioDevicePropertyDeviceUID).text.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// The device known by this UID, nil when none is connected.
    static func device(uid: String) -> AudioObjectID? {
        find(kAudioHardwarePropertyTranslateUIDToDevice, uid as CFString)
    }

    static func process(pid: pid_t) -> AudioObjectID? {
        find(kAudioHardwarePropertyTranslatePIDToProcessObject, pid)
    }

    private static func find<Key>(_ selector: AudioObjectPropertySelector, _ key: Key) -> AudioObjectID? {
        var found = AudioObjectID(kAudioObjectUnknown)
        let written = withUnsafeBytes(of: key) { AudioProperty(server, selector).read(into: &found, for: $0) }
        return written == nil || found == kAudioObjectUnknown ? nil : found
    }

    static func transport(of device: AudioObjectID) -> UInt32? {
        AudioProperty(device, kAudioDevicePropertyTransportType).value(UInt32(0))
    }

    static func sampleRate(of device: AudioObjectID) -> Double? {
        AudioProperty(device, kAudioDevicePropertyNominalSampleRate).value(Float64(0))
            .flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
    }

    static func tapChannels(of tap: AudioObjectID) -> Int {
        let format = AudioProperty(tap, kAudioTapPropertyFormat).value(AudioStreamBasicDescription())
        return format.flatMap { $0.mChannelsPerFrame > 0 ? Int($0.mChannelsPerFrame) : nil } ?? 2
    }

    /// Every connected device with streams in `scope`, except the private
    /// ones Bento makes itself.
    static func devices(_ scope: AudioObjectPropertyScope) -> [(id: AudioObjectID, uid: String, name: String)] {
        AudioProperty(server, kAudioHardwarePropertyDevices).objects.compactMap { id in
            guard let streams = AudioPort.current.size(AudioProperty(id, kAudioDevicePropertyStreams, scope)),
                  streams >= MemoryLayout<AudioStreamID>.size,
                  AudioProperty(id, kAudioDevicePropertyDeviceIsAlive).value(UInt32(1)) != 0,
                  let uid = uid(of: id) else { return nil }
            let name = AudioProperty(id, kAudioObjectPropertyName).text ?? uid
            return MicMuteSupport.isOwnDevice(name: name) ? nil : (id, uid, name)
        }
    }

    /// Every process the server knows about.
    static var processes: [AudioObjectID] { AudioProperty(server, kAudioHardwarePropertyProcessObjectList).objects }

    static func pid(of process: AudioObjectID) -> pid_t? {
        AudioProperty(process, kAudioProcessPropertyPID).value(pid_t(-1)).flatMap { $0 > 0 ? $0 : nil }
    }

    /// Every process the app `pid` is responsible for.
    static func processes(of pid: pid_t) -> [AudioObjectID] {
        processes.filter { process in
            guard let owner = self.pid(of: process) else { return false }
            return owner == pid || ResponsibleProcess.regularAppOwnerPid(of: owner) == pid
        }
    }

    /// The outputs a process plays to right now, empty while it plays
    /// nothing. A process on an aggregate lists the devices inside it.
    static func outputs(of process: AudioObjectID) -> [AudioObjectID] {
        AudioProperty(process, kAudioProcessPropertyDevices, kAudioObjectPropertyScopeOutput).objects
    }
}

// MARK: - Changes

/// Hears about changes to a set of audio properties, until it is dropped.
///
/// Core Audio calls from a thread it picks, and a call can still be on its way when its listener has
/// been taken out or its owner is gone. It therefore only knows a number, and a late call finds nobody
/// under it. That is also why this is the plain callback rather than the closure form.
final class AudioListeners {
    typealias Change = (AudioObjectID, [AudioObjectPropertySelector]) -> Void

    private static let register = NSLock()
    private static var changes: [UInt: Change] = [:]
    private static var lastNumber: UInt = 0
    /// A removal can hang in a broken audio system. A few at once let the others through.
    static let removals: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "com.sachinmitra.bento.audio.listeners"
        queue.qualityOfService = .utility
        queue.maxConcurrentOperationCount = 4
        return queue
    }()

    private let port = AudioPort.current
    private let number: UInt
    private let lock = NSLock()
    private var heard: Set<AudioProperty> = []
    /// What is really listened to: the server can refuse a property.
    var properties: Set<AudioProperty> { lock.withLock { heard } }

    /// `change` runs on Core Audio's thread, so it should only pass the news on.
    init(_ change: @escaping Change) {
        number = Self.register.withLock {
            Self.lastNumber += 1
            Self.changes[Self.lastNumber] = change
            return Self.lastNumber
        }
    }

    deinit {
        let (port, number, heard) = (port, number, heard)
        Self.register.withLock { Self.changes[number] = nil }
        if !heard.isEmpty { Self.removals.addOperation { _ = Self.remove(heard, number, port) } }
    }

    /// Listens to exactly these properties, and answers whether each one is heard.
    @discardableResult
    func follow(_ wanted: Set<AudioProperty>) -> Bool {
        lock.withLock {
            heard.subtract(Self.remove(heard.subtracting(wanted), number, port))
            heard.formUnion(wanted.subtracting(heard).filter {
                port.listen($0, Self.callback, UnsafeMutableRawPointer(bitPattern: number)) == noErr
            })
            return heard.isSuperset(of: wanted)
        }
    }

    /// A restarted audio server has already forgotten every listener.
    func serverRestarted() { lock.withLock { heard.removeAll() } }

    /// The ones that are gone. An object that vanished took its listener with
    /// it; any other refusal leaves the listener in, to be taken out later.
    private static func remove(_ properties: Set<AudioProperty>, _ number: UInt,
                               _ port: AudioPort) -> Set<AudioProperty> {
        properties.filter {
            let status = port.stopListening($0, callback, UnsafeMutableRawPointer(bitPattern: number))
            return status == noErr || status == kAudioHardwareBadObjectError
        }
    }

    private static let callback: AudioObjectPropertyListenerProc = { object, count, addresses, client in
        let change = register.withLock { changes[UInt(bitPattern: client)] }
        change?(object, UnsafeBufferPointer(start: addresses, count: Int(count)).map(\.mSelector))
        return noErr
    }
}
