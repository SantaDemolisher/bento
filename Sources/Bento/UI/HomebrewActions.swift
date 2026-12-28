// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import SwiftUI

/// What each Homebrew action is called, asks and says while it runs, wherever
/// it is offered.
extension HomebrewOperation.Action {
    private typealias Words = (title: String, question: String, explanation: String, running: String)

    private var words: Words {
        let s = L10n.shared.s
        switch self {
        case .install:
            return (s.homebrewInstall, s.homebrewConfirmInstallTitle, s.homebrewConfirmInstallBodyFormat,
                    s.homebrewOperationInstalling)
        case .uninstall:
            return (s.homebrewUninstall, s.homebrewConfirmUninstallTitle, s.homebrewConfirmUninstallBodyFormat,
                    s.homebrewOperationUninstalling)
        case .upgrade:
            return (s.homebrewUpgrade, s.homebrewConfirmUpgradeTitle, s.homebrewConfirmUpgradeBodyFormat,
                    s.homebrewOperationUpgrading)
        case .upgradeAll:
            return (s.homebrewUpgradeAll, s.homebrewConfirmUpgradeAllTitle, s.homebrewConfirmUpgradeAllBody,
                    s.homebrewOperationUpgrading)
        case .updateHomebrew:
            return (s.homebrewUpdateHomebrew, s.homebrewConfirmUpdateHomebrewTitle, s.homebrewConfirmUpdateHomebrewBody,
                    s.homebrewOperationRefreshing)
        }
    }

    var title: String { words.title }
    var question: String { words.question }
    var running: String { words.running }

    fileprivate func explanation(for package: HomebrewPackage?) -> String {
        switch self {
        case .upgradeAll, .updateHomebrew: return words.explanation
        case .install, .uninstall, .upgrade: return package.map { String(format: words.explanation, $0.displayName) } ?? ""
        }
    }
}

extension HomebrewPendingAction {
    var explanation: String { action.explanation(for: package) }

    @MainActor func run(on homebrew: HomebrewManager) {
        switch (action, package) {
        case (.install, let package?): homebrew.install(package)
        case (.uninstall, let package?): homebrew.uninstall(package)
        case (.upgrade, let package?): homebrew.upgrade(package)
        case (.upgradeAll, _): homebrew.upgradeAll()
        case (.updateHomebrew, _): homebrew.updateHomebrew()
        case (.install, nil), (.uninstall, nil), (.upgrade, nil): break
        }
    }
}

extension HomebrewManager {
    /// The operation working on this package right now.
    func activeStatus(for package: HomebrewPackage) -> HomebrewOperationStatus? {
        guard let status = operationStatus, status.isActive, status.package?.id == package.id else { return nil }
        return status
    }

    func installed(_ filter: HomebrewInstalledFilter) -> [HomebrewPackage] {
        installed.filter { filter.kind == nil || $0.kind == filter.kind }
    }
}

/// The raw values are the segments of the panel's picker.
enum HomebrewInstalledFilter: Int, CaseIterable {
    case all, cask, formula

    var kind: HomebrewPackageKind? {
        switch self {
        case .all: return nil
        case .cask: return .cask
        case .formula: return .formula
        }
    }
}

extension HomebrewPopularity {
    var explanation: String {
        String(format: L10n.shared.s.homebrewPopularityFormat, decimalCount, "\(days)")
    }
}

/// A word or number in a tinted capsule beside a package.
struct HomebrewBadge: View {
    let text: String
    let tint: Color
    let size: CGFloat
    let padding: CGSize

    var body: some View {
        Text(text)
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, padding.width)
            .padding(.vertical, padding.height)
            .background(Capsule().fill(tint.opacity(0.12)))
    }

    init(_ text: String, tint: Color, size: CGFloat, padding: CGSize) {
        self.text = text
        self.tint = tint
        self.size = size
        self.padding = padding
    }

    /// Whether the package is installed, can be updated or is being worked on.
    @MainActor init(statusOf package: HomebrewPackage, size: CGFloat, padding: CGSize) {
        let s = L10n.shared.s
        let (text, tint): (String, Color) =
            if let active = HomebrewManager.shared.activeStatus(for: package) { (active.action.running, .accentColor) }
            else if package.update != nil { (s.homebrewUpdateAvailableBadge, .orange) }
            else if package.isInstalled { (s.homebrewInstalledBadge, .green) }
            else { (s.homebrewNotInstalledBadge, .secondary) }
        self.init(text, tint: tint, size: size, padding: padding)
    }
}
