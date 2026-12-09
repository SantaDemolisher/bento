// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Whether macOS 26's per-app "Allow in the Menu Bar" switch lets our status items in. With it off
/// the item is never placed and recovery must point at the switch (#1394).
enum MenuBarAllowanceSupport {
    enum Allowance: Equatable {
        case allowed
        case disallowed
        /// No entry for the app, no flag on it, or a store this build cannot
        /// read. Never treated as a verdict either way.
        case unknown
    }

    static let groupContainerPlistPath = "Library/Group Containers/group.com.apple.controlcenter"
        + "/Library/Preferences/group.com.apple.controlcenter.plist"

    /// The verdict for one bundle id; only the `{location:, isAllowed:}` record shape carries the flag.
    static func allowance(forBundleID bundleID: String, trackedApplications: [Any]) -> Allowance {
        for case let entry as [String: Any] in trackedApplications {
            guard let location = entry["location"] as? [String: Any],
                  let bundle = location["bundle"] as? [String: Any],
                  bundle["_0"] as? String == bundleID else { continue }
            guard let allowed = entry["isAllowed"] as? Bool else { return .unknown }
            return allowed ? .allowed : .disallowed
        }
        return .unknown
    }

    /// Control Center's plist nests `trackedApplications` as a binary plist stored as data.
    static func allowance(forBundleID bundleID: String, groupContainerPlist data: Data) -> Allowance {
        guard let outer = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let innerData = outer["trackedApplications"] as? Data,
              let inner = try? PropertyListSerialization.propertyList(from: innerData, format: nil) as? [Any]
        else { return .unknown }
        return allowance(forBundleID: bundleID, trackedApplications: inner)
    }

    /// Read from the file: UserDefaults can't resolve Control Center's app group from here.
    static func currentAllowance(bundleID: String? = Bundle.main.bundleIdentifier,
                                 home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Allowance {
        guard let bundleID,
              let data = try? Data(contentsOf: home.appendingPathComponent(groupContainerPlistPath))
        else { return .unknown }
        return allowance(forBundleID: bundleID, groupContainerPlist: data)
    }
}
