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
    /// A lock ended while the helper was off, so its sites may still be
    /// blocked. Only the helper can confirm that they aren't.
    @Published private(set) var cleanupUnconfirmed = false
    /// When the lock ends, unaffected by clock changes.
    private var lockDeadline: ContinuousClock.Instant?
    private var expiry: Task<Void, Never>?

    private var service: SMAppService {
        SMAppService.daemon(plistName: FanControlIdentifiers.plistName)
    }

    private init() {}

    func refresh() {
        state = service.status
        guard !isWorking else { return }
        guard state == .enabled else { waitWithoutHelper(); return }
        send { $0.focusBlockStatus(withReply: $1) }
    }

    /// Without the helper, a finished lock must still let go of Focus and
    /// offer to set the helper up again.
    private func waitWithoutHelper() {
        guard let lockDeadline else { return }
        expiry?.cancel()
        let remaining = (lockDeadline - .now) / .seconds(1)
        if remaining > 0 {
            scheduleRefresh(after: remaining + 0.5)
        } else {
            self.lockDeadline = nil
            endsAt = nil
            cleanupUnconfirmed = true
        }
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

    private func requestEnded(_ reply: FocusHardBlockReply?, completion: ((TimeInterval) -> Void)?) {
        isWorking = false
        guard let reply else {
            message = "Bento couldn’t confirm the lock. Check the system helper and refresh."
            // The helper may have been turned off during the request. Asking
            // it again wouldn't help then.
            state = service.status
            guard state == .enabled else { waitWithoutHelper(); return }
            retryOrWait(after: nil)
            return
        }
        retryOrWait(after: reply)
        if reply.error != .hostsUnavailable {
            endsAt = reply.remaining > 0 ? Date().addingTimeInterval(reply.remaining) : nil
            lockDeadline = reply.remaining > 0 ? .now + .seconds(reply.remaining) : nil
        }
        // The helper removes a finished lock's sites before it replies.
        if reply.error == nil { cleanupUnconfirmed = false }
        switch reply.error {
        case .invalidRequest: message = "Choose valid hostnames and a duration from 1 to 180 minutes."
        case .alreadyRunning: message = "A hard lock is already running."
        case .hostsConflict: message = "At least one website already has a system hosts entry. Choose a different list."
        case .hostsUnavailable: message = "Bento couldn’t safely read or change the system hosts file."
        case .serviceUpdating: message = "The system helper is updating. Try again once it’s ready."
        case nil:
            if reply.remaining > 0 { completion?(reply.remaining) }
        }
    }

    private func retryOrWait(after reply: FocusHardBlockReply?) {
        expiry?.cancel()
        if let delay = FocusHardBlockReply.refreshDelay(for: reply, previouslyLocked: endsAt != nil) {
            scheduleRefresh(after: delay)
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
                self?.requestEnded(reply, completion: completion)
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
