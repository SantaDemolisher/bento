// SPDX-License-Identifier: GPL-3.0-or-later

import Combine
import Foundation
import ServiceManagement

final class FocusHardBlockClient: ObservableObject {
    static let shared = FocusHardBlockClient()

    @Published private(set) var state: SMAppService.Status = .notRegistered
    @Published private(set) var endsAt: Date?
    @Published private(set) var isWorking = false
    @Published var message: String?
    private var expiry: Task<Void, Never>?

    private var service: SMAppService {
        SMAppService.daemon(plistName: FanControlIdentifiers.plistName)
    }

    private init() {}

    func refresh() {
        state = service.status
        guard !isWorking else { return }
        guard state == .enabled else {
            // Only the helper can unblock sites. Without it, a finished lock
            // must still let go of Focus and offer to set the helper up again.
            guard let endsAt else { return }
            expiry?.cancel()
            let remaining = endsAt.timeIntervalSinceNow
            if remaining > 0 {
                scheduleRefresh(after: remaining + 0.5)
            } else {
                self.endsAt = nil
                message = "The lock ended, but some sites may stay blocked until the system helper is on again."
            }
            return
        }
        send { $0.focusBlockStatus(withReply: $1) }
    }

    /// Called exclusively from the explicitly labelled Settings button.
    func enable() {
        state = service.status
        switch state {
        case .enabled: refresh()
        case .requiresApproval: SMAppService.openSystemSettingsLoginItems()
        case .notRegistered, .notFound:
            // The registration is shared with Fan Control. Keep it available
            // when the user uninstalls the fan feature alone.
            UserDefaults.standard.set(true, forKey: DefaultsKey.focusRequestsHelper)
            do {
                try service.register()
                refresh()
                if state == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            } catch {
                UserDefaults.standard.removeObject(forKey: DefaultsKey.focusRequestsHelper)
                state = service.status
                message = "Bento couldn’t register the system helper."
            }
        @unknown default:
            message = "The system helper is unavailable."
        }
    }

    func start(domains: [String], minutes: Int, completion: @escaping (TimeInterval) -> Void) {
        state = service.status
        guard state == .enabled, !isWorking, endsAt.map({ $0 <= Date() }) ?? true,
              let data = try? JSONEncoder().encode(FocusHardBlockRequest(domains: domains, minutes: minutes))
        else { return }
        UserDefaults.standard.set(true, forKey: DefaultsKey.focusRequestsHelper)
        send({ $0.startFocusBlock(data, withReply: $1) }, completion: completion)
    }

    private func scheduleRefresh(after delay: TimeInterval) {
        expiry = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(delay), clock: .continuous) }
            catch { return }
            self?.refresh()
        }
    }

    private func send(_ operation: (FanControlXPCProtocol, @escaping (Data) -> Void) -> Void,
                      completion: ((TimeInterval) -> Void)? = nil) {
        isWorking = true
        message = nil
        let connection = NSXPCConnection(machServiceName: FanControlIdentifiers.helperID, options: .privileged)
        connection.remoteObjectInterface = NSXPCInterface(with: FanControlXPCProtocol.self)
        connection.setCodeSigningRequirement(FanControlIdentifiers.helperCodeRequirement)
        var finished = false
        let finish: (FocusHardBlockReply?) -> Void = { [weak self] reply in
            DispatchQueue.main.async {
                guard !finished else { return }
                finished = true
                connection.invalidate()
                guard let self else { return }
                self.isWorking = false
                self.expiry?.cancel()
                if let delay = FocusHardBlockReply.refreshDelay(for: reply, previouslyLocked: self.endsAt != nil) {
                    self.scheduleRefresh(after: delay)
                }
                guard let reply else {
                    self.message = "Bento couldn’t confirm the lock. Check the system helper and refresh."
                    return
                }
                if reply.error != .hostsUnavailable {
                    self.endsAt = reply.remaining > 0 ? Date().addingTimeInterval(reply.remaining) : nil
                }
                switch reply.error {
                case .invalidRequest: self.message = "Choose valid hostnames and a duration from 1 to 180 minutes."
                case .alreadyRunning: self.message = "A hard lock is already running."
                case .hostsConflict: self.message = "At least one website already has a system hosts entry. Choose a different list."
                case .hostsUnavailable: self.message = "Bento couldn’t safely read or change the system hosts file."
                case .serviceUpdating: self.message = "The system helper is updating. Try again once it’s ready."
                case nil:
                    if reply.remaining > 0 { completion?(reply.remaining) }
                }
            }
        }
        connection.interruptionHandler = { finish(nil) }
        connection.activate()
        if let proxy = connection.remoteObjectProxyWithErrorHandler({ _ in finish(nil) }) as? FanControlXPCProtocol {
            operation(proxy) { finish(try? JSONDecoder().decode(FocusHardBlockReply.self, from: $0)) }
        } else {
            finish(nil)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 7) { finish(nil) }
    }
}
