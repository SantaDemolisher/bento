// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

struct HomebrewSettings: View {
    private static let packageListTopID = "homebrew-settings-package-list-top"

    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var homebrew = HomebrewManager.shared
    @AppStorage(DefaultsKey.homebrewGroupDependencies) private var homebrewGroupDependencies = true
    @State private var query = ""
    @State private var searchKind: HomebrewPackageKind = .cask
    @State private var installedFilter = HomebrewInstalledFilter.all
    @State private var pendingAction: HomebrewPendingAction?
    @State private var expandedPackageIDs: Set<String> = []

    var body: some View {
        VStack(spacing: 0) {
            Label(l10n.s.homebrewName, systemImage: "shippingbox")
                .font(.system(size: 14, weight: .semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            Divider()
            Group {
                if homebrew.brewPath == nil {
                    VStack(spacing: 0) {
                        missingState
                        operationLog
                    }
                } else {
                    content
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onAppear {
            if homebrew.installed.isEmpty {
                homebrew.refreshInstalled()
            }
        }
        .onChange(of: query) { _, _ in resetContextSelection() }
        .onChange(of: searchKind) { _, _ in resetContextSelection() }
        .onChange(of: installedFilter) { _, _ in clearSelectionIfHidden() }
        .confirmationDialog(pendingAction?.action.question ?? "",
                            isPresented: $pendingAction.isPresent(),
                            titleVisibility: .visible) {
            if let pendingAction {
                Button(pendingAction.action.title, role: pendingAction.action == .uninstall ? .destructive : nil) {
                    self.pendingAction = nil
                    pendingAction.run(on: homebrew)
                }
            }
            Button(l10n.s.uninstallerCancel, role: .cancel) { pendingAction = nil }
        } message: {
            if let pendingAction {
                Text(pendingAction.explanation)
            }
        }
    }

    private var content: some View {
        VStack(spacing: 0) {
            toolbar
                .padding([.horizontal, .top], 16)
                .padding(.bottom, 12)
            if !homebrew.isShellConfigured {
                Divider()
                shellSetupBanner
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
            }
            Divider()
            HStack(spacing: 0) {
                packageList
                    .frame(width: 232)
                    .frame(maxHeight: .infinity)
                Divider()
                detailPane
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var toolbar: some View {
        VStack(alignment: .leading, spacing: 9) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    searchField
                    packageKindPicker
                    searchButton
                    refreshButton
                    updateHomebrewButton
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        searchField
                        packageKindPicker
                    }
                    HStack(spacing: 8) {
                        searchButton
                        refreshButton
                        updateHomebrewButton
                        Spacer(minLength: 0)
                    }
                }
            }

            HStack(spacing: 8) {
                Picker("", selection: $installedFilter) {
                    Text("\(l10n.s.homebrewAll) \(homebrew.installed.count)").tag(HomebrewInstalledFilter.all)
                    Text("\(l10n.s.homebrewCasks) \(homebrew.installed(.cask).count)").tag(HomebrewInstalledFilter.cask)
                    Text("\(l10n.s.homebrewFormulas) \(homebrew.installed(.formula).count)").tag(HomebrewInstalledFilter.formula)
                }
                .pickerStyle(.segmented)
                .frame(width: 300)
                outdatedSummary
            }
            HStack {
                Spacer(minLength: 0)
                Toggle(l10n.s.homebrewGroupDependencies, isOn: $homebrewGroupDependencies)
                    .font(.caption)
                    .controlSize(.small)
            }
        }
    }

    private var searchField: some View {
        TextField(l10n.s.homebrewSearchPlaceholder, text: $query)
            .textFieldStyle(.roundedBorder)
            .frame(minWidth: 150)
            .onSubmit { search() }
    }

    private var packageKindPicker: some View {
        Picker("", selection: $searchKind) {
            Text(l10n.s.homebrewCasks).tag(HomebrewPackageKind.cask)
            Text(l10n.s.homebrewFormulas).tag(HomebrewPackageKind.formula)
        }
        .labelsHidden()
        .frame(width: 116)
    }

    private var searchButton: some View {
        Button(l10n.s.homebrewSearchButton, systemImage: "magnifyingglass") { search() }
            .fixedSize()
            .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || homebrew.isBusy)
    }

    private var refreshButton: some View {
        Button { homebrew.refreshInstalled() } label: {
            Image(systemName: "arrow.clockwise")
        }
        .fixedSize()
        .help(l10n.s.homebrewRefresh)
        .disabled(homebrew.isBusy)
    }

    private var updateHomebrewButton: some View {
        Button(l10n.s.homebrewUpdateHomebrew, systemImage: "arrow.triangle.2.circlepath") {
            pendingAction = HomebrewPendingAction(action: .updateHomebrew)
        }
        .fixedSize()
        .disabled(homebrew.isBusy)
    }

    @ViewBuilder
    private var outdatedSummary: some View {
        if homebrew.isLoadingOutdated {
            HStack(spacing: 5) {
                ProgressView()
                    .controlSize(.mini)
                Caption(l10n.s.homebrewUpdates)
            }
        } else if homebrew.outdatedCount > 0 {
            HStack(spacing: 8) {
                Label("\(l10n.s.homebrewUpdates) \(homebrew.outdatedCount)", systemImage: "arrow.up.circle.fill")
                    .captionStyle(.orange)
                Button(l10n.s.homebrewUpgradeAll, systemImage: "arrow.up.circle") {
                    pendingAction = HomebrewPendingAction(action: .upgradeAll)
                }
                .controlSize(.small)
                .disabled(homebrew.isBusy)
            }
        }
    }

    private var shellSetupBanner: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "terminal")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 4) {
                Text(l10n.s.homebrewShellSetupTitle)
                    .font(.system(size: 12, weight: .semibold))
                Caption(homebrew.didOpenShellConfig ? l10n.s.homebrewShellSetupOpened : l10n.s.homebrewShellSetupBody)
            }
            Spacer(minLength: 0)
            Button(l10n.s.homebrewShellSetupButton, systemImage: "wrench.and.screwdriver") {
                homebrew.openShellConfiguration()
            }
            .controlSize(.small)
            .buttonStyle(.borderedProminent)
            Button(action: homebrew.refreshShellConfigurationStatus) {
                Image(systemName: "arrow.clockwise")
            }
            .controlSize(.small)
            .help(l10n.s.homebrewRefresh)
        }
    }

    private var packageList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    Color.clear
                        .frame(height: 0)
                        .id(Self.packageListTopID)
                    searchResultsSection
                    installedPackagesSection
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: homebrew.operationStatus?.result) { _, result in
                guard result == .succeeded,
                      homebrew.operationStatus?.action.clearsSelectionOnSuccess == true else { return }
                proxy.scrollTo(Self.packageListTopID, anchor: .top)
            }
        }
    }

    @ViewBuilder
    private var searchResultsSection: some View {
        if homebrew.isSearching {
            packageSection(l10n.s.homebrewSearchResults) {
                loadingRow(l10n.s.homebrewLoading)
            }
        } else if !homebrew.searchResults.isEmpty {
            packageSection(l10n.s.homebrewSearchResults, count: homebrew.searchResults.count) {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(homebrew.searchResults) { package in
                        packageRow(package)
                    }
                }
            }
        } else if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            packageSection(l10n.s.homebrewSearchResults, count: 0) {
                packageMessage(l10n.s.homebrewSearchEmpty)
            }
        }
    }

    @ViewBuilder
    private var installedPackagesSection: some View {
        let folded = HomebrewDependencyGraph.display(filteredInstalled,
                                                      installed: homebrew.installed,
                                                      groupDependencies: homebrewGroupDependencies)
        packageSection(l10n.s.homebrewInstalled, count: filteredInstalled.count) {
            if homebrew.isLoadingInstalled {
                loadingRow(l10n.s.homebrewLoading)
            } else if folded.rows.isEmpty && folded.orphans.isEmpty {
                packageMessage(l10n.s.homebrewNoPackages)
            } else {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(folded.rows) { package in
                        let dependencies = folded.dependencies[package.id] ?? []
                        let isExpanded = expandedPackageIDs.contains(package.id)
                        HStack(spacing: 2) {
                            Button {
                                if isExpanded {
                                    expandedPackageIDs.remove(package.id)
                                } else {
                                    expandedPackageIDs.insert(package.id)
                                }
                            } label: {
                                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 12, height: 20)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .opacity(dependencies.isEmpty ? 0 : 1)
                            .disabled(dependencies.isEmpty)
                            .help("\(l10n.s.homebrewDependencies): \(dependencies.count)")
                            .accessibilityLabel("\(l10n.s.homebrewDependencies): \(package.displayName)")
                            .accessibilityValue(isExpanded ? l10n.s.disclosureExpanded : l10n.s.disclosureCollapsed)
                            .accessibilityHidden(dependencies.isEmpty)
                            packageRow(package,
                                       dependencyUpdates: dependencies.filter(\.hasUpdateAvailable).count)
                        }
                        if isExpanded {
                            ForEach(dependencies) { dependency in
                                packageRow(dependency)
                                    .padding(.leading, 28)
                            }
                        }
                    }
                }
            }
        }
        if !homebrew.isLoadingInstalled && !folded.orphans.isEmpty {
            packageSection(l10n.s.homebrewOrphans, count: folded.orphans.count) {
                packageMessage(l10n.s.homebrewOrphansNote)
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(folded.orphans) { package in
                        packageRow(package)
                    }
                }
            }
        }
    }

    private func packageSection<Content: View>(_ title: String,
                                               count: Int? = nil,
                                               @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                if let count {
                    countBadge(count)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func countBadge(_ count: Int) -> some View {
        Text("\(count)")
            .font(.system(size: 9, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(Capsule().fill(Color.primary.opacity(0.06)))
    }

    private func loadingRow(_ text: String) -> some View {
        HStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
            Caption(text)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func packageMessage(_ text: String) -> some View {
        Caption(text)
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func packageRow(_ package: HomebrewPackage, dependencyUpdates: Int = 0) -> some View {
        HStack(spacing: 8) {
            Button {
                homebrew.select(package)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: package.kind == .formula ? "terminal" : "app")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 16)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(package.displayName)
                            .font(.system(size: 12, weight: homebrew.selectedPackage?.id == package.id ? .semibold : .regular))
                            .lineLimit(1)
                        Text(package.versionText ?? package.name)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if dependencyUpdates > 0 {
                        Text(String(format: l10n.s.homebrewDependencyUpdatesFormat, dependencyUpdates))
                            .font(.system(size: 10))
                            .foregroundStyle(.orange)
                            .lineLimit(1)
                    }
                    if let popularity = package.popularity {
                        HomebrewBadge(popularity.compactCount, tint: .accentColor, size: 10,
                                      padding: CGSize(width: 6, height: 2))
                            .help(popularity.explanation)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .buttonStyle(.plain)
            if homebrew.activeStatus(for: package) != nil {
                ProgressView()
                    .controlSize(.mini)
            } else if let update = package.update {
                updateButton(package, update: update)
            } else if package.isInstalled {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.system(size: 11))
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(homebrew.selectedPackage?.id == package.id ? Color.accentColor.opacity(0.12) : Color.clear)
        )
        .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .contextMenu {
            packageContextMenu(package)
        }
    }

    private func updateButton(_ package: HomebrewPackage, update: HomebrewPackageUpdate) -> some View {
        Button {
            pendingAction = HomebrewPendingAction(action: .upgrade, package: package)
        } label: {
            Image(systemName: "arrow.up.circle.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.orange)
                .frame(width: 22, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(homebrew.isBusy)
        .help("\(l10n.s.homebrewUpgrade): \(update.versionSummary)")
        .accessibilityLabel(l10n.s.homebrewUpgrade)
    }

    @ViewBuilder
    private func packageContextMenu(_ package: HomebrewPackage) -> some View {
        Button(l10n.s.homebrewDetailsTitle, systemImage: "info.circle") { homebrew.select(package) }
        Group {
            if package.update != nil { actionButton(.upgrade, package) }
            actionButton(package.isInstalled ? .uninstall : .install, package)
        }
        .disabled(homebrew.isBusy || homebrew.activeStatus(for: package) != nil)
    }

    private func actionButton(_ action: HomebrewOperation.Action, _ package: HomebrewPackage) -> some View {
        Button(action.title, systemImage: action == .upgrade ? "arrow.up.circle"
               : action == .uninstall ? "trash" : "arrow.down.circle",
               role: action == .uninstall ? .destructive : nil) {
            pendingAction = HomebrewPendingAction(action: action, package: package)
        }
    }

    private var detailPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if homebrew.isLoadingDetails {
                        ProgressView(l10n.s.homebrewLoading)
                    }
                    if let package = homebrew.selectedPackage {
                        packageDetail(package)
                    } else {
                        emptyDetail
                    }
                    if let tap = homebrew.untrustedTap {
                        HomebrewTrustCard(tap: tap)
                    }
                    if let error = homebrew.errorMessage, !error.isEmpty {
                        Label(error, systemImage: "exclamationmark.triangle.fill").captionStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            operationLog
        }
    }

    private func packageDetail(_ package: HomebrewPackage) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(package.displayName)
                    .font(.system(size: 18, weight: .semibold))
                    .lineLimit(2)
                HomebrewBadge(statusOf: package, size: 10, padding: CGSize(width: 7, height: 3))
            }
            Text(package.name)
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)

            if let desc = package.desc, !desc.isEmpty {
                Text(desc)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 6) {
                detailRow(l10n.s.homebrewVersion,
                          package.update?.installedText.isEmpty == false
                            ? package.update?.installedText ?? "-"
                            : package.versionText ?? "-")
                if let update = package.update {
                    detailRow(l10n.s.homebrewLatestVersion, update.currentVersion)
                }
                detailRow(l10n.s.homebrewDescription, packageKindLabel(package.kind))
                if let popularity = package.popularity {
                    detailRow(l10n.s.homebrewPopularity, popularity.explanation)
                }
                if let homepage = package.homepage,
                   let url = URL(string: homepage) {
                    Link(l10n.s.homebrewHomepage, destination: url)
                }
            }
            .font(.caption)

            HStack(spacing: 8) {
                if let status = homebrew.activeStatus(for: package) {
                    Label(status.action.running, systemImage: "hourglass")
                        .foregroundStyle(.secondary)
                } else if package.isInstalled {
                    if package.update != nil { actionButton(.upgrade, package).buttonStyle(.borderedProminent) }
                    actionButton(.uninstall, package)
                } else {
                    actionButton(.install, package).buttonStyle(.borderedProminent)
                }
            }
            .disabled(homebrew.isBusy)
        }
    }

    @ViewBuilder
    private var operationLog: some View {
        if let output = homebrew.operationOutput {
            Divider()
            HomebrewOperationOutputView(homebrew: homebrew, output: output, compact: false)
                .padding(12)
        }
    }

    private var missingState: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "shippingbox")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(.secondary)
            Text(l10n.s.homebrewMissingTitle)
                .font(.system(size: 16, weight: .semibold))
            Text(l10n.s.homebrewMissingBody)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)
            Button(l10n.s.homebrewInstallHomebrew, systemImage: "terminal") { homebrew.openHomebrewInstaller() }
                .buttonStyle(.borderedProminent)
            Caption(homebrew.didOpenInstaller ? l10n.s.homebrewInstallHomebrewOpened : l10n.s.homebrewInstallHomebrewCaption)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)
            Caption("Its installer comes from raw.githubusercontent.com.")
            if let error = homebrew.errorMessage, !error.isEmpty {
                Label(error, systemImage: "exclamationmark.triangle.fill").captionStyle(.orange)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 360)
            }
            Button(l10n.s.homebrewRefresh, systemImage: "arrow.clockwise") { homebrew.refreshInstalled() }
            Spacer()
        }
        .padding(28)
    }

    private var emptyDetail: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(l10n.s.homebrewDetailsTitle, systemImage: "shippingbox")
                .font(.system(size: 18, weight: .semibold))
            Text(l10n.s.homebrewNoSelection)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func detailRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }

    private var filteredInstalled: [HomebrewPackage] {
        HomebrewPackageOrdering.updatesFirst(homebrew.installed(installedFilter))
    }

    private func search() {
        resetContextSelection()
        homebrew.search(query: query, kind: searchKind)
    }

    private func resetContextSelection() {
        pendingAction = nil
        homebrew.clearSelection()
    }

    private func clearSelectionIfHidden() {
        pendingAction = nil
        guard let selected = homebrew.selectedPackage else { return }
        let isVisible = (homebrew.searchResults + filteredInstalled).contains { $0.id == selected.id }
        if !isVisible {
            homebrew.clearSelection()
        }
    }

    private func packageKindLabel(_ kind: HomebrewPackageKind) -> String {
        kind == .formula ? l10n.s.homebrewFormulas : l10n.s.homebrewCasks
    }
}

/// One-click resolution for Homebrew's tap trust requirement: explains the
/// confirmation, trusts the tap and resumes whatever the refusal interrupted.
struct HomebrewTrustCard: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var homebrew = HomebrewManager.shared
    let tap: String
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 6 : 8) {
            Label(l10n.s.homebrewTrustTitle, systemImage: "checkmark.shield")
                .font(compact ? .system(size: 11, weight: .semibold) : .headline)
            Text(String(format: l10n.s.homebrewTrustCaption, tap))
                .font(compact ? .system(size: 9.5) : .caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: homebrew.trustTapAndContinue) {
                HStack(spacing: 5) {
                    if homebrew.isTrustingTap {
                        ProgressView()
                            .controlSize(.mini)
                    }
                    Text(l10n.s.homebrewTrustButton)
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(compact ? .small : .regular)
            .disabled(homebrew.isTrustingTap)
        }
        .padding(compact ? 8 : 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.orange.opacity(0.09)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.orange.opacity(0.22), lineWidth: 1))
    }
}
