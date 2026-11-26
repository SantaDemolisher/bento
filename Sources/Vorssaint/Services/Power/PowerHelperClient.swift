// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation
import ServiceManagement

/// A separate connection to the same helper lets charging stop independently
/// of fans. Losing this connection releases only this client's charging lease.
final class PowerHelperClient {
    static var service: SMAppService { .daemon(plistName: FanControlIdentifiers.plistName) }

    private var connection: NSXPCConnection?

    func disconnect() {
        connection?.invalidate()
        connection = nil
    }

    func send(_ operation: (FanControlXPCProtocol, @escaping (Data) -> Void) -> Void,
              completion: @escaping (PowerControlReply?) -> Void) {
        if connection == nil {
            let link = NSXPCConnection(machServiceName: FanControlIdentifiers.helperID, options: .privileged)
            link.remoteObjectInterface = NSXPCInterface(with: FanControlXPCProtocol.self)
            link.setCodeSigningRequirement(FanControlIdentifiers.helperCodeRequirement)
            link.activate()
            connection = link
        }
        guard let connection else { completion(nil); return }
        var finished = false
        let finish: (PowerControlReply?) -> Void = { [weak self, weak connection] result in
            DispatchQueue.main.async {
                guard !finished else { return }
                finished = true
                if result == nil, let connection, self?.connection === connection {
                    self?.disconnect()
                }
                completion(result)
            }
        }
        guard let remote = connection.remoteObjectProxyWithErrorHandler({ _ in finish(nil) })
                as? FanControlXPCProtocol else { finish(nil); return }
        operation(remote) { data in finish(try? JSONDecoder().decode(PowerControlReply.self, from: data)) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { if !finished { finish(nil) } }
    }
}
