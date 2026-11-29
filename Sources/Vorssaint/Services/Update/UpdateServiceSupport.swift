// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import CryptoKit
import Foundation

/// Pure helpers for checking and comparing application versions according to
/// Semantic Versioning 2.0.0, handling stable and pre-release (beta, rc, alpha) channels.
enum UpdateServiceSupport {

    static func sha256Matches(_ data: Data, expectedHex: String) -> Bool {
        guard expectedHex.utf8.count == SHA256.byteCount * 2 else { return false }
        let actual = SHA256.hash(data: data)
            .map { String(format: "%02x", $0) }
            .joined()
        return actual == expectedHex.lowercased()
    }

    // MARK: - Pre-release Identifier

    enum PrereleaseIdentifier: Comparable, Equatable, CustomStringConvertible {
        case numeric(Int)
        case string(String)

        init(_ raw: String) {
            if raw.allSatisfy(\.isNumber), let num = Int(raw) {
                self = .numeric(num)
            } else {
                self = .string(raw)
            }
        }

        var description: String {
            switch self {
            case let .numeric(val): return "\(val)"
            case let .string(val): return val
            }
        }

        static func < (lhs: PrereleaseIdentifier, rhs: PrereleaseIdentifier) -> Bool {
            switch (lhs, rhs) {
            case let (.numeric(l), .numeric(r)):
                return l < r
            case let (.string(l), .string(r)):
                return l.utf8.lexicographicallyPrecedes(r.utf8)
            case (.numeric, .string):
                // Numeric identifiers have lower precedence than non-numeric identifiers.
                return true
            case (.string, .numeric):
                return false
            }
        }
    }

    // MARK: - Semantic Version

    static func bundleVersion(forTag raw: String) -> String {
        var tag = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if tag.first == "v" || tag.first == "V" { tag.removeFirst() }
        return tag
    }

    struct SemanticVersion: Comparable, Equatable, CustomStringConvertible {
        let major: Int
        let minor: Int
        let patch: Int
        let prerelease: [PrereleaseIdentifier]

        var isPrerelease: Bool { !prerelease.isEmpty }

        var description: String {
            let core = "\(major).\(minor).\(patch)"
            if prerelease.isEmpty { return core }
            return "\(core)-\(prerelease.map(\.description).joined(separator: "."))"
        }

        init?(raw: String) {
            let tag = UpdateServiceSupport.bundleVersion(forTag: raw)
            // Also accept historical one- and two-component versions. Every
            // supplied field must be intact before it is used for ordering.
            let pattern = #"^(0|[1-9][0-9]*)(\.(0|[1-9][0-9]*)){0,2}(-[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*)?(\+[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*)?$"#
            guard tag.range(of: pattern, options: .regularExpression) != nil else { return nil }
            let version = tag.prefix { $0 != "+" }
            let parts = version.split(separator: "-", maxSplits: 1)
            let core = parts[0].split(separator: ".")
            let numbers = core.compactMap { Int($0) }
            guard numbers.count == core.count else { return nil }
            major = numbers[0]
            minor = numbers.count > 1 ? numbers[1] : 0
            patch = numbers.count > 2 ? numbers[2] : 0
            let identifiers = parts.count > 1 ? parts[1].split(separator: ".") : []
            guard identifiers.allSatisfy({ id in
                !id.allSatisfy(\.isNumber) || (Int(id) != nil && (id == "0" || id.first != "0"))
            }) else { return nil }
            prerelease = identifiers.map { PrereleaseIdentifier(String($0)) }
        }

        init(major: Int, minor: Int, patch: Int, prerelease: [PrereleaseIdentifier] = []) {
            self.major = major
            self.minor = minor
            self.patch = patch
            self.prerelease = prerelease
        }

        static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
            if lhs.major != rhs.major { return lhs.major < rhs.major }
            if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
            if lhs.patch != rhs.patch { return lhs.patch < rhs.patch }

            // When major, minor, and patch are equal, a pre-release version has lower
            // precedence than a normal (release) version.
            // Example: 1.0.0-beta < 1.0.0
            if lhs.isPrerelease && !rhs.isPrerelease { return true }
            if !lhs.isPrerelease && rhs.isPrerelease { return false }
            if !lhs.isPrerelease && !rhs.isPrerelease { return false }

            // Both have pre-release identifiers: compare each identifier step-by-step
            for (l, r) in zip(lhs.prerelease, rhs.prerelease) {
                if l != r { return l < r }
            }
            return lhs.prerelease.count < rhs.prerelease.count
        }
    }

    // MARK: - Version Comparison

    /// Returns true if `candidate` is a higher semantic version than `current`.
    static func isNewer(_ candidate: String, than current: String) -> Bool {
        guard let candidateVersion = SemanticVersion(raw: candidate) else { return false }
        guard let currentVersion = SemanticVersion(raw: current) else {
            // If current is invalid or dev string, consider candidate newer if candidate is valid
            return true
        }
        return candidateVersion > currentVersion
    }

    // MARK: - Release Candidate Selection

    struct ReleaseCandidate {
        let tagName: String
        let isPrerelease: Bool
        let isDraft: Bool
        let dmgURL: URL?
        let dmgExpectedBytes: Int64?
        let body: String?
    }

    /// Selects the best update candidate from a list of releases based on channel preferences.
    static func selectUpdate(from candidates: [ReleaseCandidate],
                             currentVersion: String,
                             includeBetas: Bool,
                             requireDiskImage: Bool = true) -> ReleaseCandidate? {
        let eligible = candidates.filter { candidate in
            guard !candidate.isDraft else { return false }
            guard !requireDiskImage || candidate.dmgURL != nil else { return false }

            let parsed = SemanticVersion(raw: candidate.tagName)
            let isBeta = candidate.isPrerelease || (parsed?.isPrerelease ?? false)

            if !includeBetas && isBeta {
                return false
            }
            return isNewer(candidate.tagName, than: currentVersion)
        }

        // Sort candidate versions in descending order (highest version first)
        return eligible.sorted { (lhs, rhs) -> Bool in
            guard let vL = SemanticVersion(raw: lhs.tagName),
                  let vR = SemanticVersion(raw: rhs.tagName) else { return false }
            return vL > vR
        }.first
    }
}
