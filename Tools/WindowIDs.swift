// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

// Lists on-screen window ids for an app, for `screencapture -l <id>`.
// Usage: swift Tools/WindowIDs.swift "Bento (Dev launcher)"
import CoreGraphics
import Foundation

let owner = CommandLine.arguments.dropFirst().first ?? "Bento"
let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
for window in info where (window[kCGWindowOwnerName as String] as? String) == owner {
    let id = window[kCGWindowNumber as String] as? Int ?? 0
    let layer = window[kCGWindowLayer as String] as? Int ?? 0
    let bounds = window[kCGWindowBounds as String] as? [String: CGFloat] ?? [:]
    let name = window[kCGWindowName as String] as? String ?? ""
    print("\(id)\tlayer=\(layer)\t\(Int(bounds["Width"] ?? 0))x\(Int(bounds["Height"] ?? 0))\t\(name)")
}
