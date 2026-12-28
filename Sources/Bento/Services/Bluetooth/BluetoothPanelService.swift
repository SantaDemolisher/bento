// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import Combine
import CoreBluetooth
import IOBluetooth

final class BluetoothPanelService: NSObject, ObservableObject, CBCentralManagerDelegate {
    static let shared = BluetoothPanelService()

    @Published private(set) var authorization = CBManager.authorization
    @Published private(set) var powered: Bool?
    @Published private(set) var devices: [BluetoothPanelDevice] = []
    @Published private(set) var loaded = false
    @Published private(set) var busyDevice: String?
    @Published private(set) var changingPower = false
    @Published private(set) var error: BluetoothPanelError?

    private let radioQueue = DispatchQueue(label: "com.sachinmitra.bento.bluetooth.panel", qos: .userInitiated)
    private let connectionMonitor = NotchAccessoryConnectionMonitor()
    private var monitoringConnections = false
    private var viewers = 0
    private var requestedAuthorization = false
    private var central: CBCentralManager?
    private var timer: AnyCancellable?
    private var refreshing = false
    private var noticeSubscription: AnyCancellable?
    private var noticeTimeout: DispatchWorkItem?
    private var currentNotice: (address: String, content: BluetoothConnectionNotice)?

    static var shouldShowConnectionNotices: Bool {
        AppFeature.bluetoothPanel.isAvailable && CBManager.authorization == .allowedAlways
            && UserDefaults.standard.bool(forKey: DefaultsKey.bluetoothConnectionHUD)
    }

    func begin() {
        viewers += 1
        guard viewers == 1 else { return }
        authorization = CBManager.authorization
        if authorization == .notDetermined, !requestedAuthorization {
            requestedAuthorization = true
            central = CBCentralManager(delegate: self, queue: nil,
                                       options: [CBCentralManagerOptionShowPowerAlertKey: false])
        }
        syncWithPreferences()
        refresh()
        timer = Timer.publish(every: 2, on: .main, in: .common).autoconnect().sink { [weak self] _ in
            self?.refresh()
        }
    }

    func end() {
        viewers = max(0, viewers - 1)
        if viewers == 0 {
            timer = nil
            error = nil // It was on screen until now.
            updateBatteryDemand()
        }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        authorization = CBManager.authorization
        if authorization != .notDetermined { self.central = nil }
        syncWithPreferences()
        refresh()
    }

    func syncWithPreferences() {
        let allowed = AppFeature.bluetoothPanel.isAvailable && CBManager.authorization == .allowedAlways
        BluetoothDeviceShortcuts.shared.sync(enabled: allowed)
        updateBatteryDemand()
        let showsNotices = Self.shouldShowConnectionNotices
        guard showsNotices != monitoringConnections else { return }
        monitoringConnections = showsNotices
        if showsNotices {
            connectionMonitor.start { [weak self] event in self?.handle(event) }
        } else {
            connectionMonitor.stop()
            cancelNotice(dismiss: true)
        }
    }

    private func updateBatteryDemand() {
        SystemMonitor.shared.setBluetoothConnectionBatteryMonitoring(
            (viewers > 0 && AppFeature.bluetoothPanel.isAvailable && CBManager.authorization == .allowedAlways)
                || noticeSubscription != nil)
    }

    func refresh() {
        let currentAuthorization = CBManager.authorization
        if authorization != currentAuthorization {
            authorization = currentAuthorization
            syncWithPreferences()
        }
        let allowed = authorization == .allowedAlways
        if !allowed, !devices.isEmpty { devices = [] }
        guard !refreshing, !changingPower, busyDevice == nil else { return }
        refreshing = true
        radioQueue.async {
            let snapshot = allowed ? Self.read() : (BluetoothSleepService.controllerIsPowered, [])
            DispatchQueue.main.async {
                self.refreshing = false
                guard allowed == (self.authorization == .allowedAlways) else {
                    if self.viewers > 0 { self.refresh() }
                    return
                }
                self.apply(snapshot)
            }
        }
    }

    func setPower(_ on: Bool) {
        guard authorization == .allowedAlways, powered != nil, !changingPower, busyDevice == nil else { return }
        changingPower = true
        error = nil
        radioQueue.async {
            BluetoothSleepService.setPowered(on)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                self.confirmPower(on, retries: 3)
            }
        }
    }

    private func confirmPower(_ on: Bool, retries: Int) {
        radioQueue.async {
            let snapshot = Self.read()
            DispatchQueue.main.async {
                if snapshot.powered != on, retries > 0 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                        self.confirmPower(on, retries: retries - 1)
                    }
                    return
                }
                self.changingPower = false
                guard self.authorization == .allowedAlways else { return }
                self.apply(snapshot)
                if self.powered != on {
                    self.error = .init(message: "macOS did not change Bluetooth power. Try Bluetooth Settings.",
                                       wanted: on)
                }
            }
        }
    }

    func toggle(_ id: String, connect requestedConnection: Bool? = nil) {
        guard AppFeature.bluetoothPanel.isAvailable, CBManager.authorization == .allowedAlways,
              !changingPower, busyDevice == nil else { return }
        busyDevice = id
        error = nil
        radioQueue.async {
            let all = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []
            let message: String?
            var wanted = requestedConnection ?? true
            if BluetoothSleepService.controllerIsPowered == false {
                message = "Bluetooth is off."
            } else if let device = all.first(where: { $0.addressString == id }) {
                let connected = device.isConnected()
                let connect = requestedConnection ?? !connected
                wanted = connect
                if connect == connected {
                    message = nil
                } else {
                    let status = connect
                        ? device.openConnection(nil, withPageTimeout: 4096, authenticationRequired: true)
                        : device.closeConnection()
                    message = status == kIOReturnSuccess ? nil
                        : "Couldn’t \(connect ? "connect to" : "disconnect") \(device.name ?? "this device"). Try Bluetooth Settings."
                }
            } else {
                message = "This device is no longer paired."
            }
            let failure = message.map { BluetoothPanelError(message: $0, deviceID: id, wanted: wanted) }
            let snapshot = Self.read()
            DispatchQueue.main.async {
                self.busyDevice = nil
                guard self.authorization == .allowedAlways else { return }
                self.apply(snapshot)
                self.error = failure
                if message != nil, self.viewers == 0 {
                    QuickToolHUD.show(icon: "exclamationmark.circle", message: message ?? "")
                }
                if self.viewers > 0 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) { self.refresh() }
                }
            }
        }
    }

    private typealias Snapshot = (powered: Bool?, devices: [BluetoothPanelDevice])

    private static func read() -> Snapshot {
        let powered = BluetoothSleepService.controllerIsPowered
        let paired = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []
        let devices = paired.compactMap { device -> BluetoothPanelDevice? in
            guard let id = device.addressString else { return nil }
            let name = device.name ?? id
            return BluetoothPanelDevice(id: id, name: name,
                symbol: NotchAccessorySupport.symbol(name: name, majorClass: UInt32(device.deviceClassMajor),
                                                      minorClass: UInt32(device.deviceClassMinor)),
                connected: powered != false && device.isConnected(),
                lastUsed: device.recentAccessDate())
        }.sorted {
            if $0.connected != $1.connected { return $0.connected }
            let comparison = $0.name.localizedStandardCompare($1.name)
            return comparison == .orderedSame ? $0.id < $1.id : comparison == .orderedAscending
        }
        return (powered, devices)
    }

    private func apply(_ snapshot: Snapshot) {
        if powered != snapshot.powered { powered = snapshot.powered }
        if devices != snapshot.devices {
            let previouslyConnected = Set(devices.filter(\.connected).map(\.id))
            devices = snapshot.devices
            if viewers > 0, devices.contains(where: { $0.connected && !previouslyConnected.contains($0.id) }) {
                SystemMonitor.shared.requestBluetoothBatteryRefresh()
            }
        }
        if error?.stillApplies(powered: powered, devices: devices) == false { error = nil }
        if !loaded { loaded = true }
    }

    private func handle(_ event: NotchAccessoryConnectionEvent) {
        if viewers > 0 { refresh() }
        switch event {
        case let .connected(address, name, major, minor):
            cancelNotice(dismiss: false)
            let startedAt = ProcessInfo.processInfo.systemUptime
            let symbol = NotchAccessorySupport.symbol(name: name, majorClass: major, minorClass: minor)
            let device = BluetoothPanelDevice(id: address, name: name, symbol: symbol, connected: true)
            let notice = BluetoothConnectionNotice(name: name, symbol: symbol)
            currentNotice = (address, notice)
            QuickToolHUD.showBluetoothConnection(notice)
            noticeSubscription = SystemMonitor.shared.$snapshot.map(\.peripheralBatterySample)
                .receive(on: DispatchQueue.main).sink { [weak self] sample in
                    guard let self, currentNotice?.content === notice,
                          let battery = device.battery(in: sample, observedSince: startedAt) else { return }
                    notice.battery = battery
                    noticeSubscription = nil
                    updateBatteryDemand()
                }
            let timeout = DispatchWorkItem { [weak self] in self?.cancelNotice(dismiss: false) }
            noticeTimeout = timeout
            DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: timeout)
            updateBatteryDemand()
            SystemMonitor.shared.requestBluetoothBatteryRefresh()
        case .disconnected(let address):
            if currentNotice?.address == address { cancelNotice(dismiss: true) }
        }
    }

    private func cancelNotice(dismiss: Bool) {
        if dismiss, let currentNotice { QuickToolHUD.dismissBluetoothConnection(currentNotice.content) }
        currentNotice = nil
        noticeSubscription = nil
        noticeTimeout?.cancel()
        noticeTimeout = nil
        updateBatteryDemand()
    }
}

#if BENTO_DEVELOPMENT
extension BluetoothPanelService {
    static func snapshot(authorized: Bool, devices: [BluetoothPanelDevice]) -> BluetoothPanelService {
        let service = BluetoothPanelService()
        service.authorization = authorized ? .allowedAlways : .denied
        service.powered = true
        service.loaded = true
        service.devices = authorized ? devices : []
        return service
    }
}
#endif
