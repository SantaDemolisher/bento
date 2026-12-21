// SPDX-License-Identifier: GPL-3.0-or-later

import CryptoKit
import Foundation
import Security

struct HuePairing: Equatable {
    let host: String
    let key: String
    var fingerprint: String?

    init?(host: String, key: String, fingerprint: String? = nil) {
        let host = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        let hostPattern = #"^[a-z0-9](?:[a-z0-9.-]{0,251}[a-z0-9])?$"#
        let keyPattern = #"^[A-Za-z0-9_-]{8,128}$"#
        guard host.range(of: hostPattern, options: .regularExpression) != nil,
              key.range(of: keyPattern, options: .regularExpression) != nil else { return nil }
        self.host = host
        self.key = key
        self.fingerprint = fingerprint
    }
}

struct HuePairingWindow {
    static let seconds = 30
    let deadline: ContinuousClock.Instant

    init(start: ContinuousClock.Instant = .now) {
        deadline = start.advanced(by: .seconds(Self.seconds))
    }

    func secondsRemaining(at now: ContinuousClock.Instant = .now) -> Int {
        let remaining = max(.zero, now.duration(to: deadline)).components
        return Int(remaining.seconds) + (remaining.attoseconds > 0 ? 1 : 0)
    }

    func nextAttempt(after now: ContinuousClock.Instant = .now) -> ContinuousClock.Instant {
        min(deadline, now.advanced(by: .seconds(2)))
    }
}

struct LightsOutHueSettings: Decodable {
    let bridge: String
    let username: String
    let scene: String?

    var pairing: HuePairing? { HuePairing(host: bridge, key: username) }
}

struct HueResource: Decodable, Identifiable {
    struct Metadata: Decodable { let name: String? }
    struct Reference: Decodable { let rid: String; let rtype: String }
    struct On: Decodable { let on: Bool }
    struct Dimming: Decodable {
        let brightness: Double

        var displayBrightness: Double? {
            guard brightness.isFinite else { return nil }
            return min(max(brightness, 1), 100)
        }
    }
    struct XY: Codable {
        let x: Double
        let y: Double

        static func sRGB(red: Double, green: Double, blue: Double) -> Self? {
            let channels = [red, green, blue]
            guard channels.allSatisfy({ $0.isFinite && (0...1).contains($0) }) else { return nil }
            let linear = channels.map { $0 > 0.04045 ? pow(($0 + 0.055) / 1.055, 2.4) : $0 / 12.92 }
            let x = linear[0] * 0.664511 + linear[1] * 0.154324 + linear[2] * 0.162028
            let y = linear[0] * 0.283881 + linear[1] * 0.668433 + linear[2] * 0.047685
            let z = linear[0] * 0.000088 + linear[1] * 0.072310 + linear[2] * 0.986039
            let total = x + y + z
            return total > 0 ? Self(x: x / total, y: y / total) : nil
        }
    }
    struct Color: Decodable { let xy: XY }

    let id: String
    let type: String
    let id_v1: String?
    let metadata: Metadata?
    let services: [Reference]?
    let children: [Reference]?
    let group: Reference?
    /// Bento: final — a grouped light names its room here.
    let owner: Reference?
    let auto_dynamic: Bool?
    let on: On?
    let dimming: Dimming?
    let color: Color?

    var name: String { metadata?.name ?? id }
}

struct HueSnapshot {
    let resources: [HueResource]
    var rooms: [HueResource] { named(types: ["room", "zone"]) }
    var scenes: [HueResource] { named(types: ["scene"]) }
    var switchableRooms: [HueResource] { rooms.filter { switchableLight(for: $0) != nil } }
    var timedScenes: [HueResource] { scenes.filter { offTimerGroup(for: $0) != nil } }

    func light(for room: HueResource) -> HueResource? {
        if let id = room.services?.first(where: { $0.rtype == "grouped_light" })?.rid,
           let light = resources.first(where: { $0.type == "grouped_light" && $0.id == id }) {
            return light
        }
        // Bento: final — some bridges list the group only on the light's
        // side; without it the room had nothing to switch or dim.
        return resources.first { $0.type == "grouped_light" && $0.owner?.rid == room.id }
    }

    func switchableLight(for room: HueResource) -> HueResource? {
        guard let light = light(for: room), light.on != nil else { return nil }
        return light
    }

    func room(for scene: HueResource) -> HueResource? {
        guard let group = scene.group else { return nil }
        return rooms.first { $0.id == group.rid && $0.type == group.rtype }
    }

    func supportsColor(in room: HueResource) -> Bool {
        if light(for: room)?.color != nil { return true }
        let devices = Set((room.children ?? []).map(\.rid))
        let lamps = Set(resources.filter { devices.contains($0.id) }
            .flatMap { ($0.services ?? []).filter { $0.rtype == "light" }.map(\.rid) })
            .union(devices)
        return resources.contains { $0.type == "light" && lamps.contains($0.id) && $0.color != nil }
    }

    func fireplace(preferred: String?) -> HueResource? {
        let choices = timedScenes
        if let preferred, !preferred.isEmpty {
            if let scene = choices.first(where: { $0.id == preferred || $0.id_v1 == preferred }) { return scene }
        }
        let name = preferred.flatMap { $0.isEmpty ? nil : $0 } ?? "Fireplace"
        let matches = choices.filter { $0.name.caseInsensitiveCompare(name) == .orderedSame }
        return matches.count == 1 ? matches.first : nil
    }

    /// The default falls back to the first Fireplace, so a routine keeps
    /// working when its saved scene is gone or several rooms have one.
    /// Nothing stands in for a scene chosen for this action.
    func fireplace(chosen: String, saved: String?) -> HueResource? {
        guard chosen.isEmpty else { return fireplace(preferred: chosen) }
        return fireplace(preferred: saved)
            ?? timedScenes.first { $0.name.caseInsensitiveCompare("Fireplace") == .orderedSame }
    }

    func offTimerGroup(for scene: HueResource) -> String? {
        guard let group = room(for: scene)?.id_v1, HueOperation.isScheduleGroup(group) else { return nil }
        return group
    }

    private func named(types: Set<String>) -> [HueResource] {
        resources.filter { types.contains($0.type) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

enum HueOperation {
    /// What Lights Out dims the room to, unless its step says otherwise.
    static let windDownBrightness = 5
    /// How long Lights Out takes to dim the room, and later to fade it off.
    static let fadeSeconds = 5

    /// The CLIP v2 resource types Bento reads, one typed GET each, the way
    /// Lights Out reads scenes. The bare `/clip/v2/resource` (everything the
    /// bridge knows: sensors, entertainment, behaviours…) is not requested:
    /// it is large, and Bento never saw it succeed on the owner's bridge.
    static let readTypes = ["room", "zone", "grouped_light", "scene", "light", "device"]

    case read(String)
    case room(id: String, on: Bool)
    case brightness(id: String, percent: Double)
    case color(id: String, xy: HueResource.XY)
    case scene(id: String, dynamic: Bool, brightness: Double?, fadeSeconds: Int? = nil)

    static func roomColor(id: String, red: Double, green: Double, blue: Double) -> Self? {
        if red == 0, green == 0, blue == 0 { return .room(id: id, on: false) }
        guard let xy = HueResource.XY.sRGB(red: red, green: green, blue: blue) else { return nil }
        return .color(id: id, xy: xy)
    }

    func request(pairing: HuePairing) throws -> URLRequest {
        let resource: String
        let body: [String: Any]?
        switch self {
        case let .read(type):
            guard Self.readTypes.contains(type) else { throw HueError.invalidRequest }
            resource = "/\(type)"
            body = nil
        case let .room(id, on):
            resource = try Self.resource("grouped_light", id)
            body = ["on": ["on": on]]
        case let .brightness(id, percent):
            resource = try Self.resource("grouped_light", id)
            body = ["on": ["on": true], "dimming": ["brightness": try Self.bounded(percent, 1...100)]]
        case let .color(id, xy):
            guard xy.x >= 0, xy.y >= 0, xy.x + xy.y <= 1.00001 else { throw HueError.invalidRequest }
            resource = try Self.resource("grouped_light", id)
            body = ["on": ["on": true], "color": ["xy": ["x": try Self.bounded(xy.x, 0...1),
                                                         "y": try Self.bounded(xy.y, 0...1)]]]
        case let .scene(id, dynamic, brightness, fadeSeconds):
            resource = try Self.resource("scene", id)
            var recall: [String: Any] = ["action": dynamic ? "dynamic_palette" : "active"]
            if let brightness { recall["dimming"] = ["brightness": try Self.bounded(brightness, 1...100)] }
            if let fadeSeconds { recall["duration"] = fadeSeconds * 1000 }
            body = ["recall": recall]
        }
        return try Self.request(pairing: pairing, path: "/clip/v2/resource" + resource,
                                method: body == nil ? "GET" : "PUT", body: body)
    }

    static func scheduleBody(pairing: HuePairing, group: String, minutes: Int) throws -> [String: Any] {
        guard isScheduleGroup(group), (1...1439).contains(minutes) else { throw HueError.invalidRequest }
        return [
            "name": "Bento Room Off \(group.split(separator: "/").last ?? "")",
            "command": ["address": "/api/\(pairing.key)\(group)/action", "method": "PUT",
                        // The v1 API counts a transition in tenths of a second.
                        "body": ["on": false, "transitiontime": fadeSeconds * 10]],
            "localtime": String(format: "PT%02d:%02d:00", minutes / 60, minutes % 60),
            "autodelete": true
        ]
    }

    static func isScheduleGroup(_ group: String) -> Bool {
        group.range(of: #"^/groups/[0-9]+\z"#, options: .regularExpression) != nil
    }

    static func replaces(_ timer: [String: Any], with body: [String: Any]) -> Bool {
        guard let name = body["name"] as? String, timer["name"] as? String == name,
              let command = timer["command"] as? [String: Any],
              let expected = body["command"] as? [String: Any], let address = expected["address"] as? String else { return false }
        return command["address"] as? String == address && command["method"] as? String == "PUT"
            && (command["body"] as? [String: Any])?["on"] as? Bool == false
    }

    static func registrationRequest(pairing: HuePairing) throws -> URLRequest {
        var request = try request(pairing: pairing, path: "/api", method: "POST",
                                  body: ["devicetype": "bento#mac"])
        request.setValue(nil, forHTTPHeaderField: "hue-application-key")
        return request
    }

    static func request(pairing: HuePairing, path: String, method: String,
                        body: [String: Any]? = nil) throws -> URLRequest {
        var components = URLComponents()
        components.scheme = "https"
        components.host = pairing.host
        components.path = path
        guard let url = components.url else { throw HueError.invalidRequest }
        var request = URLRequest(url: url, timeoutInterval: 6)
        request.httpMethod = method
        request.setValue(pairing.key, forHTTPHeaderField: "hue-application-key")
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    private static func resource(_ type: String, _ id: String) throws -> String {
        guard UUID(uuidString: id) != nil else { throw HueError.invalidRequest }
        return "/\(type)/\(id)"
    }

    private static func bounded(_ value: Double, _ range: ClosedRange<Double>) throws -> Double {
        guard value.isFinite else { throw HueError.invalidRequest }
        return min(max(value, range.lowerBound), range.upperBound)
    }
}

enum HueError: LocalizedError, Equatable {
    case invalidRequest, disconnected, missingCredentials, unreachable, invalidResponse, linkButtonRequired,
         certificateChanged, credentialStorage
    /// The bridge answered, but not with success. `status` is the HTTP code
    /// when the refusal was an HTTP status, nil when it came in the body.
    case bridgeRejected(status: Int?)
    /// The bridge no longer accepts the app key (HTTP 401/403, or the v1
    /// "unauthorized user" error): only pairing again fixes it.
    case unauthorized(status: Int?)

    /// The error a non-2xx HTTP status stands for.
    static func status(_ code: Int) -> HueError {
        code == 401 || code == 403 ? .unauthorized(status: code) : .bridgeRejected(status: code)
    }

    /// Pairing again can recover from a missing key or a changed bridge identity.
    var needsPairing: Bool {
        switch self {
        case .unauthorized, .missingCredentials, .certificateChanged: return true
        default: return false
        }
    }

    var errorDescription: String? {
        switch self {
        case .invalidRequest: return "The Hue address, key, or action is invalid."
        case .disconnected: return "Connect your Hue bridge first."
        case .missingCredentials: return "Bento couldn't find the saved Hue key. Pair again to get a new key."
        case .unreachable: return "Bento couldn't reach the Hue bridge. Check the network and Bento's Local Network access."
        case .invalidResponse: return "The Hue bridge returned an unreadable response."
        case let .bridgeRejected(status):
            if let status {
                return "The Hue bridge answered \(status) (\(Self.reason(status))). Try again in a moment."
            }
            return "The Hue bridge refused the request."
        case let .unauthorized(status):
            let answered = status.map { " (answered \($0))" } ?? ""
            return "The Hue bridge no longer accepts Bento's app key\(answered). Pair again to get a new key."
        case .linkButtonRequired: return "Press the link button on the Hue bridge and try again."
        case .certificateChanged: return "The bridge certificate changed. Reconnect to the bridge you trust."
        case .credentialStorage: return "Bento could not save the Hue key in its settings folder."
        }
    }

    private static func reason(_ status: Int) -> String {
        switch status {
        case 404: return "not found"
        case 405: return "method not allowed"
        case 429: return "too many requests"
        case 500...599: return "bridge busy or failing"
        default: return HTTPURLResponse.localizedString(forStatusCode: status)
        }
    }

    /// Classifies a CLIP v2 error description or v1 error type in a reply
    /// body. Only "unauthorized user" (v1 type 1) means the key is bad.
    static func fromBody(descriptions: [String], v1Types: [Int] = []) -> HueError {
        let unauthorized = v1Types.contains(1)
            || descriptions.contains { $0.localizedCaseInsensitiveContains("unauthorized") }
        return unauthorized ? .unauthorized(status: nil) : .bridgeRejected(status: nil)
    }

    /// The v1 API answers errors with 200 and `[{"error":{"type":…}}]`.
    static func fromV1(_ data: Data) -> HueError? {
        guard let reply = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return nil }
        let errors = reply.compactMap { $0["error"] as? [String: Any] }
        guard !errors.isEmpty else { return nil }
        return fromBody(descriptions: errors.compactMap { $0["description"] as? String },
                        v1Types: errors.compactMap { $0["type"] as? Int })
    }
}

enum HueCredentialStore {
    /// The bridge app key lives in an owner-only file in Bento's Application
    /// Support folder, as Lights Out kept it. A Keychain item made by an app
    /// that no Apple team signs is bound to that exact build, so every Bento
    /// update would stop and ask for the login password to read it again.
    private static var keyURL: URL? {
        PrivateFileStore.containerURL?.appendingPathComponent("hue-app-key")
    }

    static func load() throws -> HuePairing? {
        guard let host = UserDefaults.standard.string(forKey: DefaultsKey.homeHueHost) else { return nil }
        let fingerprint = UserDefaults.standard.string(forKey: DefaultsKey.homeHueFingerprint)
        if let url = keyURL, let stored = try? String(contentsOf: url, encoding: .utf8),
           let pairing = HuePairing(host: host, key: stored, fingerprint: fingerprint) {
            return pairing
        }
        // Paired before the key moved out of Keychain: Lights Out's own copy
        // of the same bridge still holds it, so nothing has to be asked.
        if let legacy = try? legacySettings(), legacy.bridge.lowercased() == host.lowercased(),
           let pairing = HuePairing(host: host, key: legacy.username, fingerprint: fingerprint) {
            try? writeKey(pairing.key)
            return pairing
        }
        return nil
    }

    static func save(_ pairing: HuePairing) throws {
        try writeKey(pairing.key)
        UserDefaults.standard.set(pairing.host, forKey: DefaultsKey.homeHueHost)
        UserDefaults.standard.set(pairing.fingerprint, forKey: DefaultsKey.homeHueFingerprint)
    }

    static func disconnect(defaults: UserDefaults = .standard, keyURL: URL? = HueCredentialStore.keyURL) throws {
        if let url = keyURL, FileManager.default.fileExists(atPath: url.path) {
            do { try FileManager.default.removeItem(at: url) } catch { throw HueError.credentialStorage }
        }
        // Disconnect also opts out of automatically restoring the Lights Out pairing.
        defaults.set(true, forKey: DefaultsKey.homeLightsOutImported)
        defaults.removeObject(forKey: DefaultsKey.homeHueHost)
        defaults.removeObject(forKey: DefaultsKey.homeHueFingerprint)
        defaults.removeObject(forKey: DefaultsKey.homeFireplaceScene)
    }

    private static func writeKey(_ key: String) throws {
        guard let url = keyURL, let container = PrivateFileStore.containerURL,
              PrivateFileStore.createDirectory(at: container),
              PrivateFileStore.write(Data(key.utf8), to: url) else { throw HueError.credentialStorage }
    }

    static var legacyURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/LightsOut/hue.json")
    }

    static func legacySettings() throws -> LightsOutHueSettings {
        try JSONDecoder().decode(LightsOutHueSettings.self, from: Data(contentsOf: legacyURL))
    }
}

final class HueBridge {
    struct Envelope: Decodable {
        struct Issue: Decodable { let description: String? }
        /// One resource that does not match Bento's model (a field type a
        /// newer bridge changed) is skipped instead of failing the read.
        struct Lossy: Decodable {
            let resource: HueResource?
            init(from decoder: Decoder) throws { resource = try? HueResource(from: decoder) }
        }
        let errors: [Issue]
        let data: [Lossy]?

        var resources: [HueResource] { (data ?? []).compactMap(\.resource) }
    }

    /// Decodes a CLIP v2 reply, or names why it is not one.
    static func resources(from data: Data) throws -> [HueResource] {
        guard let envelope = try? JSONDecoder().decode(Envelope.self, from: data) else {
            // A wrong key can make some bridges return their v1 error envelope.
            throw HueError.fromV1(data) ?? .invalidResponse
        }
        guard envelope.errors.isEmpty else {
            throw HueError.fromBody(descriptions: envelope.errors.compactMap(\.description))
        }
        guard envelope.data != nil else { throw HueError.invalidResponse }
        return envelope.resources
    }

    private let pairing: HuePairing
    private let trust: BridgeTrust
    private let session: URLSession

    init(pairing: HuePairing) {
        self.pairing = pairing
        let trust = BridgeTrust(host: pairing.host, fingerprint: pairing.fingerprint)
        self.trust = trust
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCredentialStorage = nil
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: configuration, delegate: trust, delegateQueue: nil)
    }

    deinit { session.finishTasksAndInvalidate() }

    static func requestAppKey(host: String, before deadline: ContinuousClock.Instant) async throws -> HuePairing? {
        guard .now < deadline else { return nil }
        return try await withThrowingTaskGroup(of: HuePairing?.self) { group in
            group.addTask { try await register(host: host) }
            group.addTask {
                try await Task.sleep(until: deadline, clock: .continuous)
                return nil
            }
            defer { group.cancelAll() }
            return try await group.next() ?? nil
        }
    }

    private static func register(host: String) async throws -> HuePairing {
        guard let address = HuePairing(host: host, key: "unpaired") else { throw HueError.invalidRequest }
        let bridge = HueBridge(pairing: address)
        let data = try await bridge.exchange(HueOperation.registrationRequest(pairing: address))
        guard let reply = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw HueError.invalidResponse
        }
        for entry in reply {
            if let error = entry["error"] as? [String: Any], error["type"] as? Int == 101 {
                throw HueError.linkButtonRequired
            }
            if let success = entry["success"] as? [String: Any], let key = success["username"] as? String,
               let pairing = HuePairing(host: address.host, key: key, fingerprint: bridge.trust.fingerprint) {
                return pairing
            }
        }
        throw HueError.bridgeRejected(status: nil)
    }

    func snapshot() async throws -> HueSnapshot {
        var resources: [HueResource] = []
        for type in HueOperation.readTypes {
            resources += try await send(.read(type))
        }
        return HueSnapshot(resources: resources)
    }

    var verifiedPairing: HuePairing {
        var verified = pairing
        verified.fingerprint = trust.fingerprint
        return verified
    }

    @discardableResult func send(_ operation: HueOperation) async throws -> [HueResource] {
        let request = try operation.request(pairing: pairing)
        guard request.httpMethod == "GET" || trust.fingerprint != nil else {
            throw HueError.disconnected
        }
        return try Self.resources(from: try await exchange(request))
    }

    func scheduleOff(group: String, minutes: Int) async throws {
        guard trust.fingerprint != nil else { throw HueError.disconnected }
        let base = "/api/\(pairing.key)/schedules"
        let body = try HueOperation.scheduleBody(pairing: pairing, group: group, minutes: minutes)
        let existing = try await exchange(HueOperation.request(pairing: pairing, path: base, method: "GET"))
        guard let schedules = try? JSONSerialization.jsonObject(with: existing) as? [String: [String: Any]]
        else { throw HueError.fromV1(existing) ?? .invalidResponse }
        let reply = try await exchange(HueOperation.request(pairing: pairing, path: base, method: "POST", body: body))
        guard let result = try? JSONSerialization.jsonObject(with: reply) as? [[String: Any]],
              result.contains(where: { $0["success"] != nil })
        else { throw HueError.fromV1(reply) ?? .bridgeRejected(status: nil) }
        // Create the replacement before removing existing timers. Only Bento's
        // timers for this particular group are eligible for replacement.
        for (id, timer) in schedules where !id.isEmpty && id.utf8.allSatisfy({ (48...57).contains($0) })
            && HueOperation.replaces(timer, with: body) {
            let removed = try await exchange(HueOperation.request(pairing: pairing, path: "\(base)/\(id)", method: "DELETE"))
            guard let result = try? JSONSerialization.jsonObject(with: removed) as? [[String: Any]],
                  result.contains(where: { $0["success"] != nil })
            else { throw HueError.fromV1(removed) ?? .bridgeRejected(status: nil) }
        }
    }

    private func exchange(_ request: URLRequest) async throws -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            if trust.rejected { throw HueError.certificateChanged }
            // Transport errors can contain the full v1 route, which has the key.
            if error is CancellationError || Task.isCancelled { throw CancellationError() }
            throw HueError.unreachable
        }
        guard let response = response as? HTTPURLResponse else { throw HueError.invalidResponse }
        guard (200..<300).contains(response.statusCode) else { throw HueError.status(response.statusCode) }
        return data
    }

    // Hue presents its private certificate when reached by IP. Pin the exact
    // certificate on the first explicitly connected address and refuse changes.
    private final class BridgeTrust: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        let host: String
        private let lock = NSLock()
        private var pinned: String?
        private var changed = false

        init(host: String, fingerprint: String?) {
            self.host = host
            self.pinned = fingerprint
        }

        var fingerprint: String? { lock.withLock { pinned } }
        var rejected: Bool { lock.withLock { changed } }

        func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
            let protection = challenge.protectionSpace
            guard protection.authenticationMethod == NSURLAuthenticationMethodServerTrust,
                  protection.host.caseInsensitiveCompare(host) == .orderedSame,
                  let trust = protection.serverTrust,
                  let certificate = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first else {
                completionHandler(.cancelAuthenticationChallenge, nil)
                return
            }
            let hash = SHA256.hash(data: SecCertificateCopyData(certificate) as Data)
                .map { String(format: "%02x", $0) }.joined()
            let allowed = lock.withLock {
                if let pinned, pinned != hash {
                    changed = true
                    return false
                }
                pinned = hash
                return true
            }
            completionHandler(allowed ? .useCredential : .cancelAuthenticationChallenge,
                              allowed ? URLCredential(trust: trust) : nil)
        }

        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
}
