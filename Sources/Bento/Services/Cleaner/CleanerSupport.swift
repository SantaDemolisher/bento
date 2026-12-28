// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Pure decision logic for the junk cleaner. A leftover needs a bundle
/// identifier that is not Apple's, not Bento's, and not owned by any installed app.
enum CleanerSupport {
    /// Display order. Append new cases: the raw value is a stable identity.
    enum Category: Int, CaseIterable, Identifiable {
        case leftovers, loginItems, caches, logs, developer, trash, deviceBackups, screenshots

        var id: Int { rawValue }
    }

    /// Set on the main thread, read by the scan between categories.
    final class ScanCancellation {
        private let lock = NSLock()
        private var cancelled = false

        var isCancelled: Bool {
            lock.lock()
            defer { lock.unlock() }
            return cancelled
        }

        func cancel() {
            lock.lock()
            cancelled = true
            lock.unlock()
        }
    }

    /// Infrastructure embedded in other vendors' apps (updaters, crash
    /// reporters, analytics), never attributable to one uninstalled app.
    static let sharedInfrastructurePrefixes = [
        "org.sparkle-project", "com.plausiblelabs", "com.crashlytics",
        "com.segment", "io.sentry", "com.amplitude", "com.rollbar",
        "com.google.keystone", "com.google.softwareupdate", "org.cups",
        "org.swift",
    ]

    /// Never junk owners: the system's domains in any wrapping, Bento, and
    /// shared infrastructure.
    static func isProtectedBundleID(_ id: String) -> Bool {
        let lowered = id.lowercased()
        let wrapped = "." + lowered + "."
        if wrapped.contains(".com.apple.") || wrapped.contains(".com.sachinmitra.bento.")
            || wrapped.contains(".developer.apple.") || wrapped.contains(".is.workflow.") {
            return true
        }
        if lowered == "com.apple" || lowered.hasPrefix("vorss.") {
            return true
        }
        // A domain ends at a dot: com.segment covers com.segment.analytics,
        // not the unrelated com.segmentfault.
        return sharedInfrastructurePrefixes.contains { lowered == $0 || lowered.hasPrefix($0 + ".") }
    }

    /// Whether a name is shaped like a reverse-DNS bundle identifier. Plain
    /// names are never matched: too easy to hit living app data.
    static func looksLikeBundleID(_ name: String) -> Bool {
        let parts = name.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 2 else { return false }
        for part in parts {
            guard !part.isEmpty else { return false }
            for scalar in part.unicodeScalars {
                let ok = (scalar >= "a" && scalar <= "z") || (scalar >= "A" && scalar <= "Z")
                    || (scalar >= "0" && scalar <= "9") || scalar == "-" || scalar == "_"
                guard ok else { return false }
            }
        }
        return true
    }

    /// Ten uppercase letters and digits, dropped from group container names.
    static func isTeamIdentifier(_ raw: String) -> Bool {
        let value = raw.uppercased()
        guard raw == value, value.count == 10 else { return false }
        return value.unicodeScalars.allSatisfy {
            ($0 >= "A" && $0 <= "Z") || ($0 >= "0" && $0 <= "9")
        }
    }

    /// The owning bundle identifier of a Library entry name, after stripping
    /// known wrappers and payload suffixes; nil when it is not clear.
    static func bundleIDCandidate(fromEntryName rawName: String) -> String? {
        var name = rawName
        // Strip only one extension, so com.vendor.Service.plist stays com.vendor.Service.
        let lowered = name.lowercased()
        if let suffix = [".plist", ".log", ".savedState", ".binarycookies", ".prefPane",
                         ".qlgenerator", ".mdimporter", ".service", ".appex",
                         ".plugin", ".webplugin", ".saver", ".colorPicker",
                         ".wdgt", ".app", ".framework", ".component", ".vst",
                         ".vst3", ".clap", ".dpm", ".aaxplugin", ".dictionary",
                         ".safariextz", ".mailbundle"].first(where: { lowered.hasSuffix($0.lowercased()) }) {
            name.removeLast(suffix.count)
        }
        name = strippingTrailingUUIDComponent(name)
        for prefix in ["group.", "systemgroup."] where name.hasPrefix(prefix) {
            name.removeFirst(prefix.count)
        }
        let parts = name.split(separator: ".")
        if parts.count >= 3, isTeamIdentifier(String(parts[0])) {
            name = parts.dropFirst().joined(separator: ".")
        }
        return isAttributableBundleID(name) ? name : nil
    }

    /// Dotted, every component non-empty, and no UUID left in it.
    static func isAttributableBundleID(_ name: String) -> Bool {
        !containsUUIDComponent(name) && looksLikeBundleID(name)
            && name.split(separator: ".").allSatisfy { part in
                part.unicodeScalars.contains {
                    ($0 >= "a" && $0 <= "z") || ($0 >= "A" && $0 <= "Z")
                }
            }
    }

    static func isDirectChild(_ url: URL, of root: URL) -> Bool {
        url.standardizedFileURL.deletingLastPathComponent().path
            == root.standardizedFileURL.path
    }

    /// The trailing Mac UUID of a ByHost preference.
    static func strippingTrailingUUIDComponent(_ name: String) -> String {
        guard let lastDot = name.lastIndex(of: ".") else { return name }
        let last = String(name[name.index(after: lastDot)...])
        guard last.count == 36, containsUUIDComponent(last) else { return name }
        return String(name[..<lastDot])
    }

    /// Shared-container wrappers need signature evidence the Cleaner lacks.
    static func hasSharedContainerWrapper(_ rawName: String) -> Bool {
        let lowered = rawName.lowercased()
        if lowered.hasPrefix("group.") || lowered.hasPrefix("systemgroup.") {
            return true
        }
        guard let first = rawName.split(separator: ".").first else { return false }
        return isTeamIdentifier(String(first))
    }

    /// Whether the name carries a dashed UUID (8-4-4-4-12 hex groups).
    static func containsUUIDComponent(_ name: String) -> Bool {
        let lengths = [8, 4, 4, 4, 12]
        let scalars = Array(name.unicodeScalars)
        var index = 0
        while index < scalars.count {
            var cursor = index
            var matched = true
            for (group, length) in lengths.enumerated() {
                for _ in 0..<length {
                    guard cursor < scalars.count, isHexDigit(scalars[cursor]) else { matched = false; break }
                    cursor += 1
                }
                guard matched else { break }
                if group < lengths.count - 1 {
                    guard cursor < scalars.count, scalars[cursor] == "-" else { matched = false; break }
                    cursor += 1
                }
            }
            if matched { return true }
            index += 1
        }
        return false
    }

    private static func isHexDigit(_ scalar: Unicode.Scalar) -> Bool {
        (scalar >= "0" && scalar <= "9") || (scalar >= "a" && scalar <= "f") || (scalar >= "A" && scalar <= "F")
    }

    /// Code-hosting namespaces shared by unrelated developers.
    private static let hostingNamespaces: Set<String> = [
        "github", "gitlab", "bitbucket", "sourceforge", "googlecode",
    ]

    /// Whether the first two components match an installed identifier's, so
    /// an installed com.maker.editor keeps com.maker.updater alive.
    static func sharesVendorNamespace(candidate: String, withInstalled installed: Set<String>) -> Bool {
        guard let namespacePrefix = vendorNamespace(of: candidate.lowercased()) else { return false }
        return installed.contains { vendorNamespace(of: $0) == namespacePrefix }
    }

    private static func vendorNamespace(of id: String) -> String? {
        let parts = id.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        let vendor = String(parts[1])
        guard !hostingNamespaces.contains(vendor) else { return nil }
        return parts[0] + "." + parts[1]
    }

    /// Exact id or a dot-boundary prefix in either direction.
    static func isOwned(candidate: String, byInstalled installed: Set<String>) -> Bool {
        let lowered = candidate.lowercased()
        if installed.contains(lowered) { return true }
        for id in installed {
            if lowered.hasPrefix(id + ".") || id.hasPrefix(lowered + ".") { return true }
        }
        return false
    }

    /// A domain-named support folder: net.battle.app keeps Battle.net.
    static func isOwnedSupportDomain(_ name: String, byInstalled installed: Set<String>) -> Bool {
        let parts = name.lowercased().split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty,
              !hostingNamespaces.contains(String(parts[0])) else { return false }
        let namespace = "\(parts[1]).\(parts[0])"
        let prefix = namespace + "."
        return installed.contains(namespace) || installed.contains { $0.hasPrefix(prefix) }
    }

    /// The absolute executable paths a launchd plist points at.
    static func executablePaths(inLaunchPlist plist: [String: Any]) -> [String] {
        var paths: [String] = []
        if let program = plist["Program"] as? String, program.hasPrefix("/") {
            paths.append(program)
        }
        if let arguments = plist["ProgramArguments"] as? [Any],
           let first = arguments.first as? String, first.hasPrefix("/") {
            paths.append(first)
        }
        // A relative BundleProgram cannot be resolved here.
        if let bundleProgram = plist["BundleProgram"] as? String, bundleProgram.hasPrefix("/") {
            paths.append(bundleProgram)
        }
        return paths
    }

    /// Apple's agents and plists naming no executable are never offered.
    static func launchPlistIsRemovableOrphan(label: String?,
                                             executables: [String],
                                             executableIsConfirmedAbsent: (String) -> Bool) -> Bool {
        if let label, isProtectedBundleID(label) { return false }
        guard !executables.isEmpty else { return false }
        // An external volume may be unmounted, so absence there is inconclusive.
        return executables.allSatisfy { !$0.hasPrefix("/Volumes/") && executableIsConfirmedAbsent($0) }
    }

    // MARK: - Forgotten screenshots

    /// Set by macOS on every capture it saves.
    static let screenCaptureAttribute = "com.apple.metadata:kMDItemIsScreenCapture"

    /// kMDItemLastUsedDate as a timespec.
    static let lastUsedDateAttribute = "com.apple.lastuseddate#PS"

    /// The screenshot location setting, or the Desktop.
    static func screenshotFolder(location: String?, home: String) -> String {
        let trimmed = location?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.isEmpty else { return home + "/Desktop" }
        if trimmed == "~" { return home }
        if trimmed.hasPrefix("~/") { return home + trimmed.dropFirst() }
        guard trimmed.hasPrefix("/") else { return home + "/Desktop" }
        return trimmed
    }

    static func isScreenCaptureFlag(_ data: Data) -> Bool {
        guard let value = try? PropertyListSerialization.propertyList(from: data, format: nil) else {
            return false
        }
        if let flag = value as? Bool { return flag }
        if let number = value as? NSNumber { return number.intValue == 1 }
        return false
    }

    static func lastUsedDate(fromAttribute data: Data) -> Date? {
        guard data.count >= 16 else { return nil }
        var seconds: Int64 = 0
        var nanoseconds: Int64 = 0
        for index in 0..<8 {
            seconds |= Int64(data[data.startIndex + index]) << (8 * index)
            nanoseconds |= Int64(data[data.startIndex + 8 + index]) << (8 * index)
        }
        guard seconds > 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(seconds) + TimeInterval(nanoseconds) / 1e9)
    }

    /// The capture time, its hour, and the whole tail (some day periods contain digits).
    private static let captureTimePattern = try? NSRegularExpression(
        pattern: #"(\d{1,2})\.\d{2}\.\d{2}(.*)$"#)

    /// Only these spaces are dropped, so a pasted zero-width character still counts.
    private static let captureSpaces = CharacterSet(charactersIn: " \u{00A0}\u{202F}")

    /// Every day period macOS writes in any language, normalized.
    private static let dayPeriodSymbols: Set<String> = {
        var symbols: Set<String> = []
        for identifier in Locale.availableIdentifiers {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: identifier)
            if let morning = formatter.amSymbol { symbols.insert(comparableDayPeriod(morning)) }
            if let afternoon = formatter.pmSymbol { symbols.insert(comparableDayPeriod(afternoon)) }
        }
        symbols.remove("")
        return symbols
    }()

    /// Lowercased without spacing; every other mark must survive.
    static func comparableDayPeriod(_ text: String) -> String {
        text.lowercased().unicodeScalars.reduce(into: "") { result, scalar in
            if !captureSpaces.contains(scalar) { result.unicodeScalars.append(scalar) }
        }
    }

    /// Nothing, or a day period valid for that hour (none past twelve).
    static func isCaptureDayPeriod(_ text: String, hour: Int) -> Bool {
        let comparable = comparableDayPeriod(text)
        if comparable.isEmpty { return true }
        guard (1...12).contains(hour) else { return false }
        return dayPeriodSymbols.contains(comparable)
    }

    /// The collision suffix macOS appends when a name is already taken.
    private static let captureCopyIndexPattern = try? NSRegularExpression(
        pattern: #"\s*\(\d+\)$"#)

    /// Holds the name Bento gave a screenshot from what it shows.
    static let givenNameAttribute = "com.sachinmitra.bento.given-name"

    /// Whether nobody has named the capture: it has its first name, or still
    /// the one Bento gave it.
    static func screenshotKeepsGivenName(_ name: String, given: String?, created: Date) -> Bool {
        given == name || screenshotKeepsDefaultName(name, created: created)
    }

    /// Whether a capture keeps the exact name macOS gave it; any rename,
    /// including "... copy.png", means the user decided about it.
    static func screenshotKeepsDefaultName(_ name: String, created: Date,
                                           timeZone: TimeZone = .current) -> Bool {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        guard name.contains(formatter.string(from: created)) else { return false }

        let base = strippingCaptureCopyIndex((name as NSString).deletingPathExtension)
        guard let captureTimePattern else { return true }
        let range = NSRange(base.startIndex..<base.endIndex, in: base)
        guard let match = captureTimePattern.firstMatch(in: base, range: range),
              NSMaxRange(match.range) == range.length,
              let hourRange = Range(match.range(at: 1), in: base),
              let hour = Int(base[hourRange]),
              let trailing = Range(match.range(at: 2), in: base) else { return false }
        return isCaptureDayPeriod(String(base[trailing]), hour: hour)
    }

    static func strippingCaptureCopyIndex(_ name: String) -> String {
        guard let captureCopyIndexPattern else { return name }
        let range = NSRange(name.startIndex..<name.endIndex, in: name)
        guard let match = captureCopyIndexPattern.firstMatch(in: name, range: range),
              NSMaxRange(match.range) == range.length,
              let suffix = Range(match.range, in: name) else { return name }
        return String(name[name.startIndex..<suffix.lowerBound])
    }

    /// Not taken, changed or opened for `days`.
    static func isForgottenScreenshot(created: Date, modified: Date?, lastUsed: Date?,
                                      now: Date, days: Int) -> Bool {
        guard days > 0 else { return false }
        let latest = [created, modified, lastUsed].compactMap { $0 }.max() ?? created
        return now.timeIntervalSince(latest) >= TimeInterval(days) * 86_400
    }

}
