// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// The app update check's pure rules: version comparison, findings, merging
/// and scheduling, with no file system, network or processes.
enum AppUpdatesSupport {

    // MARK: - Model

    /// Where an update comes from, which also decides what the app can do about it.
    enum Source: String, Hashable {
        case packageManager
        case appStore
        case onlineCatalog

        fileprivate var sortOrder: Int {
            switch self {
            case .packageManager: return 0
            case .appStore: return 1
            case .onlineCatalog: return 2
            }
        }
    }

    struct Item: Identifiable, Hashable {
        let id: String
        let source: Source
        /// Name as the person knows it, from the app bundle when there is one.
        let name: String
        let installedVersion: String
        let latestVersion: String
        /// Package token, present only for package-manager rows.
        let token: String?
        /// Path of the app bundle this row stands for, when one was matched.
        let bundlePath: String?
        /// Store page for this app, present only for store rows.
        let storePage: String?
        /// Stable across sources, app renames and settings restores on another Mac.
        var bundleID: String? = nil

        var canInstallInPlace: Bool { source == .packageManager && token != nil }
        var isSelectable: Bool { source != .onlineCatalog }
        var versionSummary: String { "\(installedVersion) → \(latestVersion)" }
    }

    /// An installed app as the scanner sees it.
    struct InstalledApp: Hashable {
        let name: String
        let bundleID: String
        let path: String
        let version: String
        let isFromAppStore: Bool
        var buildVersion: String = ""
        var storeID: String? = nil
        var updateFeed: AppUpdateFeedSupport.Feed? = nil
    }

    /// One app's current version in the store.
    struct StoreEntry: Hashable {
        let bundleID: String
        let version: String
        let minimumOSVersion: String?
        let page: String?
    }

    /// The catalog fields needed to match an installed bundle.
    struct CatalogEntry: Hashable {
        let token: String
        let version: String
        let appNames: [String]
        let bundleIDs: [String]
        let minimumOSVersions: [String]
        let exactOSVersions: [String]
        let hasUnsupportedOSConstraint: Bool
    }

    // MARK: - Update rules

    /// Skip exactly this release, or (no version) stop checking the app.
    struct UpdateRule: Codable, Identifiable, Equatable {
        let bundleID: String
        let name: String
        let version: String?

        var id: String { bundleID }

        func hides(_ item: Item) -> Bool {
            guard item.bundleID == bundleID else { return false }
            guard let version else { return true }
            return versionCore(version) == versionCore(item.latestVersion)
        }
    }

    static func decodedRules(_ raw: String?) -> [UpdateRule] {
        guard let data = raw?.data(using: .utf8),
              let rules = try? JSONDecoder().decode([UpdateRule].self, from: data) else { return [] }
        var seen = Set<String>()
        return rules.filter { rule in
            !rule.bundleID.isEmpty && !rule.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && rule.bundleID.rangeOfCharacter(from: .whitespacesAndNewlines) == nil
                && !rule.bundleID.contains("/")
                && (rule.version.map { !isUncomparable($0) } ?? true)
                && seen.insert(rule.bundleID).inserted
        }
    }

    static func encodedRules(_ rules: [UpdateRule]) -> String? {
        (try? JSONEncoder().encode(rules)).flatMap { String(data: $0, encoding: .utf8) }
    }

    static func checkedApps(_ apps: [InstalledApp], rules: [UpdateRule]) -> [InstalledApp] {
        let excluded = Set(rules.filter { $0.version == nil }.map(\.bundleID))
        return apps.filter { !excluded.contains($0.bundleID) }
    }

    static func visibleItems(_ items: [Item], rules: [UpdateRule]) -> [Item] {
        items.filter { item in !rules.contains { $0.hides(item) } }
    }

    // MARK: - Version comparison

    /// Package versions carry a revision after a comma ("3.5.262,260717d");
    /// only the part in front of it lines up with what an app bundle reports.
    static func versionCore(_ version: String) -> String {
        let trimmed = version.trimmingCharacters(in: .whitespacesAndNewlines)
        var comparable = trimmed
        if (comparable.first == "v" || comparable.first == "V"),
           comparable.dropFirst().first?.isNumber == true {
            comparable.removeFirst()
        }
        guard let comma = comparable.firstIndex(of: ",") else { return comparable }
        return comparable[..<comma].trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Versions with no number in them, such as a package pinned to "latest".
    static func isUncomparable(_ version: String) -> Bool {
        !versionCore(version).contains(where: \.isNumber)
    }

    /// Numeric-aware, part by part; "1.2" and "1.2.0" are the same release.
    static func compare(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let left = parts(of: lhs)
        let right = parts(of: rhs)
        for index in 0..<max(left.count, right.count) {
            let a = index < left.count ? left[index] : ""
            let b = index < right.count ? right[index] : ""
            let result = comparePart(a, b)
            if result != .orderedSame { return result }
        }
        return .orderedSame
    }

    static func isNewer(_ candidate: String, than installed: String) -> Bool {
        guard !isUncomparable(candidate), !isUncomparable(installed) else { return false }
        return compare(versionCore(candidate), versionCore(installed)) == .orderedDescending
    }

    private static func parts(of version: String) -> [String] {
        version
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map { String($0) }
    }

    private static func comparePart(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let leftDigits = lhs.allSatisfy(\.isNumber) && !lhs.isEmpty
        let rightDigits = rhs.allSatisfy(\.isNumber) && !rhs.isEmpty
        if leftDigits && rightDigits {
            return compareDigits(lhs, rhs)
        }
        // A detached pre-release suffix is older than the release itself,
        // just like a suffix attached to the last number.
        let leftPrerelease = isPrereleasePart(lhs)
        let rightPrerelease = isPrereleasePart(rhs)
        if leftPrerelease != rightPrerelease {
            return leftPrerelease ? .orderedAscending : .orderedDescending
        }
        // A missing numeric part counts as zero.
        if lhs.isEmpty { return rightDigits && stripLeadingZeros(rhs).isEmpty ? .orderedSame : .orderedAscending }
        if rhs.isEmpty { return leftDigits && stripLeadingZeros(lhs).isEmpty ? .orderedSame : .orderedDescending }
        if lhs == rhs { return .orderedSame }
        // The leading number decides first ("9a" < "10"); then the bare part
        // wins ("5" > "5beta").
        let leftNumber = String(lhs.prefix(while: \.isNumber))
        let rightNumber = String(rhs.prefix(while: \.isNumber))
        if leftNumber.isEmpty != rightNumber.isEmpty {
            return leftNumber.isEmpty ? .orderedAscending : .orderedDescending
        }
        if !leftNumber.isEmpty {
            let numbers = compareDigits(leftNumber, rightNumber)
            if numbers != .orderedSame { return numbers }
            let leftBare = leftNumber.count == lhs.count
            let rightBare = rightNumber.count == rhs.count
            if leftBare != rightBare {
                return leftBare ? .orderedDescending : .orderedAscending
            }
        }
        // Case-insensitive, and digit runs compare as numbers ("beta10" > "beta9").
        let left = lhs.lowercased(), right = rhs.lowercased()
        if left == right { return .orderedSame }
        let leftRuns = runs(of: left), rightRuns = runs(of: right)
        for (a, b) in zip(leftRuns, rightRuns) where a != b {
            if a.allSatisfy(\.isNumber) && b.allSatisfy(\.isNumber) {
                let numbers = compareDigits(a, b)
                if numbers != .orderedSame { return numbers }
            } else {
                return a < b ? .orderedAscending : .orderedDescending
            }
        }
        if leftRuns.count == rightRuns.count { return .orderedSame }
        return leftRuns.count < rightRuns.count ? .orderedAscending : .orderedDescending
    }

    private static func isPrereleasePart(_ part: String) -> Bool {
        let stage = part.prefix(while: \.isLetter)
        switch stage.lowercased() {
        case "alpha", "beta", "pre", "preview", "rc":
            return part.dropFirst(stage.count).allSatisfy(\.isNumber)
        default:
            return false
        }
    }

    /// "beta10" as ["beta", "10"]: stretches of digits and of everything else.
    private static func runs(of part: String) -> [String] {
        var runs: [String] = []
        for character in part {
            if let last = runs.last?.last, last.isNumber == character.isNumber {
                runs[runs.count - 1].append(character)
            } else {
                runs.append(String(character))
            }
        }
        return runs
    }

    /// Compared as text so numbers too long for an integer still sort.
    private static func compareDigits(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let a = stripLeadingZeros(lhs)
        let b = stripLeadingZeros(rhs)
        if a.count != b.count { return a.count < b.count ? .orderedAscending : .orderedDescending }
        if a == b { return .orderedSame }
        return a < b ? .orderedAscending : .orderedDescending
    }

    private static func stripLeadingZeros(_ value: String) -> String {
        let trimmed = value.drop(while: { $0 == "0" })
        return String(trimmed)
    }

    /// Positron's own release lives in its product.json, not its bundle version.
    static func productRelease(_ product: Data?) -> (version: String, build: String)? {
        guard let product,
              let fields = try? JSONSerialization.jsonObject(with: product) as? [String: Any],
              let version = fields["positronVersion"] as? String,
              version.contains(where: \.isNumber) else { return nil }
        return (version, fields["positronBuildNumber"].map { "\($0)" } ?? "")
    }

    // MARK: - Package manager source

    /// Package rows survive only with their app bundle on disk, whose version
    /// is the truth: receipts can outlive the app or lag self-updates.
    static func packageUpdates(outdated: [HomebrewPackageUpdate],
                               installed: [HomebrewCaskRecord],
                               apps: [InstalledApp])
        -> [Item] {
        let recordsByToken = Dictionary(grouping: installed, by: \.token)
        let recordsByQualifiedToken = Dictionary(grouping: installed, by: \.qualifiedToken)
        return outdated.compactMap { update -> Item? in
            guard update.kind == .cask, !update.isPinned else { return nil }
            guard !isUncomparable(update.currentVersion) else { return nil }
            let records = update.name.contains("/") ? recordsByQualifiedToken : recordsByToken
            guard let matches = records[update.name], matches.count == 1,
                  let record = matches.first,
                  let bundle = packageBundle(for: record, apps: apps),
                  !bundle.isFromAppStore else {
                return nil
            }
            let installedVersion = bundle.version
            guard !installedVersion.isEmpty else { return nil }
            guard isNewer(update.currentVersion, than: installedVersion) else { return nil }
            return Item(id: "\(Source.packageManager.rawValue):\(update.name)",
                        source: .packageManager,
                        name: bundle.name,
                        installedVersion: installedVersion,
                        latestVersion: versionCore(update.currentVersion),
                        token: record.qualifiedToken,
                        bundlePath: bundle.path,
                        storePage: nil,
                        bundleID: bundle.bundleID)
        }
    }

    static func packageBundle(for record: HomebrewCaskRecord,
                              apps: [InstalledApp],
                              homeDirectory: String = NSHomeDirectory()) -> InstalledApp? {
        if !record.appPaths.isEmpty {
            let managedPaths = Set(record.appPaths.map {
                URL(fileURLWithPath: $0).resolvingSymlinksInPath().standardizedFileURL.path
            })
            let exact = apps.filter {
                managedPaths.contains(URL(fileURLWithPath: $0.path)
                    .resolvingSymlinksInPath().standardizedFileURL.path)
            }
            return exact.count == 1 ? exact[0] : nil
        }
        let names = Set(candidateBundleNames(for: record))
        let standardDirectories = Set([
            URL(fileURLWithPath: "/Applications", isDirectory: true)
                .resolvingSymlinksInPath().standardizedFileURL.path,
            URL(fileURLWithPath: homeDirectory, isDirectory: true)
                .appendingPathComponent("Applications", isDirectory: true)
                .resolvingSymlinksInPath().standardizedFileURL.path,
        ])
        let candidates = apps.filter {
            let url = URL(fileURLWithPath: $0.path).standardizedFileURL
            return names.contains(url.lastPathComponent)
                && standardDirectories.contains(url.deletingLastPathComponent().path)
        }
        return candidates.count == 1 ? candidates[0] : nil
    }

    /// App bundles a package might have installed; installer packages fall
    /// back to the catalog name.
    private static func candidateBundleNames(for record: HomebrewCaskRecord) -> [String] {
        guard record.appFileNames.isEmpty else { return record.appFileNames }
        return record.displayName.isEmpty ? [] : ["\(record.displayName).app"]
    }

    // MARK: - App Store source

    /// Store-installed apps the package manager does not already answer for.
    static func appStoreCandidates(apps: [InstalledApp],
                                   coveredPaths: Set<String>) -> [InstalledApp] {
        var seen = Set<String>()
        return apps.filter { app in
            app.isFromAppStore
                && !app.bundleID.isEmpty
                && !app.version.isEmpty
                && !coveredPaths.contains(app.path)
                && seen.insert(app.bundleID).inserted
        }
    }

    static let storeLookupBatchSize = 20

    static func storeLookupURL(bundleIDs: [String], country: String?) -> URL? {
        guard !bundleIDs.isEmpty else { return nil }
        var components = URLComponents(string: "https://itunes.apple.com/lookup")
        var query = [URLQueryItem(name: "bundleId", value: bundleIDs.joined(separator: ",")),
                     URLQueryItem(name: "entity", value: "macSoftware")]
        if let country, !country.isEmpty {
            query.append(URLQueryItem(name: "country", value: country))
        }
        components?.queryItems = query
        return components?.url
    }

    static func storeIDLookupURL(ids: [String], country: String?) -> URL? {
        guard !ids.isEmpty, ids.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isASCII && $0.isNumber } }) else { return nil }
        var components = URLComponents(string: "https://uclient-api.itunes.apple.com/WebObjects/MZStorePlatform.woa/wa/lookup")
        var query = [URLQueryItem(name: "id", value: ids.joined(separator: ",")),
                     URLQueryItem(name: "version", value: "2"),
                     URLQueryItem(name: "p", value: "mdm-lockup"),
                     URLQueryItem(name: "caller", value: "MDM"),
                     URLQueryItem(name: "platform", value: "macappstore")]
        if let country, !country.isEmpty { query.append(URLQueryItem(name: "cc", value: country)) }
        components?.queryItems = query
        return components?.url
    }

    /// Mac build and minimum OS, even for a universal listing.
    static func storeMetadataResponse(_ data: Data?, statusCode: Int?) -> [String: StoreEntry] {
        guard let data, let statusCode, (200..<300).contains(statusCode),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = root["results"] as? [String: [String: Any]] else { return [:] }
        var entries: [String: StoreEntry] = [:]
        for result in results.values {
            guard let families = result["deviceFamilies"] as? [String], families.contains("mac"),
                  let bundleID = result["bundleId"] as? String, !bundleID.isEmpty,
                  let minimum = result["minimumOSVersion"] as? String, !minimum.isEmpty,
                  let offers = result["offers"] as? [[String: Any]] else { continue }
            let versions = offers.compactMap { offer -> String? in
                guard let assets = offer["assets"] as? [[String: Any]],
                      assets.contains(where: { $0["flavor"] as? String == "macSoftware" }),
                      let version = offer["version"] as? [String: Any],
                      let display = version["display"] as? String, !display.isEmpty else { return nil }
                return display
            }
            guard let version = versions.max(by: { compare($0, $1) == .orderedAscending }) else { continue }
            entries[bundleID] = StoreEntry(bundleID: bundleID, version: version,
                                           minimumOSVersion: minimum, page: result["url"] as? String)
        }
        return entries
    }

    static func parseStoreLookup(_ data: Data) -> [String: StoreEntry] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = root["results"] as? [[String: Any]] else { return [:] }
        var entries: [String: StoreEntry] = [:]
        for result in results {
            // The lookup may return another platform's listing.
            guard result["kind"] as? String == "mac-software" else { continue }
            guard let bundleID = result["bundleId"] as? String,
                  let version = result["version"] as? String,
                  !version.isEmpty else { continue }
            entries[bundleID] = StoreEntry(bundleID: bundleID,
                                           version: version,
                                           minimumOSVersion: result["minimumOsVersion"] as? String,
                                           page: result["trackViewUrl"] as? String)
        }
        return entries
    }

    static func storeLookupResponse(_ data: Data?, statusCode: Int?) -> [String: StoreEntry] {
        guard let data, let statusCode, (200..<300).contains(statusCode) else {
            return [:]
        }
        return parseStoreLookup(data)
    }

    /// A successful lookup can still omit apps unavailable in this region.
    static func hasStoreCoverage(bundleIDs: [String], entries: [String: StoreEntry]) -> Bool {
        bundleIDs.allSatisfy { entries[$0] != nil }
    }

    static func uncheckedAppNames(_ apps: [InstalledApp], checkedPaths: Set<String>) -> [String] {
        Set(apps.filter { !checkedPaths.contains($0.path) }.map(\.name))
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    static func appStoreUpdates(apps: [InstalledApp],
                                storeVersions: [String: StoreEntry],
                                operatingSystemVersion: String) -> [Item] {
        apps.compactMap { app in
            guard let entry = storeVersions[app.bundleID] else { return nil }
            if let minimum = entry.minimumOSVersion,
               compare(operatingSystemVersion, minimum) == .orderedAscending { return nil }
            guard isNewer(entry.version, than: app.version) else { return nil }
            return Item(id: "\(Source.appStore.rawValue):\(app.bundleID)",
                        source: .appStore,
                        name: app.name,
                        installedVersion: app.version,
                        latestVersion: entry.version,
                        token: nil,
                        bundlePath: app.path,
                        storePage: entry.page,
                        bundleID: app.bundleID)
        }
    }

    // MARK: - Online catalog source

    static let onlineCatalogURL = URL(string: "https://formulae.brew.sh/api/cask.json")!

    /// An unknown macOS constraint makes an entry ineligible.
    static func parseOnlineCatalog(_ data: Data) -> [CatalogEntry]? {
        guard let rawEntries = try? JSONDecoder().decode([RawCatalogEntry].self, from: data) else {
            return nil
        }
        return rawEntries.compactMap { raw in
            var appNames: [String] = []
            var bundleIDs: [String] = []
            for artifact in raw.artifacts {
                if let app = artifact.app {
                    let targets = app.compactMap(\.target)
                    let finalNames: [String]
                    if let target = artifact.target, target.hasSuffix(".app") {
                        finalNames = [target]
                    } else {
                        finalNames = targets.isEmpty ? app.compactMap(\.source) : targets
                    }
                    appNames.append(contentsOf: finalNames.map(bundleName))
                }
                bundleIDs.append(contentsOf: artifact.uninstall?.flatMap(\.quit) ?? [])
                appNames.append(contentsOf: artifact.uninstall?.flatMap(\.appNames) ?? [])
            }
            appNames = uniqueNonempty(appNames)
            bundleIDs = uniqueNonempty(bundleIDs)
            guard !appNames.isEmpty || !bundleIDs.isEmpty else { return nil }
            let constraints = raw.dependsOn?.macOS ?? [:]
            return CatalogEntry(
                token: raw.token,
                version: raw.version,
                appNames: appNames,
                bundleIDs: bundleIDs,
                minimumOSVersions: constraints[">="] ?? [],
                exactOSVersions: constraints["=="] ?? [],
                hasUnsupportedOSConstraint: constraints.keys.contains { $0 != ">=" && $0 != "==" })
        }
    }

    /// Nil (incomplete coverage) for any failure, never an empty catalog.
    static func parseOnlineCatalogResponse(_ data: Data?, statusCode: Int?) -> [CatalogEntry]? {
        guard let data, let statusCode, (200..<300).contains(statusCode) else { return nil }
        return parseOnlineCatalog(data)
    }

    static func onlineCatalogCandidates(apps: [InstalledApp],
                                        coveredPaths: Set<String>) -> [InstalledApp] {
        apps.filter {
            !$0.isFromAppStore
                && !$0.bundleID.isEmpty
                && !$0.version.isEmpty
                && !coveredPaths.contains($0.path)
        }
    }

    /// "3.8-08539" compares as "3.8" against a bundle reporting only its
    /// release, unless the bundle's own same-width build is older
    /// ("4.0.4" build 4900 before "4.0.4-4926"). Anything else compares whole.
    static func catalogRelease(_ catalogVersion: String, installedVersion: String,
                               installedBuild: String = "") -> String {
        let catalogVersion = withoutBuildLabel(catalogVersion)
        let installed = versionCore(installedVersion)
        guard !installed.contains("-"),
              let dash = catalogVersion.lastIndex(of: "-") else { return catalogVersion }
        let release = catalogVersion[..<dash]
        let build = catalogVersion[catalogVersion.index(after: dash)...]
        let releaseParts = release.split(separator: ".", omittingEmptySubsequences: false)
        func isNumber(_ part: Substring) -> Bool {
            !part.isEmpty && part.allSatisfy { $0.isASCII && $0.isNumber }
        }
        guard build.count >= 3, isNumber(build),
              releaseParts.count > 1, releaseParts.allSatisfy(isNumber),
              parts(of: installed).dropFirst(releaseParts.count).allSatisfy({
                  $0.allSatisfy(\.isNumber) && stripLeadingZeros($0).isEmpty
              }) else { return catalogVersion }
        // Only a build as wide as the catalog's counts; "4.0.4.4900" is release + build.
        var ownBuild = installedBuild.trimmingCharacters(in: .whitespacesAndNewlines)
        let ownParts = ownBuild.split(separator: ".", omittingEmptySubsequences: false)
        if ownParts.count == releaseParts.count + 1, ownParts.allSatisfy(isNumber),
           zip(releaseParts, ownParts).allSatisfy({ compareDigits(String($0), String($1)) == .orderedSame }) {
            ownBuild = String(ownParts[releaseParts.count])
        }
        if isNumber(Substring(ownBuild)),
           stripLeadingZeros(ownBuild).count == stripLeadingZeros(String(build)).count,
           compareDigits(String(build), ownBuild) == .orderedDescending {
            return catalogVersion
        }
        return String(release)
    }

    /// Drops a trailing commit hash ("-dbc92f97") or "+metadata"; a numeric
    /// "+105" becomes a dash build.
    private static func withoutBuildLabel(_ version: String) -> String {
        var version = version
        if let plus = version.firstIndex(of: "+"), version[..<plus].contains(where: \.isNumber) {
            let metadata = version[version.index(after: plus)...]
            version = !metadata.isEmpty && metadata.allSatisfy({ $0.isASCII && $0.isNumber })
                ? String(version[..<plus]) + "-" + metadata : String(version[..<plus])
        }
        guard let dash = version.lastIndex(of: "-") else { return version }
        let label = version[version.index(after: dash)...]
        let isHash = label.count >= 7 && label.allSatisfy { "0123456789abcdef".contains($0) }
            && label.contains(where: \.isLetter) && label.contains(where: \.isNumber)
        return isHash ? String(version[..<dash]) : version
    }

    /// A never-set version: all zeros, or "1" with build exactly "1".
    static func reportsPlaceholderVersion(_ app: InstalledApp) -> Bool {
        compare(versionCore(app.version), "0") == .orderedSame
            || (compare(versionCore(app.version), "1") == .orderedSame
            && app.buildVersion.trimmingCharacters(in: .whitespacesAndNewlines) == "1")
    }

    /// A bundle whose build exactly equals a specific catalog number holds that
    /// release; short counters ("2", "1.5") never match by chance.
    static func buildMatchesCatalog(_ app: InstalledApp, catalogVersion: String) -> Bool {
        let shown = parts(of: versionCore(app.version))
        func isSpecific(_ version: String) -> Bool {
            let numbers = parts(of: version)
            guard numbers.count == 1 else { return numbers.count >= 3 }
            let digits = stripLeadingZeros(numbers[0]).count
            return numbers[0].allSatisfy(\.isNumber)
                && (digits >= 5 || (digits >= 3 && shown.contains(numbers[0])))
        }
        let build = versionCore(app.buildVersion)
        return isSpecific(build) && isSpecific(catalogVersion)
            && compare(build, catalogVersion) == .orderedSame
    }

    /// The bundle's number in the catalog's form, e.g. "2.19.0.2258" for a
    /// bundle showing 2.19.0 with build 2258.
    static func installedNumber(_ app: InstalledApp, against release: String) -> String {
        let shown = versionCore(app.version)
        let build = app.buildVersion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let shownParts = numericParts(shown), let releaseParts = numericParts(release),
              releaseParts.count == shownParts.count + 1,
              zip(shownParts, releaseParts).allSatisfy({ compareDigits($0, $1) == .orderedSame }),
              let catalogBuild = releaseParts.last, stripLeadingZeros(catalogBuild).count >= 3,
              let buildParts = numericParts(build) else { return app.version }
        if buildParts.count == releaseParts.count,
           zip(shownParts, buildParts).allSatisfy({ compareDigits($0, $1) == .orderedSame }),
           let ownBuild = buildParts.last,
           stripLeadingZeros(ownBuild).count == stripLeadingZeros(catalogBuild).count {
            return build
        }
        guard buildParts.count == 1,
              stripLeadingZeros(build).count == stripLeadingZeros(catalogBuild).count else { return app.version }
        return "\(shown).\(build)"
    }

    /// Whether the catalog only adds parts the bundle never reports ("2026.1"
    /// against "2026.1.x.y", "5.17" against "5.17-N").
    static func catalogOnlyAddsUnreportedParts(_ catalogVersion: String, installedVersion: String) -> Bool {
        let installed = versionCore(installedVersion)
        guard !installed.contains("-"), let installedParts = numericParts(installed) else { return false }
        guard let dash = catalogVersion.lastIndex(of: "-") else {
            guard let catalogParts = numericParts(catalogVersion) else { return false }
            let addsBuild = catalogParts.count == installedParts.count + 1
                && stripLeadingZeros(catalogParts[installedParts.count]).count >= 3
            return (catalogParts.count >= installedParts.count + 2 || addsBuild)
                && zip(installedParts, catalogParts).allSatisfy { compareDigits($0, $1) == .orderedSame }
        }
        let release = String(catalogVersion[..<dash])
        let suffix = catalogVersion[catalogVersion.index(after: dash)...]
        return (1...2).contains(suffix.count) && suffix.allSatisfy { $0.isASCII && $0.isNumber }
            && (numericParts(release)?.count ?? 0) > 1
            && compare(release, installed) == .orderedSame
    }

    /// A catalog number the bundle cannot be placed against.
    static func cannotCompare(_ app: InstalledApp, with release: String) -> Bool {
        guard versionCore(app.version).contains(where: \.isNumber) else { return true }
        if reportsPlaceholderVersion(app) {
            return compare(release, versionCore(app.version)) != .orderedSame
        }
        let installed = installedNumber(app, against: release)
        return isNewer(release, than: installed)
            && catalogOnlyAddsUnreportedParts(release, installedVersion: installed)
    }

    /// "2026.1.4" as its numbers, or nil when any part is not a plain number.
    private static func numericParts(_ version: String) -> [String]? {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        return parts.allSatisfy { !$0.isEmpty && $0.allSatisfy { $0.isASCII && $0.isNumber } } ? parts : nil
    }

    /// Exact names first, then a single declared identity. Uncomparable apps
    /// are returned separately so they can be named.
    static func onlineCatalogFindings(apps: [InstalledApp],
                                      catalog: [CatalogEntry],
                                      operatingSystemVersion: String)
        -> (items: [Item], checkedPaths: Set<String>, uncomparableApps: [InstalledApp]) {
        var entriesByName: [String: [CatalogEntry]] = [:]
        var entriesByID: [String: [CatalogEntry]] = [:]
        for entry in catalog {
            for name in entry.appNames {
                entriesByName[name, default: []].append(entry)
            }
            // Several IDs may include companion apps, so only a single one counts.
            if entry.bundleIDs.count == 1, let id = entry.bundleIDs.first {
                entriesByID[id, default: []].append(entry)
            }
        }

        var checkedPaths = Set<String>()
        var uncomparableApps: [InstalledApp] = []
        let items = apps.compactMap { app -> Item? in
            let installedName = URL(fileURLWithPath: app.path).lastPathComponent
            let named = entriesByName[installedName] ?? []
            let matches = named.isEmpty
                ? entriesByID[app.bundleID] ?? []
                : named.filter { $0.bundleIDs.isEmpty || $0.bundleIDs.contains(app.bundleID) }
            guard matches.count == 1, let entry = matches.first else { return nil }
            guard !isUncomparable(entry.version),
                  isCompatible(entry,
                               operatingSystemVersion: operatingSystemVersion) else { return nil }
            let latest = versionCore(entry.version)
            if buildMatchesCatalog(app, catalogVersion: latest) {
                checkedPaths.insert(app.path)
                return nil
            }
            let release = catalogRelease(latest, installedVersion: app.version, installedBuild: app.buildVersion)
            if cannotCompare(app, with: release) {
                uncomparableApps.append(app)
                return nil
            }
            // Current versions are covered too; absence of a row alone proves nothing.
            if !isUncomparable(app.version) { checkedPaths.insert(app.path) }
            guard isNewer(release, than: installedNumber(app, against: release)) else { return nil }
            return Item(id: "\(Source.onlineCatalog.rawValue):\(app.path)",
                        source: .onlineCatalog,
                        name: app.name,
                        installedVersion: app.version,
                        latestVersion: latest,
                        token: nil,
                        bundlePath: app.path,
                        storePage: nil,
                        bundleID: app.bundleID)
        }
        return (items, checkedPaths, uncomparableApps)
    }

    private static func isCompatible(_ entry: CatalogEntry,
                                     operatingSystemVersion: String) -> Bool {
        guard !entry.hasUnsupportedOSConstraint else { return false }
        guard entry.minimumOSVersions.allSatisfy({
            compare(operatingSystemVersion, $0) != .orderedAscending
        }) else { return false }
        guard !entry.exactOSVersions.isEmpty else { return true }
        return entry.exactOSVersions.contains {
            compare(operatingSystemVersion, $0) == .orderedSame
                || operatingSystemVersion.hasPrefix("\($0).")
        }
    }

    private static func bundleName(_ path: String) -> String {
        URL(fileURLWithPath: path).lastPathComponent
    }

    private static func uniqueNonempty(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    private struct RawCatalogEntry: Decodable {
        let token: String
        let version: String
        let artifacts: [RawCatalogArtifact]
        let dependsOn: RawCatalogDependencies?

        enum CodingKeys: String, CodingKey {
            case token, version, artifacts
            case dependsOn = "depends_on"
        }
    }

    private struct RawCatalogDependencies: Decodable {
        let macOS: [String: [String]]?

        enum CodingKeys: String, CodingKey {
            case macOS = "macos"
        }
    }

    private struct RawCatalogArtifact: Decodable {
        let app: [RawCatalogApp]?
        let target: String?
        let uninstall: [RawCatalogUninstall]?
    }

    private struct RawCatalogApp: Decodable {
        let source: String?
        let target: String?

        enum CodingKeys: String, CodingKey { case target }

        init(from decoder: Decoder) throws {
            if let value = try? decoder.singleValueContainer().decode(String.self) {
                source = value
                target = nil
                return
            }
            let container = try decoder.container(keyedBy: CodingKeys.self)
            source = nil
            target = try container.decode(String.self, forKey: .target)
        }
    }

    private struct RawCatalogUninstall: Decodable {
        let quit: [String]
        let appNames: [String]

        enum CodingKeys: String, CodingKey { case quit, delete }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            func strings(_ key: CodingKeys) -> [String] {
                if let values = try? container.decode([String].self, forKey: key) { return values }
                if let value = try? container.decode(String.self, forKey: key) { return [value] }
                return []
            }
            quit = strings(.quit)
            // Installer packages may name their app only in removal metadata.
            appNames = strings(.delete).filter {
                let parent = ($0 as NSString).deletingLastPathComponent
                return (parent == "/Applications" || parent == "~/Applications")
                    && $0.hasSuffix(".app") && !$0.contains(where: { "*?[]".contains($0) })
            }.map { ($0 as NSString).lastPathComponent }
        }
    }

    /// Package rows first, then store, then online; each alphabetical.
    static func merged(_ groups: [Item]...) -> [Item] {
        var seen = Set<String>()
        let all = groups.flatMap { $0 }.filter { seen.insert($0.id).inserted }
        return all.sorted { lhs, rhs in
            if lhs.source.sortOrder != rhs.source.sortOrder {
                return lhs.source.sortOrder < rhs.source.sortOrder
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    /// Package tokens for the rows the person ticked, in list order.
    static func tokens(in items: [Item], selection: Set<String>) -> [String] {
        items.filter { selection.contains($0.id) }.compactMap(\.token)
    }

    static func hasStoreSelection(in items: [Item], selection: Set<String>) -> Bool {
        items.contains { selection.contains($0.id) && $0.source == .appStore }
    }

    /// The product page when exactly one store row is ticked.
    static func singleStorePage(in items: [Item], selection: Set<String>) -> String? {
        let store = items.filter { selection.contains($0.id) && $0.source == .appStore }
        guard store.count == 1 else { return nil }
        return store[0].storePage
    }

    /// Gone rows drop out; new rows arrive ticked.
    static func reconciledSelection(previous: Set<String>,
                                    knownIDs: Set<String>,
                                    items: [Item]) -> Set<String> {
        let selectable = items.filter(\.isSelectable)
        var next = previous.intersection(Set(selectable.map(\.id)))
        for item in selectable where !knownIDs.contains(item.id) {
            next.insert(item.id)
        }
        return next
    }

    // MARK: - Background schedule

    enum CheckFrequency: String, CaseIterable, Identifiable {
        case off, daily, weekly

        var id: String { rawValue }

        static func sanitized(_ raw: String?) -> CheckFrequency {
            CheckFrequency(rawValue: raw ?? "") ?? .off
        }

        var interval: TimeInterval {
            switch self {
            case .off: return 0
            case .daily: return 24 * 60 * 60
            case .weekly: return 7 * 24 * 60 * 60
            }
        }
    }

    /// A missed check runs shortly after launch, not during it.
    static let catchUpDelay: TimeInterval = 180
    static let staleAfter: TimeInterval = 10 * 60

    /// Rescan after a hand-off, on first open in this process, or once stale.
    static func shouldRecheck(hasCheckedThisSession: Bool,
                              handoffPending: Bool,
                              lastCheck: Date?,
                              now: Date) -> Bool {
        if handoffPending { return true }
        guard hasCheckedThisSession, let lastCheck else { return true }
        return now.timeIntervalSince(lastCheck) >= staleAfter
    }

    static func nextCheckDate(lastCheck: Date?,
                              frequency: CheckFrequency,
                              now: Date) -> Date? {
        guard frequency != .off else { return nil }
        guard let lastCheck else { return now.addingTimeInterval(catchUpDelay) }
        let due = lastCheck.addingTimeInterval(frequency.interval)
        return due <= now ? now.addingTimeInterval(catchUpDelay) : due
    }
}
