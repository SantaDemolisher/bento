// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Semantic Versioning 2.0.0 ordering and release selection for the stable and beta channels.
enum UpdateServiceSupport {
    enum PrereleaseIdentifier: Comparable, Equatable {
        case numeric(Int)
        case string(String)

        init(_ raw: String) {
            if raw.allSatisfy(\.isNumber), let num = Int(raw) {
                self = .numeric(num)
            } else {
                self = .string(raw)
            }
        }

        static func < (lhs: PrereleaseIdentifier, rhs: PrereleaseIdentifier) -> Bool {
            switch (lhs, rhs) {
            case let (.numeric(l), .numeric(r)):
                return l < r
            case let (.string(l), .string(r)):
                return l.utf8.lexicographicallyPrecedes(r.utf8)
            case (.numeric, .string):
                return true
            case (.string, .numeric):
                return false
            }
        }
    }

    static func bundleVersion(forTag raw: String) -> String {
        var tag = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if tag.first == "v" || tag.first == "V" { tag.removeFirst() }
        return tag
    }

    struct SemanticVersion: Comparable, Equatable {
        let major: Int
        let minor: Int
        let patch: Int
        let prerelease: [PrereleaseIdentifier]

        var isPrerelease: Bool { !prerelease.isEmpty }

        init?(raw: String) {
            let tag = UpdateServiceSupport.bundleVersion(forTag: raw)
            // One- and two-component versions are accepted too.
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

        static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
            if lhs.major != rhs.major { return lhs.major < rhs.major }
            if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
            if lhs.patch != rhs.patch { return lhs.patch < rhs.patch }
            // A pre-release precedes its release.
            if !lhs.isPrerelease || !rhs.isPrerelease { return lhs.isPrerelease && !rhs.isPrerelease }
            for (l, r) in zip(lhs.prerelease, rhs.prerelease) {
                if l != r { return l < r }
            }
            return lhs.prerelease.count < rhs.prerelease.count
        }
    }

    /// An unparseable current version (a dev build) counts as older.
    static func isNewer(_ candidate: String, than current: String) -> Bool {
        guard let candidateVersion = SemanticVersion(raw: candidate) else { return false }
        guard let currentVersion = SemanticVersion(raw: current) else { return true }
        return candidateVersion > currentVersion
    }

    struct ReleaseCandidate {
        let tagName: String
        let isPrerelease: Bool
        let isDraft: Bool
        let dmgURL: URL?
        let dmgExpectedBytes: Int64?
        let body: String?
    }

    /// The highest eligible release for the channel.
    static func selectUpdate(from candidates: [ReleaseCandidate],
                             currentVersion: String,
                             includeBetas: Bool,
                             requireDiskImage: Bool = true) -> ReleaseCandidate? {
        let eligible = candidates.filter { candidate in
            guard !candidate.isDraft else { return false }
            guard !requireDiskImage || candidate.dmgURL != nil else { return false }

            let isBeta = candidate.isPrerelease || (SemanticVersion(raw: candidate.tagName)?.isPrerelease ?? false)
            if !includeBetas && isBeta { return false }
            return isNewer(candidate.tagName, than: currentVersion)
        }
        return eligible.sorted { (lhs, rhs) -> Bool in
            guard let vL = SemanticVersion(raw: lhs.tagName),
                  let vR = SemanticVersion(raw: rhs.tagName) else { return false }
            return vL > vR
        }.first
    }
}
