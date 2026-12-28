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
    var connectedNetworkID: String?
    var bssid: String?
    var signal: Signal?
    var channel: String?
    var phy: String?
    var rate: Int?
    var addresses: [String] = []
    var router: String?
    var dns: [String] = []
    func invalidatesScan(from previous: WiFiLink) -> Bool {
        previous.powered && (!powered || previous.interface != interface || previous.ssid != ssid)
    }

    var networkID: String { [interface, ssid, bssid].compactMap { $0 }.joined(separator: "/") }
}

/// The last network in use when an action began. Its error is settled once another one is joined; a
/// failed attempt can leave the Mac off every network, and coming back isn't news.
struct WiFiErrorNetwork {
    private var name: String?

    mutating func began(on network: String?) { name = network ?? name }
    func isSettled(by network: String?) -> Bool { network != nil && network != name }
}

struct WiFiNearbyNetwork: Identifiable, Equatable {
    enum Security: String { case open = "Open", personal = "Password", system = "System Settings" }

    let id: String
    let name: String
    let rssi: Int
    let security: Security
    var remembered = false
    var isHotspot = false

    /// Hotspots first, as in Apple's Wi-Fi menu. Otherwise the order stays the same.
    static func hotspotsFirst(_ networks: [Self]) -> [Self] {
        networks.filter(\.isHotspot) + networks.filter { !$0.isHotspot }
    }

    static func key(ssid: Data, security: Security) -> String {
        ssid.base64EncodedString() + "/" + security.rawValue
    }

    static func security(supports: (CWSecurity) -> Bool) -> Security {
        if supports(.none) { return .open }
        let personal: [CWSecurity] = [.WEP, .wpaPersonal, .wpaPersonalMixed, .wpa2Personal,
                                      .wpa3Personal, .wpa3Transition, .personal]
        return personal.contains(where: supports) ? .personal : .system
    }
}

enum WiFiRadioActivity {
    case idle, scanning, scanTimedOut, changing

    var isBusy: Bool { self != .idle }

    mutating func timeOutScan() -> Bool {
        guard self == .scanning else { return false }
        self = .scanTimedOut
        return true
    }
}

final class WiFiPanelService: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let shared = WiFiPanelService()

    @Published private(set) var authorization: CLAuthorizationStatus = .notDetermined
    @Published private(set) var link: WiFiLink?
    @Published private(set) var history: [WiFiLink.Signal] = []
    @Published private(set) var networks: [WiFiNearbyNetwork] = []
    @Published private var radioActivity: WiFiRadioActivity = .idle
    @Published private(set) var scanError: String?
    @Published private(set) var actionError: String?

    private let sampleQueue = DispatchQueue(label: "com.sachinmitra.bento.wifi.link", qos: .userInitiated)
    private let radioQueue = DispatchQueue(label: "com.sachinmitra.bento.wifi.radio", qos: .userInitiated)
    // CoreWLAN objects from a scan are owned by the radio queue.
    private var discovered: [String: CWNetwork] = [:]
    private var location: CLLocationManager?
    private var requestedLocation = false
    private var sampling = false
    private var refreshAfterSample = false
    private var attemptedScan = false
    private var lastScanAt = Date.distantPast
    private var scanSerial = 0
    private var errorNetwork = WiFiErrorNetwork()
    private var viewers = 0
    private var timer: AnyCancellable?

    var scanning: Bool { radioActivity == .scanning }
    var changing: Bool { radioActivity == .changing }
    var radioBusy: Bool { radioActivity.isBusy }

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
        attemptedScan = Date().timeIntervalSince(lastScanAt) < 30
        refresh()
        timer = Timer.publish(every: 2, on: .main, in: .common).autoconnect().sink { [weak self] _ in
            self?.refresh()
        }
    }

    func end() {
        viewers = max(0, viewers - 1)
        if viewers == 0 {
            timer = nil
            actionError = nil // It was on screen until now.
        }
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
            link?.connectedNetworkID = nil
            invalidateScan()
        }
    }

    private func invalidateScan() {
        scanSerial &+= 1
        networks = []
        attemptedScan = false
        lastScanAt = .distantPast
        scanError = nil
        radioQueue.async { self.discovered.removeAll() }
    }

    func refresh(afterPendingSample: Bool = false) {
        if sampling {
            if afterPendingSample { refreshAfterSample = true }
            return
        }
        sampling = true
        let names = canSeeNames
        sampleQueue.async {
            let current = Self.readLink(names: names)
            DispatchQueue.main.async {
                self.sampling = false
                let repeatSample = self.refreshAfterSample
                self.refreshAfterSample = false
                defer { if repeatSample { self.refresh() } }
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
                if let previous = self.link, current.invalidatesScan(from: previous) { self.invalidateScan() }
                if self.actionError != nil, self.errorNetwork.isSettled(by: current.ssid) { self.actionError = nil }
                if self.link != current { self.link = current }
                if self.viewers > 0, current.powered, names, !self.attemptedScan {
                    self.scan()
                }
            }
        }
    }

    func scan() {
        guard canSeeNames, link?.powered == true, !radioBusy else { return }
        radioActivity = .scanning
        attemptedScan = true
        scanError = nil
        scanSerial &+= 1
        let serial = scanSerial
        // Bento: livefix — a first scan takes about ten seconds on a busy radio.
        let showCached = networks.isEmpty
        radioQueue.async {
            if showCached, let interface = try? Self.interface(),
               let cached = interface.cachedScanResults(), !cached.isEmpty {
                let (rows, mapped) = Self.rows(from: cached, interface: interface)
                self.discovered = mapped
                DispatchQueue.main.async {
                    guard serial == self.scanSerial, self.scanning, self.networks.isEmpty,
                          self.canSeeNames, self.link?.powered == true else { return }
                    self.networks = rows
                }
            }
            let result = Result { () -> [WiFiNearbyNetwork] in
                let interface = try Self.interface()
                let found = try interface.scanForNetworks(withSSID: nil)
                let (rows, mapped) = Self.rows(from: found, interface: interface)
                self.discovered = mapped
                return rows
            }
            DispatchQueue.main.async {
                self.radioActivity = .idle
                guard serial == self.scanSerial else {
                    if self.viewers > 0 { self.refresh(afterPendingSample: true) }
                    return
                }
                guard self.canSeeNames, self.link?.powered == true else { return }
                switch result {
                case .success(let rows):
                    self.networks = rows
                    self.scanError = nil
                    self.lastScanAt = Date()
                case .failure(let error):
                    // Keep cached rows; say why the list may be stale.
                    self.scanError = WiFiScanStatus.message(for: error, haveRows: !self.networks.isEmpty)
                }
            }
        }
        // Stop the spinner on timeout. CoreWLAN still owns the radio queue
        // until the scan returns, when its late result can update the card.
        DispatchQueue.main.asyncAfter(deadline: .now() + WiFiScanStatus.timeout) { [weak self] in
            guard let self, serial == self.scanSerial, self.scanning else { return }
            _ = self.radioActivity.timeOutScan()
            if self.networks.isEmpty { self.scanError = WiFiScanStatus.timedOut }
        }
    }

    /// One row per name and security kind, strongest first.
    private static func rows(from found: Set<CWNetwork>, interface: CWInterface)
        -> ([WiFiNearbyNetwork], [String: CWNetwork]) {
        let profiles = interface.configuration()?.networkProfiles.array as? [CWNetworkProfile] ?? []
        let remembered = Set(profiles.compactMap(\.ssidData))
        var mapped: [String: CWNetwork] = [:]
        var rows: [WiFiNearbyNetwork] = []
        for network in found.sorted(by: { $0.rssiValue > $1.rssiValue }) {
            guard let name = network.ssid, !name.isEmpty, let ssid = network.ssidData else { continue }
            let security = WiFiNearbyNetwork.security(supports: network.supportsSecurity)
            let key = WiFiNearbyNetwork.key(ssid: ssid, security: security)
            guard mapped[key] == nil else { continue }
            mapped[key] = network
            rows.append(WiFiNearbyNetwork(id: key, name: name, rssi: network.rssiValue,
                                         security: security, remembered: remembered.contains(ssid),
                                         isHotspot: isHotspot(network)))
        }
        return (WiFiNearbyNetwork.hotspotsFirst(rows), mapped)
    }

    /// Whether a scanned network says it's a phone or tablet sharing its connection.
    private static func isHotspot(_ network: CWNetwork) -> Bool {
        let name = "isPersonalHotspot"
        guard network.responds(to: NSSelectorFromString(name)) else { return false }
        return network.value(forKey: name) as? Bool ?? false
    }

    func setPower(_ enabled: Bool) {
        perform { try $0.setPower(enabled) }
    }

    func join(_ network: WiFiNearbyNetwork, password: String? = nil, promptForPassword: (() -> Void)? = nil) {
        guard canSeeNames, link?.powered == true else { return }
        perform(onError: { error in
            if let promptForPassword, self.viewers > 0, case WiFiError.passwordRequired = error {
                promptForPassword()
                return true
            }
            return false
        }) { interface in
            guard let accessPoint = self.discovered[network.id] else { throw WiFiError.networkUnavailable }
            var credential = password
            if credential == nil, network.security == .personal {
                guard network.remembered, let ssid = accessPoint.ssidData else { throw WiFiError.passwordRequired }
                // Read a remembered credential only as part of an explicit
                // join request. The system keychain owns its access prompt.
                var saved: NSString?
                guard CWKeychainFindWiFiPassword(.user, ssid, &saved) == noErr, let saved else {
                    throw WiFiError.passwordRequired
                }
                credential = saved as String
            }
            do {
                try interface.associate(to: accessPoint, password: credential)
            } catch {
                if password == nil, network.security == .personal { throw WiFiError.passwordRequired }
                throw error
            }
        }
    }

    /// Joins a network by name, including one that hides its name from scans.
    func joinOther(name: String, password: String) {
        guard canSeeNames, link?.powered == true else { return }
        perform { interface in
            let found = try interface.scanForNetworks(withName: name, includeHidden: true)
            guard let accessPoint = found.max(by: { $0.rssiValue < $1.rssiValue }) else {
                throw WiFiError.notFound(name)
            }
            switch WiFiNearbyNetwork.security(supports: accessPoint.supportsSecurity) {
            case .open:
                try interface.associate(to: accessPoint, password: nil)
            case .personal:
                guard !password.isEmpty else { throw WiFiError.passwordRequired }
                try interface.associate(to: accessPoint, password: password)
            case .system:
                throw WiFiError.needsSettings
            }
        }
    }

    private func perform(onError: ((Error) -> Bool)? = nil,
                         _ action: @escaping (CWInterface) throws -> Void) {
        guard !radioBusy else { return }
        radioActivity = .changing
        actionError = nil
        errorNetwork.began(on: link?.ssid)
        radioQueue.async {
            let result = Result { try action(Self.interface()) }
            DispatchQueue.main.async {
                self.radioActivity = .idle
                if case .failure(let error) = result, onError?(error) != true {
                    self.actionError = error.localizedDescription
                }
                self.refresh(afterPendingSample: true)
            }
        }
    }

    private enum WiFiError: LocalizedError {
        case noInterface, networkUnavailable, passwordRequired, needsSettings
        case notFound(String)

        var errorDescription: String? {
            switch self {
            case .noInterface: return "No Wi-Fi interface is available."
            case .networkUnavailable: return "This network is no longer in the scan results."
            case .passwordRequired: return "This network requires a password."
            case .needsSettings: return "Join this network in Wi-Fi Settings."
            case .notFound(let name): return "Couldn’t find “\(name)”."
            }
        }
    }

    private static func interface() throws -> CWInterface {
        guard let interface = CWWiFiClient.shared().interface() else { throw WiFiError.noInterface }
        return interface
    }

    /// Bento: final — newer macOS can report a When-In-Use grant (raw 4)
    /// for the same Location switch; both let CoreWLAN name the network.
    private static func isAuthorized(_ status: CLAuthorizationStatus) -> Bool {
        status == .authorizedAlways || status.rawValue == 4
    }

    private static func readLink(names: Bool) -> WiFiLink {
        guard let interface = try? interface(), let name = interface.interfaceName else { return WiFiLink() }
        var link = WiFiLink(interface: name, powered: interface.powerOn())
        guard link.powered else { return link }
        if names {
            link.ssid = interface.ssid()
            let security = interface.security()
            if let ssid = interface.ssidData(), security != .unknown {
                link.connectedNetworkID = WiFiNearbyNetwork.key(ssid: ssid, security: WiFiNearbyNetwork.security { $0 == security })
            }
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
        if !link.addresses.isEmpty { readNetworkConfiguration(interface: name, into: &link) }
        return link
    }

    private static func readNetworkConfiguration(interface: String, into link: inout WiFiLink) {
        guard let store = SCDynamicStoreCreate(nil, "Bento Wi-Fi" as CFString, nil, nil) else { return }
        func values(_ key: String) -> [String: Any] {
            SCDynamicStoreCopyValue(store, key as CFString) as? [String: Any] ?? [:]
        }

        var serviceIDs: [String] = []
        for family in ["IPv4", "IPv6"] {
            let global = values("State:/Network/Global/\(family)")
            guard global["PrimaryInterface"] as? String == interface,
                  let service = global["PrimaryService"] as? String else { continue }
            if link.router == nil { link.router = global["Router"] as? String }
            if !serviceIDs.contains(service) { serviceIDs.append(service) }
        }
        if serviceIDs.isEmpty {
            let pattern = "Setup:/Network/Service/[^/]+/Interface" as CFString
            for key in SCDynamicStoreCopyKeyList(store, pattern) as? [String] ?? [] {
                guard values(key)["DeviceName"] as? String == interface,
                      let service = key.split(separator: "/").dropLast().last else { continue }
                serviceIDs.append(String(service))
            }
        }
        for service in serviceIDs {
            let root = "State:/Network/Service/\(service)"
            if link.router == nil {
                link.router = values(root + "/IPv4")["Router"] as? String ?? values(root + "/IPv6")["Router"] as? String
            }
            for resolver in values(root + "/DNS")["ServerAddresses"] as? [String] ?? []
                where !link.dns.contains(resolver) {
                link.dns.append(resolver)
            }
        }
    }
}

/// Bento: livefix — how the Nearby Networks card reports a scan that failed
/// or ran too long.
enum WiFiScanStatus {
    static let timeout: TimeInterval = 20
    static let timedOut = "Scanning is taking longer than usual. Try again in a moment."

    static func message(for error: Error, haveRows: Bool) -> String {
        let nsError = error as NSError
        // EBUSY from the Wi-Fi driver: another scan or a join is running.
        if nsError.domain == NSPOSIXErrorDomain, nsError.code == Int(EBUSY) {
            return haveRows ? "Showing the last results; the radio is busy." : "The Wi-Fi radio is busy. Try again in a moment."
        }
        let reason = nsError.localizedDescription
        return haveRows ? "Showing the last results. Scan failed: \(reason)" : "Scan failed: \(reason)"
    }
}

#if BENTO_DEVELOPMENT
extension WiFiPanelService {
    static func snapshot(authorized: Bool, addresses: [String]? = nil, extraNetworks: Int = 0) -> WiFiPanelService {
        let service = WiFiPanelService()
        service.authorization = authorized ? .authorizedAlways : .denied
        service.link = WiFiLink(interface: "en0", powered: true,
            ssid: authorized ? "Studio Wi-Fi" : nil, connectedNetworkID: authorized ? "studio" : nil,
            bssid: authorized ? "02:00:00:00:00:01" : nil,
            signal: .init(rssi: -52, noise: -94), channel: "149 · 5 GHz",
            phy: "Wi-Fi 6 (802.11ax)", rate: 960, addresses: addresses ?? ["192.168.1.23", "fd00::23"],
            router: "192.168.1.1", dns: ["192.168.1.1"])
        service.history = (0..<60).map { step in
            let variation = Int(7 * sin(Double(step) * 0.16) + 2 * cos(Double(step) * 0.76))
            return .init(rssi: -54 + variation, noise: -94 + step % 3)
        }
        if authorized {
            service.networks = [
                WiFiNearbyNetwork(id: "studio", name: "Studio Wi-Fi", rssi: -52, security: .personal),
                WiFiNearbyNetwork(id: "guest", name: "Studio Guest", rssi: -63, security: .open),
                WiFiNearbyNetwork(id: "office", name: "Office Wi-Fi", rssi: -76, security: .system),
            ]
            let names = ["Linksys-2G", "NETGEAR47", "xfinitywifi", "Verizon_8KQ", "TP-Link_5G", "Pixel Hotspot",
                         "DIRECT-HP Printer", "Cafe Luna", "ATT9xH2", "Home-5G-Ext", "Ring Setup", "Fios-ZK3",
                         "Spectrum-77", "HOME-4C1A", "Optimum WiFi", "Neighbor 5G", "eero", "Library Guest",
                         "Tesla Model Y", "iPhone (2)", "Starbucks WiFi", "Google Nest", "Roku-5F"]
            service.networks += names.prefix(extraNetworks).enumerated().map { index, name in
                WiFiNearbyNetwork(id: "extra\(index)", name: name, rssi: -66 - index * 2,
                                  security: index % 4 == 2 ? .open : .personal)
            }
            service.networks.sort { $0.rssi > $1.rssi }
            for index in service.networks.indices
                where ["iPhone (2)", "Pixel Hotspot"].contains(service.networks[index].name) {
                service.networks[index].isHotspot = true
            }
            service.networks = WiFiNearbyNetwork.hotspotsFirst(service.networks)
        }
        return service
    }
}
#endif
