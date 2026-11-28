// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation
import IOKit.pwr_mgt

/// XPC adapter for charging and macOS power mode. Runs on the fan daemon's
/// serial queue, so a charge request cannot race helper unregistration.
final class PowerControlEndpoint {
    private let lease = PowerControlLease()
    private let queue: DispatchQueue
    private let onIdle: () -> Void
    private var timer: DispatchSourceTimer?
    private var powerPort: IONotificationPortRef?
    private var powerNotifier: io_object_t = 0
    private var rootPort: io_connect_t = 0

    init(queue: DispatchQueue, onIdle: @escaping () -> Void) {
        self.queue = queue
        self.onIdle = onIdle
        observeSystemPower()
    }

    /// Bento: system sleep reaches the daemon directly, so the charge limit
    /// holds through sleep whether or not Bento's own notice arrived first.
    private func observeSystemPower() {
        let context = Unmanaged.passUnretained(self).toOpaque()
        rootPort = IORegisterForSystemPower(context, &powerPort, { context, _, message, argument in
            guard let context else { return }
            let endpoint = Unmanaged<PowerControlEndpoint>.fromOpaque(context).takeUnretainedValue()
            endpoint.systemPower(message, argument: argument)
        }, &powerNotifier)
        guard rootPort != 0, let powerPort else { return }
        IONotificationPortSetDispatchQueue(powerPort, queue)
    }

    private func systemPower(_ message: natural_t, argument: UnsafeMutableRawPointer?) {
        // iokit_common_msg(0x270/0x280/0x300); the C macros don't import.
        let canSystemSleep: natural_t = 0xE000_0270, systemWillSleep: natural_t = 0xE000_0280
        let systemHasPoweredOn: natural_t = 0xE000_0300
        switch message {
        case canSystemSleep:
            IOAllowPowerChange(rootPort, Int(bitPattern: argument))
        case systemWillSleep:
            lease.systemWillSleep()
            IOAllowPowerChange(rootPort, Int(bitPattern: argument))
        case systemHasPoweredOn:
            lease.systemDidPowerOn()
        default:
            break
        }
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
