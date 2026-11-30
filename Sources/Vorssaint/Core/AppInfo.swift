// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// The issue forms in Bento's GitHub repository. Each raw value is a file in
/// `.github/ISSUE_TEMPLATE`.
enum IssueForm: String, CaseIterable {
    case bug = "bug_report.yml"
    case feature = "feature_request.yml"

    var url: URL {
        AppInfo.repositoryURL.appending(path: "issues/new")
            .appending(queryItems: [URLQueryItem(name: "template", value: rawValue)])
    }
}

/// Static identity of the app, shared by UI, notifications and tooling.
enum AppInfo {
    static let name = "Bento"
    static let copyright = "Bento · based on Vorssaint (GPL-3.0-or-later)"
    /// Vorssaint's release tours, What's New, media and donation invitations
    /// stay off: they describe upstream releases, not Bento's.
    static let hasUpdateFeed = false
    /// Bento: Bento checks and installs its own releases, published on
    /// GitHub by `Tools/release.sh`. Never upstream Vorssaint's.
    static let checksForUpdates = true
    static let updateRepository = "SantaDemolisher/bento"
    /// The Apple team whose signature an update must carry to be installed.
    static let updateSigningTeam = "QGS5WC3XA6"
    static let websiteURL = URL(string: "https://vorssaint.com")!
    static let repositoryURL = URL(string: "https://github.com/SantaDemolisher/bento")!
    static let coffeeURL = URL(string: "https://buymeacoffee.com/vorssaint")!
    static let discordURL = URL(string: "https://discord.gg/M6BwWH4BJp")!
    static let socialURL = URL(string: "https://x.com/vorssaint")!

    /// The bundle version. The fallback only applies to the bare binary
    /// (e.g. `--selftest`), never the shipped app, which reads its Info.plist.
    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }

    /// True for the local "Vorssaint (Developer)" build (bundle id ends in `.dev`).
    /// It is never published and never auto-updates; all work is tested here first.
    static var isDeveloperBuild: Bool {
        let id = Bundle.main.bundleIdentifier ?? ""
        return id.hasSuffix(".dev") || id.contains(".dev.")
    }

    /// True when the current version is a pre-release (e.g. 3.3.4-beta.1 or 3.3.4-rc.1).
    static var isBeta: Bool {
        if isDeveloperBuild && UserDefaults.standard.bool(forKey: DefaultsKey.simulateBetaUI) {
            return true
        }
        let v = version.lowercased()
        return v.contains("-beta") || v.contains("-rc") || v.contains("-alpha")
    }

    /// The git commit a Developer build was compiled from, e.g. "ed2ebba · 2026-06-15 21:30"
    /// (or with a "-dirty" suffix on the SHA for uncommitted changes). build.sh stamps
    /// this into the Developer bundle only, so you can confirm at a glance that the
    /// running dev app matches the source you are about to change. nil in the official app.
    static var buildCommit: String? {
        Bundle.main.object(forInfoDictionaryKey: "BentoBuildCommit") as? String
    }
}
