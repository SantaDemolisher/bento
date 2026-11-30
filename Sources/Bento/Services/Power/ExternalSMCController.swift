// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Darwin
import Foundation

enum ExternalSMCController: String, Codable, Equatable {
    case alDente = "AlDente"
    case alForno = "AlForno"
    case batteryToolkit = "Battery Toolkit"
    case macsFanControl = "Macs Fan Control"
    case tgPro = "TG Pro"

    enum Domain { case charging, fans }

    var domain: Domain {
        switch self {
        case .alDente, .alForno, .batteryToolkit: return .charging
        case .macsFanControl, .tgPro: return .fans
        }
    }

    static func identify(executable: String) -> Self? {
        switch (executable as NSString).lastPathComponent.lowercased() {
        case "aldente", "aldente pro", "com.apphousekitchen.aldente-pro.helper",
            "com.apphousekitchen.aldente.helper": return .alDente
        case "alforno", "alfornohelper", "com.sachinmitra.alforno.helper": return .alForno
        case "battery toolkit", "batterytoolkit", "com.mhaeuser.batterytoolkit.helper": return .batteryToolkit
        case "macs fan control", "com.crystalidea.macsfancontrol.smcwrite": return .macsFanControl
        case "tg pro", "com.tunabellysoftware.tgpro.helper": return .tgPro
        default: return nil
        }
    }

    /// A daemon plist on disk is not evidence of ownership. Inspect live
    /// executable paths, including root daemons, without launching a subprocess.
    static func active(in domain: Domain) -> Self? {
        let capacity = Int(proc_listallpids(nil, 0)) + 128
        guard capacity > 128 else { return nil }
        var pids = [pid_t](repeating: 0, count: capacity)
        let count = proc_listallpids(&pids, Int32(capacity * MemoryLayout<pid_t>.stride))
        var path = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        for pid in pids.prefix(Int(max(0, count))) where pid > 0 {
            guard proc_pidpath(pid, &path, UInt32(path.count)) > 0,
                  let controller = identify(executable: String(cString: path)),
                  controller.domain == domain else { continue }
            return controller
        }
        return nil
    }
}
