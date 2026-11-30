// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Darwin
import Foundation

enum HomebrewPackageKind: String, CaseIterable, Identifiable {
    case cask
    case formula

    var id: String { rawValue }
    var commandFlag: String { self == .formula ? "--formula" : "--cask" }
}

struct HomebrewPackage: Identifiable, Hashable {
    let kind: HomebrewPackageKind
    let name: String
    var displayName: String
    var desc: String?
    var installedVersion: String?
    var stableVersion: String?
    var homepage: String?
    var popularity: HomebrewPopularity?
    var update: HomebrewPackageUpdate?
    /// nil when brew does not report it (older brew, casks, search results).
    var installedOnRequest: Bool?
    /// Installed formulae this package needs, as brew names them: the runtime
    /// closure for a formula, the declared formulae for a cask.
    var requires: [String] = []

    var id: String { "\(kind.rawValue):\(name)" }
    var isInstalled: Bool { installedVersion != nil }
    var hasUpdateAvailable: Bool { update != nil }
    var versionText: String? { installedVersion ?? stableVersion }
}

enum HomebrewSearchResults {
    static func reconciled(_ results: [HomebrewPackage],
                           installed: [HomebrewPackage]) -> [HomebrewPackage] {
        let installedByID = Dictionary(uniqueKeysWithValues: installed.map { ($0.id, $0) })
        return results.map { result in
            if var current = installedByID[result.id] {
                current.popularity = result.popularity ?? current.popularity
                return current
            }
            var current = result
            current.installedVersion = nil
            current.update = nil
            return current
        }
    }
}

struct HomebrewPackageUpdate: Hashable {
    let kind: HomebrewPackageKind
    let name: String
    let installedVersions: [String]
    let currentVersion: String
    let isPinned: Bool

    var id: String { "\(kind.rawValue):\(name)" }

    var installedText: String {
        installedVersions.joined(separator: ", ")
    }

    var versionSummary: String {
        let installed = installedText
        return installed.isEmpty ? currentVersion : "\(installed) -> \(currentVersion)"
    }

    /// Brew reports short names for outdated casks even when their tap is known.
    static func matchingInstalled(_ updates: [String: Self],
                                  packages: [HomebrewPackage]) -> [String: Self] {
        let casksByToken = Dictionary(grouping: packages.filter { $0.kind == .cask }) {
            ($0.name as NSString).lastPathComponent
        }
        return packages.reduce(into: [:]) { result, package in
            if package.kind == .formula || package.name.contains("/") {
                result[package.id] = updates[package.id]
            }
            guard package.kind == .cask, result[package.id] == nil else { return }
            let token = (package.name as NSString).lastPathComponent
            guard casksByToken[token]?.count == 1 else { return }
            result[package.id] = updates["cask:\(token)"]
        }
    }
}

/// An installed cask as the catalog describes it, including which app
/// bundles it drops into the Applications folder. The app update check needs
/// that link to read the version the app itself reports.
struct HomebrewCaskRecord: Hashable {
    let token: String
    let qualifiedToken: String
    let displayName: String
    let installedVersion: String?
    let appFileNames: [String]
    let appPaths: [String]

    init(token: String,
         qualifiedToken: String? = nil,
         displayName: String,
         installedVersion: String?,
         appFileNames: [String],
         appPaths: [String] = []) {
        self.token = token
        self.qualifiedToken = qualifiedToken ?? token
        self.displayName = displayName
        self.installedVersion = installedVersion
        self.appFileNames = appFileNames
        self.appPaths = appPaths
    }
}

enum HomebrewOwnershipError: Error {
    case unavailable
}

enum HomebrewOwnershipSupport {
    /// Resolves a package only when its catalog points at this exact app. A
    /// same-named copy elsewhere must never make an unrelated package eligible
    /// for a destructive command.
    static func packageManagingApplication(atPath rawPath: String,
                                           installed: [HomebrewCaskRecord]) -> Result<HomebrewPackage?, HomebrewOwnershipError> {
        let path = URL(fileURLWithPath: rawPath).standardizedFileURL.path
        let exact = installed.filter { record in
            record.appPaths.contains {
                URL(fileURLWithPath: $0).standardizedFileURL.path == path
            }
        }
        if exact.count == 1 {
            return .success(package(from: exact[0]))
        }
        let name = URL(fileURLWithPath: path).lastPathComponent
        guard exact.isEmpty,
              !installed.contains(where: { $0.appPaths.isEmpty && $0.appFileNames.contains(name) }) else {
            // A missing target or multiple owners cannot authorize either a
            // package command or ordinary removal of a possibly managed app.
            return .failure(.unavailable)
        }
        return .success(nil)
    }

    private static func package(from record: HomebrewCaskRecord) -> HomebrewPackage {
        HomebrewPackage(kind: .cask,
                        name: record.qualifiedToken,
                        displayName: record.displayName,
                        desc: nil,
                        installedVersion: record.installedVersion,
                        stableVersion: nil,
                        homepage: nil)
    }
}

enum HomebrewDependencyGraph {
    static func display(_ visible: [HomebrewPackage],
                        installed: [HomebrewPackage],
                        groupDependencies: Bool) -> (rows: [HomebrewPackage],
                                                     dependencies: [String: [HomebrewPackage]],
                                                     orphans: [HomebrewPackage]) {
        if groupDependencies { return fold(visible, installed: installed) }
        return (visible, [:], [])
    }

    /// Splits installed packages into rows the person asked for and, under
    /// each, the installed dependencies it reaches. Only packages in `visible`
    /// become rows, so a filter never hides a dependency whose parent it hid.
    /// A dependency nothing visible reaches stays a row of its own. One with a
    /// pending update stays under its parents, and those parents move up with
    /// the packages that have updates. A dependency no installed package needs
    /// any more is an orphan, listed apart with its update if it has one.
    static func fold(_ visible: [HomebrewPackage],
                     installed: [HomebrewPackage]) -> (rows: [HomebrewPackage],
                                                       dependencies: [String: [HomebrewPackage]],
                                                       orphans: [HomebrewPackage]) {
        guard installed.contains(where: { $0.installedOnRequest != nil }) else { return (visible, [:], []) }
        let formulae = installed.filter { $0.kind == .formula }
        let byName = Dictionary(formulae.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        let byToken = Dictionary(grouping: formulae) { ($0.name as NSString).lastPathComponent }

        func formula(named name: String) -> HomebrewPackage? {
            if let exact = byName[name] { return exact }
            let token = (name as NSString).lastPathComponent
            // Brew's inventory uses short names for core formulae, but a cask
            // can declare a fully qualified dependency.
            if name == "homebrew/core/\(token)" { return byName[token] }
            guard name == token, let matches = byToken[token], matches.count == 1 else { return nil }
            return matches[0]
        }

        let visibleIDs = Set(visible.map(\.id))
        var dependencies: [String: [HomebrewPackage]] = [:]
        var reached: Set<String> = []
        var needed: Set<String> = []
        for root in installed where root.installedOnRequest != false {
            var seen: Set<String> = [root.id]
            var found: [HomebrewPackage] = []
            var queue = root.requires
            while let next = queue.popLast() {
                guard let package = formula(named: next), seen.insert(package.id).inserted else { continue }
                found.append(package)
                queue += package.requires
            }
            needed.formUnion(found.map(\.id))
            guard visibleIDs.contains(root.id), !found.isEmpty else { continue }
            dependencies[root.id] = found.sorted {
                $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
            }
            reached.formUnion(found.map(\.id))
        }
        let listed = visible.filter {
            $0.installedOnRequest != false || (needed.contains($0.id) && !reached.contains($0.id))
        }
        let hasUpdates: (HomebrewPackage) -> Bool = { package in
            package.hasUpdateAvailable || dependencies[package.id]?.contains(where: \.hasUpdateAvailable) == true
        }
        let rows = listed.filter(hasUpdates) + listed.filter { !hasUpdates($0) }
        let orphans = visible.filter {
            $0.installedOnRequest == false && !needed.contains($0.id)
        }
        return (rows, dependencies, orphans)
    }
}

enum HomebrewPackageOrdering {
    static func updatesFirst(_ packages: [HomebrewPackage]) -> [HomebrewPackage] {
        packages.filter(\.hasUpdateAvailable) + packages.filter { !$0.hasUpdateAvailable }
    }
}

struct HomebrewPopularity: Hashable {
    let count: Int
    let rank: Int?
    let days: Int

    var compactCount: String {
        HomebrewAnalytics.compactCount(count)
    }

    var decimalCount: String {
        HomebrewAnalytics.decimalCount(count)
    }
}

struct HomebrewCommand: Equatable {
    let executable: String
    let arguments: [String]
}

struct HomebrewOperation {
    enum Action {
        case install
        case uninstall
        case upgrade
        case upgradeAll
        case updateHomebrew

        var clearsSelectionOnSuccess: Bool {
            switch self {
            case .uninstall:
                return true
            case .install, .upgrade, .upgradeAll, .updateHomebrew:
                return false
            }
        }

        var runningSystemImage: String {
            switch self {
            case .install:
                return "arrow.down.circle.fill"
            case .uninstall:
                return "trash.circle.fill"
            case .upgrade, .upgradeAll:
                return "arrow.up.circle.fill"
            case .updateHomebrew:
                return "arrow.triangle.2.circlepath"
            }
        }
    }

    let action: Action
    let package: HomebrewPackage?
}

enum HomebrewOperationPhase: Equatable {
    case preparing
    case downloading
    case installing
    case uninstalling
    case upgrading
    case finalizing
    case refreshing
}

enum HomebrewOperationResult: Equatable {
    case running
    case succeeded
    case failed
    case cancelled
    case needsTerminal
}

/// Dismissal policy for a finished operation's status card. Issue #566: the
/// card's timer used to wipe the technical log with it after 6 – 20 seconds;
/// the log now stays until the next operation or an explicit Clear log, and
/// only success and cancel cards dismiss themselves on a timer. A failure or
/// terminal fallback card keeps its reason (and the open-in-terminal action)
/// visible until then.
enum HomebrewCompletedOperationCleanup {
    static func cardDismissalDelay(result: HomebrewOperationResult) -> TimeInterval? {
        switch result {
        case .running: return nil
        case .succeeded: return 8
        case .cancelled: return 6
        case .failed, .needsTerminal: return nil
        }
    }
}

enum HomebrewOperationOutput: Equatable {
    case status(HomebrewOperationStatus)
    case lastLog(HomebrewOperationStatus)

    // Keep the tail, where brew prints its final result. A cut must not split
    // a UTF-8 scalar, and the omission mark counts towards the same limit.
    static let byteLimit = 256 * 1024

    static func retainedText(_ text: String) -> String {
        let bytes = text.utf8
        guard bytes.count > byteLimit else { return text }
        let mark = "…\n"
        let tail = bytes.suffix(byteLimit - mark.utf8.count)
            .drop(while: { $0 & 0xc0 == 0x80 })
        return mark + String(decoding: tail, as: UTF8.self)
    }
}

struct HomebrewOperationStatus: Equatable {
    var action: HomebrewOperation.Action
    var package: HomebrewPackage?
    var phase: HomebrewOperationPhase
    var result: HomebrewOperationResult
    var progressFraction: Double?
    var startedAt: Date
    var finishedAt: Date?
    var lastActivity: String?
    var fromUninstaller = false

    var isActive: Bool {
        result == .running
    }

    var targetID: String {
        package?.id ?? "homebrew:\(action)"
    }
}

struct HomebrewPendingAction {
    let action: HomebrewOperation.Action
    let package: HomebrewPackage?

    init(action: HomebrewOperation.Action, package: HomebrewPackage? = nil) {
        self.action = action
        self.package = package
    }
}

/// A command handed to the person's own terminal, never a named app: an
/// executable file with no extension, which macOS types as a Unix executable
/// and opens with the app the person chose to run those. A `.command` file
/// would not do, because Terminal keeps that type even on a Mac where another
/// terminal runs every other script. The file deletes itself as it starts,
/// then passes the command to the login shell, which reads it in its own
/// syntax, as it did when Terminal typed it in.
enum HomebrewTerminalScript {
    static func contents(command: String, shellPath: String) -> String {
        let shell = shellPath.isEmpty ? "/bin/sh" : shellPath
        // csh and tcsh accept -l only as their sole argument. Their interactive
        // command mode still reads the shell's startup configuration.
        let name = URL(fileURLWithPath: shell).lastPathComponent
        let arguments = ["csh", "tcsh"].contains(name) ? "-i -c" : "-l -i -c"
        return """
        #!/bin/sh
        rm -f -- "$0"
        exec \(HomebrewCommandBuilder.shellQuote(shell)) \(arguments) \(HomebrewCommandBuilder.shellQuote(command))

        """
    }

    /// Readable and runnable by the person alone, in their own temporary folder.
    static func write(command: String,
                      shellPath: String = HomebrewCommandBuilder.currentShellPath,
                      directory: URL = FileManager.default.temporaryDirectory) throws -> URL {
        let url = directory.appendingPathComponent("bento-homebrew-\(UUID().uuidString)")
        let data = Data(contents(command: command, shellPath: shellPath).utf8)
        guard FileManager.default.createFile(atPath: url.path, contents: data,
                                             attributes: [.posixPermissions: 0o700]) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: url.path])
        }
        return url
    }
}

enum HomebrewCommandBuilder {
    static let candidatePaths = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]
    static let installerCommand = #"/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)""#
    static var currentShellPath: String {
        if let shell = getpwuid(getuid())?.pointee.pw_shell {
            return String(cString: shell)
        }
        return ProcessInfo.processInfo.environment["SHELL"] ?? ""
    }

    static func installed(brewPath: String) -> HomebrewCommand {
        HomebrewCommand(executable: brewPath, arguments: ["info", "--json=v2", "--installed"])
    }

    static func outdated(brewPath: String) -> HomebrewCommand {
        HomebrewCommand(executable: brewPath, arguments: ["outdated", "--json=v2"])
    }

    /// Casks the plain listing hides because they carry their own updater.
    /// Those are exactly the apps the update check is for, so it asks for
    /// them explicitly and then checks each app bundle before believing the
    /// answer (see `AppUpdatesSupport.packageUpdates`).
    static func outdatedCasksIncludingSelfUpdating(brewPath: String) -> HomebrewCommand {
        HomebrewCommand(executable: brewPath,
                        arguments: ["outdated", "--cask", "--greedy", "--json=v2"])
    }

    static func upgradeCasks(brewPath: String, tokens: [String]) -> HomebrewCommand? {
        let valid = tokens.filter(isValidToken)
        guard !valid.isEmpty else { return nil }
        return HomebrewCommand(executable: brewPath,
                               arguments: ["upgrade", "--cask", "--greedy"] + valid)
    }

    static func update(brewPath: String) -> HomebrewCommand {
        HomebrewCommand(executable: brewPath, arguments: ["update"])
    }

    static func search(brewPath: String, kind: HomebrewPackageKind, query: String) -> HomebrewCommand {
        HomebrewCommand(executable: brewPath, arguments: ["search", kind.commandFlag, query])
    }

    static func details(brewPath: String, package: HomebrewPackage) -> HomebrewCommand {
        HomebrewCommand(executable: brewPath,
                        arguments: ["info", "--json=v2", package.kind.commandFlag, package.name])
    }

    static func install(brewPath: String, package: HomebrewPackage) -> HomebrewCommand {
        HomebrewCommand(executable: brewPath, arguments: ["install", package.kind.commandFlag, package.name])
    }

    static func uninstall(brewPath: String, package: HomebrewPackage) -> HomebrewCommand {
        HomebrewCommand(executable: brewPath, arguments: ["uninstall", package.kind.commandFlag, package.name])
    }

    static func upgrade(brewPath: String, package: HomebrewPackage) -> HomebrewCommand {
        HomebrewCommand(executable: brewPath, arguments: ["upgrade", package.kind.commandFlag, package.name])
    }

    static func upgradeAll(brewPath: String) -> HomebrewCommand {
        HomebrewCommand(executable: brewPath, arguments: ["upgrade"])
    }

    static func isValidToken(_ token: String) -> Bool {
        guard !token.isEmpty,
              !token.hasPrefix("-"),
              !token.contains(".."),
              !token.contains("//") else { return false }
        return token.range(of: #"^[A-Za-z0-9][A-Za-z0-9._+@/-]*$"#,
                           options: .regularExpression) != nil
    }

    static func shellCommand(_ command: HomebrewCommand) -> String {
        ([command.executable] + command.arguments).map(shellQuote).joined(separator: " ")
    }

    /// Homebrew 6 refuses to load packages from taps the user never
    /// confirmed ("Refusing to load formula x from untrusted tap owner/repo")
    /// and only offers an interactive prompt in a terminal. The tap name is
    /// extracted here so the app can offer the trust step as one click.
    static func untrustedTapName(fromOutput output: String) -> String? {
        guard let range = output.range(of: #"from untrusted tap ([A-Za-z0-9._-]+/[A-Za-z0-9._-]+)"#,
                                       options: .regularExpression) else { return nil }
        let name = String(output[range])
            .replacingOccurrences(of: "from untrusted tap ", with: "")
            // The refusal ends the sentence right after the name.
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return isValidToken(name) ? name : nil
    }

    static func trustTap(brewPath: String, tap: String) -> HomebrewCommand {
        HomebrewCommand(executable: brewPath, arguments: ["trust", "--tap", tap])
    }

    static func needsTerminalFallback(output: String) -> Bool {
        let lower = output.lowercased()
        return lower.contains("sudo:")
            || lower.contains("a terminal is required")
            || lower.contains("password is required")
            || lower.contains("password:")
            || lower.contains("administrator privileges")
    }

    static func shellQuote(_ value: String) -> String {
        if value.range(of: #"^[A-Za-z0-9._+@%/=:,-]+$"#, options: .regularExpression) != nil {
            return value
        }
        return "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func shellEnvLine(brewPath: String,
                             shellPath: String = HomebrewCommandBuilder.currentShellPath) -> String {
        if URL(fileURLWithPath: shellPath).lastPathComponent == "fish" {
            return "eval (\(shellQuote(brewPath)) shellenv fish)"
        }
        return #"eval "$(\#(shellQuote(brewPath)) shellenv)""#
    }

    static func shellProfilePath(homeDirectory: String = NSHomeDirectory(),
                                 shellPath: String = HomebrewCommandBuilder.currentShellPath) -> String {
        switch URL(fileURLWithPath: shellPath).lastPathComponent {
        case "bash":
            return "\(homeDirectory)/.bash_profile"
        case "fish":
            return "\(homeDirectory)/.config/fish/config.fish"
        case "zsh":
            return "\(homeDirectory)/.zprofile"
        default:
            return "\(homeDirectory)/.profile"
        }
    }

    static func shellProfilePathsToCheck(homeDirectory: String = NSHomeDirectory(),
                                         shellPath: String = HomebrewCommandBuilder.currentShellPath) -> [String] {
        let primary = shellProfilePath(homeDirectory: homeDirectory, shellPath: shellPath)
        let common = [
            "\(homeDirectory)/.config/fish/config.fish",
            "\(homeDirectory)/.zprofile",
            "\(homeDirectory)/.zshrc",
            "\(homeDirectory)/.bash_profile",
            "\(homeDirectory)/.bashrc",
            "\(homeDirectory)/.profile",
        ]
        return ([primary] + common).reduce(into: [String]()) { result, path in
            if !result.contains(path) {
                result.append(path)
            }
        }
    }

    static func shellConfigCommand(brewPath: String,
                                   homeDirectory: String = NSHomeDirectory(),
                                   shellPath: String = HomebrewCommandBuilder.currentShellPath) -> String {
        let profile = shellProfilePath(homeDirectory: homeDirectory, shellPath: shellPath)
        let profileDirectory = URL(fileURLWithPath: profile).deletingLastPathComponent().path
        let line = shellEnvLine(brewPath: brewPath, shellPath: shellPath)
        let setup = [
            "PROFILE=\(shellQuote(profile))",
            "LINE=\(shellQuote(line))",
            "/bin/mkdir -p \(shellQuote(profileDirectory))",
            #"/usr/bin/touch "$PROFILE""#,
            #"if /usr/bin/grep -qxF "$LINE" "$PROFILE" 2>/dev/null; then echo "Homebrew shell setup already exists in $PROFILE"; else { echo; echo "$LINE"; } >> "$PROFILE"; echo "Added Homebrew shell setup to $PROFILE"; fi"#,
        ].joined(separator: "; ")
        return [
            "/bin/sh -c \(shellQuote(setup))",
            line,
            "brew --version",
        ].joined(separator: "; ")
    }
}

enum HomebrewAnalytics {
    static let defaultDays = 30

    static func url(kind: HomebrewPackageKind, days: Int = defaultDays) -> URL {
        let category = kind == .formula ? "install-on-request/homebrew-core" : "cask-install/homebrew-cask"
        return URL(string: "https://formulae.brew.sh/api/analytics/\(category)/\(days)d.json")!
    }

    static func parse(_ data: Data,
                      kind: HomebrewPackageKind,
                      days: Int = defaultDays) throws -> [String: HomebrewPopularity] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [:]
        }
        let counts = counts(from: root, kind: kind)
        let rankedTokens = counts.sorted { lhs, rhs in
            if lhs.value != rhs.value { return lhs.value > rhs.value }
            return lhs.key.localizedCaseInsensitiveCompare(rhs.key) == .orderedAscending
        }
        return Dictionary(uniqueKeysWithValues: rankedTokens.enumerated().map { index, element in
            (element.key, HomebrewPopularity(count: element.value, rank: index + 1, days: days))
        })
    }

    static func enrichAndSort(_ packages: [HomebrewPackage],
                              popularity: [String: HomebrewPopularity]) -> [HomebrewPackage] {
        packages
            .map { package in
                var copy = package
                copy.popularity = popularity[package.name]
                return copy
            }
            .sorted { lhs, rhs in
                switch (lhs.popularity?.count, rhs.popularity?.count) {
                case let (left?, right?) where left != right:
                    return left > right
                case (_?, nil):
                    return true
                case (nil, _?):
                    return false
                default:
                    return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
                }
            }
    }

    static func compactCount(_ count: Int) -> String {
        if count >= 1_000_000 {
            let value = Double(count) / 1_000_000
            return value >= 10 ? "\(Int(value.rounded()))M" : String(format: "%.1fM", locale: MetricFormat.locale, value)
        }
        if count >= 1_000 {
            let value = Double(count) / 1_000
            return value >= 10 ? "\(Int(value.rounded()))K" : String(format: "%.1fK", locale: MetricFormat.locale, value)
        }
        return "\(max(count, 0))"
    }

    static func decimalCount(_ count: Int) -> String {
        NumberFormatter.localizedString(from: NSNumber(value: max(count, 0)), number: .decimal)
    }

    private static func counts(from root: [String: Any],
                               kind: HomebrewPackageKind) -> [String: Int] {
        if let grouped = root["formulae"] as? [String: [[String: Any]]] {
            let nameKey = kind == .formula ? "formula" : "cask"
            return grouped.reduce(into: [String: Int]()) { result, entry in
                guard HomebrewCommandBuilder.isValidToken(entry.key) else { return }
                let count = countForGroupedRecords(entry.value, token: entry.key, nameKey: nameKey)
                if count > 0 {
                    result[entry.key] = count
                }
            }
        }

        if let items = root["items"] as? [[String: Any]] {
            let nameKey = kind == .formula ? "formula" : "cask"
            return items.reduce(into: [String: Int]()) { result, item in
                guard let token = item[nameKey] as? String,
                      HomebrewCommandBuilder.isValidToken(token),
                      let count = intCount(item["count"]) else { return }
                result[token, default: 0] += count
            }
        }

        return [:]
    }

    private static func countForGroupedRecords(_ records: [[String: Any]],
                                               token: String,
                                               nameKey: String) -> Int {
        if let exact = records.first(where: { ($0[nameKey] as? String) == token }),
           let count = intCount(exact["count"]) {
            return count
        }
        return records.reduce(0) { total, record in
            total + (intCount(record["count"]) ?? 0)
        }
    }

    private static func intCount(_ value: Any?) -> Int? {
        if let int = value as? Int { return int }
        guard let string = value as? String else { return nil }
        let digits = string.filter(\.isNumber)
        return digits.isEmpty ? nil : Int(digits)
    }
}

enum HomebrewProgressParser {
    private static let percentageRegex = try? NSRegularExpression(pattern: #"([0-9]{1,3}(?:\.[0-9]+)?)%"#)
    private static let ansiRegex = try? NSRegularExpression(pattern: #"\u001B\[[0-9;?]*[ -/]*[@-~]"#)

    static func progressFraction(in output: String) -> Double? {
        var latest: Double?
        guard let regex = percentageRegex else { return nil }
        let range = NSRange(output.startIndex..<output.endIndex, in: output)
        regex.enumerateMatches(in: output, range: range) { match, _, _ in
            guard let match,
                  let valueRange = Range(match.range(at: 1), in: output),
                  let value = Double(output[valueRange]) else { return }
            latest = min(max(value / 100, 0), 1)
        }
        return latest
    }

    static func phase(in output: String,
                      action: HomebrewOperation.Action) -> HomebrewOperationPhase? {
        let lower = stripANSI(output).lowercased()
        if lower.contains("downloading")
            || lower.contains("fetching")
            || lower.contains("downloaded") {
            return .downloading
        }
        if lower.contains("uninstalling")
            || lower.contains("zap")
            || lower.contains("purging") {
            return .uninstalling
        }
        if lower.contains("upgrading")
            || lower.contains("upgraded") {
            return .upgrading
        }
        if action == .updateHomebrew,
           (lower.contains("updating")
            || lower.contains("updated")
            || lower.contains("already up-to-date")
            || lower.contains("already up to date")) {
            return .refreshing
        }
        if lower.contains("installing")
            || lower.contains("pouring")
            || lower.contains("moving app")
            || lower.contains("linking") {
            switch action {
            case .uninstall:
                return .uninstalling
            case .upgrade, .upgradeAll:
                return .upgrading
            case .updateHomebrew:
                return .refreshing
            case .install:
                return .installing
            }
        }
        if lower.contains("cleanup")
            || lower.contains("cleaning")
            || lower.contains("caveats")
            || lower.contains("summary")
            || lower.contains("installed!")
            || lower.contains("uninstalled") {
            return .finalizing
        }
        return nil
    }

    static func activity(in output: String) -> String? {
        lines(in: output).reversed().first { line in
            let stripped = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !stripped.isEmpty,
                  !stripped.hasPrefix("$ "),
                  !isMostlyProgressSymbols(stripped) else { return false }
            return true
        }
    }

    static func visibleError(from output: String) -> String {
        let candidates = lines(in: output).filter { line in
            let stripped = line.trimmingCharacters(in: .whitespacesAndNewlines)
            return !stripped.isEmpty
                && !stripped.hasPrefix("$ ")
                && !isMostlyProgressSymbols(stripped)
        }
        return candidates.suffix(3).joined(separator: "\n")
    }

    private static func lines(in output: String) -> [String] {
        stripANSI(output)
            .replacingOccurrences(of: "\r", with: "\n")
            .split(whereSeparator: \.isNewline)
            .map(cleanLine)
    }

    private static func cleanLine(_ line: Substring) -> String {
        var value = String(line).trimmingCharacters(in: .whitespacesAndNewlines)
        while value.hasPrefix("==>") {
            value.removeFirst(3)
            value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        while value.hasPrefix("->") {
            value.removeFirst(2)
            value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return value
    }

    private static func stripANSI(_ value: String) -> String {
        guard let regex = ansiRegex else {
            return value
        }
        let range = NSRange(value.startIndex..<value.endIndex, in: value)
        return regex.stringByReplacingMatches(in: value, range: range, withTemplate: "")
    }

    private static func isMostlyProgressSymbols(_ value: String) -> Bool {
        let allowed = CharacterSet(charactersIn: "#=-> .:%0123456789")
        let scalars = value.unicodeScalars.filter { !$0.properties.isWhitespace }
        guard !scalars.isEmpty else { return true }
        let progressCount = scalars.filter { allowed.contains($0) }.count
        return Double(progressCount) / Double(scalars.count) > 0.85
    }
}

enum HomebrewPackageReadError: LocalizedError {
    case invalidOutput
    case commandFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidOutput: return "Homebrew returned unreadable package data."
        case .commandFailed(let message): return message.isEmpty ? "Homebrew could not read package data." : message
        }
    }
}

enum HomebrewParser {
    static func parseInfoJSON(_ data: Data) throws -> [HomebrewPackage] {
        let lists = try packageLists(data)
        let packages = lists.formulae.compactMap(parseFormula) + lists.casks.compactMap(parseCask)
        guard packages.count == lists.formulae.count + lists.casks.count,
              Set(packages.map(\.id)).count == packages.count else {
            throw HomebrewPackageReadError.invalidOutput
        }
        return packages.sorted { lhs, rhs in
            if lhs.kind != rhs.kind { return lhs.kind == .cask }
            return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
        }
    }

    static func parseInfoCommandOutput(_ output: String) throws -> [HomebrewPackage] {
        try parseCommandOutput(output, parse: parseInfoJSON)
    }

    static func parseSearchOutput(_ output: String,
                                  kind: HomebrewPackageKind,
                                  installed: [HomebrewPackage],
                                  query: String = "") -> [HomebrewPackage] {
        let installedByID = Dictionary(uniqueKeysWithValues: installed.map { ($0.id, $0) })
        let queryComponents = query.split(separator: "/")
        // Brew's exact tapped search prints the short token even for a qualified query.
        let shortQuery = queryComponents.count == 3 && HomebrewCommandBuilder.isValidToken(query)
            ? queryComponents.last : nil
        let repository = kind == .cask ? "cask" : "core"
        let official = queryComponents.count == 3
            && (queryComponents[0] == "homebrew" || queryComponents[0] == "Homebrew")
            && (queryComponents[1] == repository || queryComponents[1] == "homebrew-" + repository)
        var seen: Set<String> = []
        return output
            .split(whereSeparator: \.isNewline)
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { HomebrewCommandBuilder.isValidToken($0) }
            .compactMap { result -> HomebrewPackage? in
                let token = shortQuery == result[...] && !official ? query : result
                let id = "\(kind.rawValue):\(token)"
                guard seen.insert(id).inserted else { return nil }
                if let installedPackage = installedByID[id] { return installedPackage }
                return HomebrewPackage(kind: kind,
                                       name: token,
                                       displayName: token,
                                       desc: nil,
                                       installedVersion: nil,
                                       stableVersion: nil,
                                       homepage: nil)
            }
    }

    /// Installed casks with the app bundles they install, so a package token
    /// can be traced back to the app on disk.
    static func parseInstalledCaskRecords(_ output: String) throws -> [HomebrewCaskRecord] {
        for json in [output] + balancedJSONObjects(in: output) {
            let data = Data(json.utf8)
            guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let casks = root["casks"] as? [[String: Any]] else { continue }
            guard casks.allSatisfy({ ($0["installed"] as? String)?.isEmpty == false
                && $0["artifacts"] is [[String: Any]] }) else {
                throw HomebrewOwnershipError.unavailable
            }
            let records = casks.compactMap(parseCaskRecord)
            guard records.count == casks.count else { throw HomebrewOwnershipError.unavailable }
            return records
        }
        throw HomebrewOwnershipError.unavailable
    }

    private static func parseCaskRecord(_ item: [String: Any]) -> HomebrewCaskRecord? {
        guard let token = item["token"] as? String,
              HomebrewCommandBuilder.isValidToken(token) else { return nil }
        let displayName = (item["name"] as? [String])?.first(where: { !$0.isEmpty }) ?? token
        let installed = item["installed"] as? String
        var appFileNames: [String] = []
        var appPaths: [String] = []
        for artifact in (item["artifacts"] as? [Any] ?? []) {
            guard let entry = artifact as? [String: Any],
                  let apps = entry["app"] as? [Any] else { continue }
            // The resolved target is the installed location. A source path is
            // only useful as a name fallback for older output.
            var targets: [String] = []
            var sources: [String] = []
            for app in apps {
                if let source = app as? String {
                    sources.append(source)
                } else if let mapping = app as? [String: Any],
                          let target = mapping["target"] as? String {
                    targets.append(target)
                }
            }
            if let target = entry["target"] as? String, !target.isEmpty {
                targets = [target]
            }
            for candidate in targets.isEmpty ? sources : targets {
                let fileName = URL(fileURLWithPath: candidate).lastPathComponent
                if fileName.lowercased().hasSuffix(".app"), !appFileNames.contains(fileName) {
                    appFileNames.append(fileName)
                }
            }
            for candidate in targets where candidate.hasPrefix("/") {
                let path = URL(fileURLWithPath: candidate).standardizedFileURL.path
                if path.lowercased().hasSuffix(".app"), !appPaths.contains(path) {
                    appPaths.append(path)
                }
            }
        }
        return HomebrewCaskRecord(token: token,
                                  qualifiedToken: qualifiedCaskToken(item, token: token),
                                  displayName: displayName,
                                  installedVersion: installed?.isEmpty == false ? installed : nil,
                                  appFileNames: appFileNames,
                                  appPaths: appPaths)
    }

    static func parseOutdatedJSON(_ data: Data) throws -> [String: HomebrewPackageUpdate] {
        let lists = try packageLists(data)
        let formulae = lists.formulae.compactMap { parseOutdatedItem($0, kind: .formula) }
        let casks = lists.casks.compactMap { parseOutdatedItem($0, kind: .cask) }
        let updates = formulae + casks
        guard updates.count == lists.formulae.count + lists.casks.count,
              Set(updates.map(\.id)).count == updates.count else {
            throw HomebrewPackageReadError.invalidOutput
        }
        return Dictionary(uniqueKeysWithValues: updates.map { ($0.id, $0) })
    }

    static func parseOutdatedCommandOutput(_ output: String) throws -> [String: HomebrewPackageUpdate] {
        try parseCommandOutput(output, parse: parseOutdatedJSON)
    }

    private static func parseFormula(_ item: [String: Any]) -> HomebrewPackage? {
        guard let name = item["name"] as? String,
              HomebrewCommandBuilder.isValidToken(name) else { return nil }
        let fullName = item["full_name"] as? String
        let identifier = fullName.flatMap { fullName in
            HomebrewCommandBuilder.isValidToken(fullName) ? fullName : nil
        } ?? name
        let installed = item["installed"] as? [[String: Any]] ?? []
        let installedVersions = installed.compactMap { $0["version"] as? String }
        let stable = (item["versions"] as? [String: Any])?["stable"] as? String
        let onRequestFlags = installed.compactMap { $0["installed_on_request"] as? Bool }
        let requires = installed
            .flatMap { $0["runtime_dependencies"] as? [[String: Any]] ?? [] }
            .compactMap { $0["full_name"] as? String }
        return HomebrewPackage(kind: .formula,
                               name: identifier,
                               displayName: fullName ?? name,
                               desc: item["desc"] as? String,
                               installedVersion: installedVersions.isEmpty ? nil : installedVersions.joined(separator: ", "),
                               stableVersion: stable,
                               homepage: item["homepage"] as? String,
                               installedOnRequest: onRequestFlags.isEmpty ? nil : onRequestFlags.contains(true),
                               requires: requires)
    }

    private static func parseCask(_ item: [String: Any]) -> HomebrewPackage? {
        guard let token = item["token"] as? String,
              HomebrewCommandBuilder.isValidToken(token) else { return nil }
        let displayName: String
        if let names = item["name"] as? [String], let first = names.first, !first.isEmpty {
            displayName = first
        } else {
            displayName = token
        }
        let installed = item["installed"] as? String
        let dependsOn = item["depends_on"] as? [String: Any]
        return HomebrewPackage(kind: .cask,
                               name: qualifiedCaskToken(item, token: token),
                               displayName: displayName,
                               desc: item["desc"] as? String,
                               installedVersion: installed?.isEmpty == false ? installed : nil,
                               stableVersion: item["version"] as? String,
                               homepage: item["homepage"] as? String,
                               requires: dependsOn?["formula"] as? [String] ?? [])
    }

    private static func qualifiedCaskToken(_ item: [String: Any], token: String) -> String {
        guard let fullToken = item["full_token"] as? String,
              HomebrewCommandBuilder.isValidToken(fullToken),
              (fullToken as NSString).lastPathComponent == token else { return token }
        return fullToken
    }

    private static func parseOutdatedItem(_ item: [String: Any],
                                          kind: HomebrewPackageKind) -> HomebrewPackageUpdate? {
        guard let name = (item["name"] as? String) ?? (item["token"] as? String),
              HomebrewCommandBuilder.isValidToken(name),
              let currentVersion = item["current_version"] as? String,
              !currentVersion.isEmpty else { return nil }
        let installedVersions = (item["installed_versions"] as? [String]) ?? []
        return HomebrewPackageUpdate(kind: kind,
                                     name: name,
                                     installedVersions: installedVersions,
                                     currentVersion: currentVersion,
                                     isPinned: item["pinned"] as? Bool ?? false)
    }

    private static func packageLists(_ data: Data) throws -> (formulae: [[String: Any]], casks: [[String: Any]]) {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              root["formulae"] != nil || root["casks"] != nil,
              let formulae = (root["formulae"] ?? []) as? [[String: Any]],
              let casks = (root["casks"] ?? []) as? [[String: Any]] else {
            throw HomebrewPackageReadError.invalidOutput
        }
        return (formulae, casks)
    }

    private static func parseCommandOutput<T>(_ output: String, parse: (Data) throws -> T) throws -> T {
        if let result = try? parse(Data(output.utf8)) { return result }
        for json in balancedJSONObjects(in: output) {
            if let result = try? parse(Data(json.utf8)) { return result }
        }
        throw HomebrewPackageReadError.invalidOutput
    }

    private static func balancedJSONObjects(in output: String) -> [String] {
        var objects: [String] = []
        var start: String.Index?
        var depth = 0
        var inString = false
        var escaping = false

        var index = output.startIndex
        while index < output.endIndex {
            let character = output[index]

            if start == nil {
                if character == "{" {
                    start = index
                    depth = 1
                    inString = false
                    escaping = false
                }
                index = output.index(after: index)
                continue
            }

            if inString {
                if escaping {
                    escaping = false
                } else if character == "\\" {
                    escaping = true
                } else if character == "\"" {
                    inString = false
                }
            } else if character == "\"" {
                inString = true
            } else if character == "{" {
                depth += 1
            } else if character == "}" {
                depth -= 1
                if depth == 0, let objectStart = start {
                    let end = output.index(after: index)
                    objects.append(String(output[objectStart..<end]))
                    start = nil
                    depth = 0
                }
                if depth < 0 {
                    start = nil
                    depth = 0
                }
            }

            index = output.index(after: index)
        }

        return objects
    }
}
