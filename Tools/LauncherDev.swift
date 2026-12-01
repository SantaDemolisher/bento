// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

// Drives a Developer build's launcher without its global shortcut.
// Usage: swift Tools/LauncherDev.swift <dev-suffix> <command> [<command> …]
//   commands: open, hide, query:<text>, type:<text>, keys:<text>, down, up, actions, run,
//             back, category:<source>, reset, metrics:<path>, wait:<seconds>
// Example: swift Tools/LauncherDev.swift launcher open "type:safari" "metrics:/tmp/m.json"
import Foundation

let arguments = Array(CommandLine.arguments.dropFirst())
guard let suffix = arguments.first else {
    FileHandle.standardError.write("usage: LauncherDev.swift <dev-suffix> <command>…\n".data(using: .utf8)!)
    exit(2)
}
let name = Notification.Name("com.sachinmitra.bento.dev.\(suffix).launcher")
for command in arguments.dropFirst() {
    if command.hasPrefix("wait:"), let seconds = Double(command.dropFirst(5)) {
        Thread.sleep(forTimeInterval: seconds)
        continue
    }
    DistributedNotificationCenter.default().postNotificationName(
        name, object: command, userInfo: nil, deliverImmediately: true)
    Thread.sleep(forTimeInterval: 0.15)
}
