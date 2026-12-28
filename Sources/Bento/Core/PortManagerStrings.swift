// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

struct PortManagerFeatureStrings {
    let title = "Port Manager"
    let filter = "Filter by port, process, or PID"
    let openFormat = "%d open"
    let empty = "No listening ports found"
    let emptyHint = "Try refreshing or changing your search."
    let listeningCaption = "Your listening ports"
    let kill = "Kill"
    let forceKill = "Force Kill"
    let loadFailed = "Could not read listening ports. Try refreshing."
    let refresh = "Refresh"
    let copyPort = "Copy port"
    let copyAddress = "Copy address:port"
    let terminateFormat = "Terminate %@?"
    let terminateMessageFormat = "This closes port %d by terminating PID %d."
    let hubDescription = "View active listening ports and, with Kill Process installed, terminate the processes using them"
    let allInterfaces = "All interfaces"
    let allInterfacesHelp = "Listening on every network interface, so other devices on the network may be able to connect."
}

extension FeatureStrings {
    static func portManager(_ language: AppLanguage) -> PortManagerFeatureStrings { .enUS }
}

extension PortManagerFeatureStrings {

    static let enUS = PortManagerFeatureStrings()
}
