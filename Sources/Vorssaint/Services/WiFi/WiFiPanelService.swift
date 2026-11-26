// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Combine
import CoreLocation
import CoreWLAN
import Darwin
import Foundation
import SystemConfiguration

struct WiFiLink: Equatable {
    struct Signal: Equatable {
        let rssi: Int
        let noise: Int
        var snr: Int { rssi - noise }
    }

    var interface: String?
    var powered = false
    var ssid: String?
    var bssid: String?
    var signal: Signal?
    var channel: String?
    var phy: String?
    var rate: Int?
    var addresses: [String] = []
    var router: String?
    var dns: [String] = []
    var networkID: String { [interface, ssid, bssid].compactMap { $0 }.joined(separator: "/") }
}

struct WiFiNearbyNetwork: Identifiable, Equatable {
    enum Security: String { case open = "Open", personal = "Password", system = "System Settings" }

    let id: String
    let name: String
    let rssi: Int
    let security: Security
}

final class WiFiPanelService: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let shared = WiFiPanelService()

    @Published private(set) var authorization: CLAuthorizationStatus = .notDetermined
    @Published private(set) var link: WiFiLink?
    @Published private(set) var history: [WiFiLink.Signal] = []
    @Published private(set) var networks: [WiFiNearbyNetwork] = []
    @Published private(set) var scanning = false
    @Published private(set) var hasScanned = false
    @Published private(set) var changing = false
    @Published private(set) var scanError: String?
    @Published private(set) var actionError: String?

    private let sampleQueue = DispatchQueue(label: "com.sachinmitra.bento.wifi.link", qos: .userInitiated)
    private let radioQueue = DispatchQueue(label: "com.sachinmitra.bento.wifi.radio", qos: .userInitiated)
    // CoreWLAN objects from a scan are owned by the radio queue.
    private var discovered: [String: CWNetwork] = [:]
    private var location: CLLocationManager?
    private var requestedLocation = false
    private var sampling = false
    private var viewers = 0
    private var timer: AnyCancellable?

    var canSeeNames: Bool { Self.isAuthorized(authorization) }

    func begin() {
        viewers += 1
        guard viewers == 1 else { return }
        let manager = location ?? CLLocationManager()
        location = manager
        manager.delegate = self
        updateAuthorization(manager.authorizationStatus)
        if authorization == .notDetermined, !requestedLocation {
            requestedLocation = true
            manager.requestWhenInUseAuthorization()
        }
        refresh()
        timer = Timer.publish(every: 2, on: .main, in: .common).autoconnect().sink { [weak self] _ in
            self?.refresh()
        }
    }

    func end() {
        viewers = max(0, viewers - 1)
        if viewers == 0 { timer = nil }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        updateAuthorization(manager.authorizationStatus)
        if viewers > 0 { refresh() }
    }

    private func updateAuthorization(_ status: CLAuthorizationStatus) {
        guard status != authorization else { return }
        authorization = status
        if !canSeeNames {
            link?.ssid = nil
            link?.bssid = nil
            networks = []
            hasScanned = false
            scanError = nil
            radioQueue.async { self.discovered.removeAll() }
        }
    }

    func refresh() {
        guard !sampling else { return }
        sampling = true
        let names = canSeeNames
        sampleQueue.async {
            let current = Self.readLink(names: names)
            DispatchQueue.main.async {
                self.sampling = false
                guard names == self.canSeeNames else {
                    if self.viewers > 0 { self.refresh() }
                    return
                }
                if self.link?.networkID != current.networkID || !current.powered || current.signal == nil {
                    if !self.history.isEmpty { self.history = [] }
                }
                if let signal = current.signal, self.viewers > 0 {
                    self.history = Array((self.history + [signal]).suffix(60))
                }
                if self.link != current { self.link = current }
                if !current.powered, !self.networks.isEmpty { self.networks = [] }
                if !current.powered { self.hasScanned = false }
                if self.viewers > 0, current.powered, names, !self.hasScanned, self.scanError == nil {
                    self.scan()
                }
            }
        }
    }

    func scan() {
        guard canSeeNames, link?.powered == true, !scanning, !changing else { return }
        scanning = true
        scanError = nil
        radioQueue.async {
            let result = Result { () -> [WiFiNearbyNetwork] in
                let interface = try Self.interface()
                let found = try interface.scanForNetworks(withSSID: nil)
                var mapped: [String: CWNetwork] = [:]
                var rows: [WiFiNearbyNetwork] = []
                for network in found.sorted(by: { $0.rssiValue > $1.rssiValue }) {
                    guard let name = network.ssid, !name.isEmpty, let ssid = network.ssidData else { continue }
                    let security: WiFiNearbyNetwork.Security
                    if network.supportsSecurity(.none) {
                        security = .open
                    } else if [.wpaPersonal, .wpa2Personal, .wpa3Personal, .wpa3Transition, .personal]
                        .contains(where: network.supportsSecurity) {
                        security = .personal
                    } else {
                        security = .system
                    }
                    let key = ssid.base64EncodedString() + "/" + security.rawValue
                    guard mapped[key] == nil else { continue }
                    mapped[key] = network
                    rows.append(WiFiNearbyNetwork(id: key, name: name, rssi: network.rssiValue,
                                                 security: security))
                }
                self.discovered = mapped
                return rows
            }
            DispatchQueue.main.async {
                self.scanning = false
                guard self.canSeeNames, self.link?.powered == true else { return }
                switch result {
                case .success(let rows):
                    self.networks = rows
                    self.hasScanned = true
                case .failure(let error): self.scanError = error.localizedDescription
                }
            }
        }
    }

    func setPower(_ enabled: Bool) {
        perform { try $0.setPower(enabled) }
    }

    func join(_ network: WiFiNearbyNetwork, password: String? = nil) {
        guard canSeeNames else { return }
        perform { interface in
            guard let accessPoint = self.discovered[network.id] else { throw WiFiError.networkUnavailable }
            try interface.associate(to: accessPoint, password: password)
        }
    }

    private func perform(_ action: @escaping (CWInterface) throws -> Void) {
        guard !changing, !scanning else { return }
        changing = true
        actionError = nil
        radioQueue.async {
            let result = Result { try action(Self.interface()) }
            DispatchQueue.main.async {
                self.changing = false
                if case .failure(let error) = result { self.actionError = error.localizedDescription }
                self.refresh()
            }
        }
    }

    private enum WiFiError: LocalizedError {
        case noInterface, networkUnavailable

        var errorDescription: String? {
            switch self {
            case .noInterface: return "No Wi-Fi interface is available."
            case .networkUnavailable: return "This network is no longer in the scan results."
            }
        }
    }

    private static func interface() throws -> CWInterface {
        guard let interface = CWWiFiClient.shared().interface() else { throw WiFiError.noInterface }
        return interface
    }

    private static func isAuthorized(_ status: CLAuthorizationStatus) -> Bool {
        status == .authorizedAlways
    }

    private static func readLink(names: Bool) -> WiFiLink {
        guard let interface = try? interface(), let name = interface.interfaceName else { return WiFiLink() }
        var link = WiFiLink(interface: name, powered: interface.powerOn())
        guard link.powered else { return link }
        if names {
            link.ssid = interface.ssid()
            link.bssid = interface.bssid()
        }
        let rssi = interface.rssiValue()
        let noise = interface.noiseMeasurement()
        if rssi < 0, noise < 0 { link.signal = WiFiLink.Signal(rssi: rssi, noise: noise) }
        if let channel = interface.wlanChannel() {
            let band: String?
            switch channel.channelBand {
            case .band2GHz: band = "2.4 GHz"
            case .band5GHz: band = "5 GHz"
            case .band6GHz: band = "6 GHz"
            default: band = nil
            }
            link.channel = [String(channel.channelNumber), band].compactMap { $0 }.joined(separator: " · ")
        }
        switch interface.activePHYMode() {
        case .mode11a: link.phy = "802.11a"
        case .mode11b: link.phy = "802.11b"
        case .mode11g: link.phy = "802.11g"
        case .mode11n: link.phy = "Wi-Fi 4 (802.11n)"
        case .mode11ac: link.phy = "Wi-Fi 5 (802.11ac)"
        case .mode11ax: link.phy = "Wi-Fi 6 (802.11ax)"
        case .mode11be: link.phy = "Wi-Fi 7 (802.11be)"
        default: break
        }
        let rate = interface.transmitRate()
        if rate.isFinite, rate > 0, rate < Double(Int32.max) { link.rate = Int(rate.rounded()) }
        link.addresses = NetworkAddressService.interfaceAddresses(named: name)
        if let store = SCDynamicStoreCreate(nil, "Bento Wi-Fi" as CFString, nil, nil) {
            for family in ["IPv4", "IPv6"] {
                let global = SCDynamicStoreCopyValue(store, "State:/Network/Global/\(family)" as CFString)
                guard let values = global as? [String: Any],
                      values["PrimaryInterface"] as? String == name,
                      let service = values["PrimaryService"] as? String else { continue }
                if link.router == nil { link.router = values["Router"] as? String }
                if let dns = SCDynamicStoreCopyValue(store, "State:/Network/Service/\(service)/DNS" as CFString)
                    as? [String: Any], let servers = dns["ServerAddresses"] as? [String] {
                    link.dns = (link.dns + servers.filter { !link.dns.contains($0) })
                }
            }
        }
        return link
    }
}
