// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// XPC adapter for charging and macOS power mode. Runs on the fan daemon's
/// serial queue, so a charge request cannot race helper unregistration.
final class PowerControlEndpoint {
    private let lease = PowerControlLease()
    private let queue: DispatchQueue
    private let onIdle: () -> Void
    private var timer: DispatchSourceTimer?

    init(queue: DispatchQueue, onIdle: @escaping () -> Void) {
        self.queue = queue
        self.onIdle = onIdle
    }

    var isIdle: Bool { lease.isIdle }

    func recover() {
        lease.recoverAbandoned()
        updateWatchdog()
    }

    func status(_ reply: (Data) -> Void) {
        reply(PowerControlReply.encode(lease.status()))
    }

    func apply(_ data: Data, session: UUID, canStart: Bool, reply: (Data) -> Void) {
        let response: PowerControlReply
        if !canStart {
            response = PowerControlReply(failure: .busy)
        } else if data.count <= 512, let request = try? JSONDecoder().decode(PowerControlRequest.self, from: data) {
            response = lease.apply(request, session: session)
        } else {
            response = PowerControlReply(failure: .invalidRequest)
        }
        updateWatchdog()
        reply(PowerControlReply.encode(response))
    }

    @discardableResult
    func release(session: UUID? = nil) -> Bool {
        let succeeded = lease.release(session: session)
        updateWatchdog()
        return succeeded
    }

    func lowPowerMode(_ enabled: Bool, scope: String, canStart: Bool, reply: (Data) -> Void) {
        guard canStart, let scope = PowerModeScope(rawValue: scope) else {
            reply(PowerControlReply.encode(PowerControlReply(failure: .invalidRequest)))
            return
        }
        let succeeded = PowerHardware.setLowPowerMode(enabled, scope: scope)
        reply(PowerControlReply.encode(PowerControlReply(failure: succeeded ? nil : .writeFailed)))
    }

    private func updateWatchdog() {
        if isIdle, let timer {
            timer.cancel()
            self.timer = nil
            onIdle()
        } else if !isIdle, timer == nil {
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + 5, repeating: 5, leeway: .milliseconds(200))
            timer.setEventHandler { [weak self] in
                self?.lease.watchdog()
                self?.updateWatchdog()
            }
            self.timer = timer
            timer.resume()
        }
    }
}
