// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import SwiftUI

struct PanelHomebrewView: View {
    private static let packageListTopID = "panel-homebrew-package-list-top"

    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var homebrew = HomebrewManager.shared
    @Environment(\.notchPresentation) private var inNotch
    @State private var query = ""
    @State private var searchKind: HomebrewPackageKind = .cask
    @State private var mode: PanelHomebrewMode = .search
    @State private var filter: HomebrewInstalledFilter = .all
    @State private var pendingAction: HomebrewPendingAction?

    var onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if homebrew.brewPath == nil {
                missingState
            } else {
                modePicker
                shellSetupCard
                if mode == .search {
                    searchControls
                    packageList(homebrew.searchResults,
                                emptyText: searchEmptyText,
                                isLoading: homebrew.isSearching
                                    || (!homebrew.searchResults.isEmpty && homebrew.isLoadingPopularity))
                } else {
                    installedControls
                    packageList(filteredInstalled,
                                emptyText: l10n.s.homebrewNoPackages,
                                isLoading: homebrew.isLoadingInstalled)
                }
                errorBanner
                detailCard
            }
            operationCard
        }
        .onAppear {
            if homebrew.installed.isEmpty {
                homebrew.refreshInstalled()
            }
        }
        .onChange(of: query) { _, _ in resetContextSelection() }
        .onChange(of: mode) { _, _ in resetContextSelection() }
        .onChange(of: filter) { _, _ in resetContextSelection() }
        .onChange(of: searchKind) { _, _ in resetContextSelection() }
        .onDisappear {
            PanelInteractionState.shared.isPresentingPopoverModal = false
        }
        .confirmationDialog(pendingAction?.action.question ?? "",
                            isPresented: Binding(get: { pendingAction != nil },
                                                 set: { if !$0 { dismissConfirmation() } }),
                            titleVisibility: .visible) {
            if let pendingAction {
                Button(pendingAction.action.title, role: pendingAction.action == .uninstall ? .destructive : nil) {
                    pendingAction.run(on: homebrew)
                    dismissConfirmation()
                }
            }
            Button(l10n.s.uninstallerCancel, role: .cancel) {
                dismissConfirmation()
            }
        } message: {
            if let pendingAction {
                Text(pendingAction.explanation)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Label(l10n.s.homebrewName, systemImage: "shippingbox")
                .font(.system(size: 12, weight: .semibold))
            Spacer()
            Button(action: onClose) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.plain)
            .help(l10n.s.uninstallerCancel)
        }
    }

    private var missingState: some View {
        VStack(spacing: 10) {
            Image(systemName: "shippingbox")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(.secondary)
            Text(l10n.s.homebrewMissingTitle)
                .font(.system(size: 13, weight: .semibold))
            Text(l10n.s.homebrewMissingBody)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                homebrew.openHomebrewInstaller()
            } label: {
                Label(l10n.s.homebrewInstallHomebrew, systemImage: "terminal")
                    .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            Text(homebrew.didOpenInstaller ? l10n.s.homebrewInstallHomebrewOpened : l10n.s.homebrewInstallHomebrewCaption)
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if let error = homebrew.errorMessage, !error.isEmpty {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.orange)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button {
                homebrew.refreshInstalled()
            } label: {
                Label(l10n.s.homebrewRefresh, systemImage: "arrow.clockwise")
                    .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .frame(maxWidth: .infinity)
        .panelCard()
    }

    private var modePicker: some View {
        Picker("", selection: $mode) {
            Text(l10n.s.homebrewSearchButton).tag(PanelHomebrewMode.search)
            Text("\(l10n.s.homebrewInstalled) \(homebrew.installed.count)").tag(PanelHomebrewMode.installed)
        }
        .labelsHidden()
        .pickerStyle(.segmented)
    }

    @ViewBuilder
    private var shellSetupCard: some View {
        if !homebrew.isShellConfigured {
            VStack(alignment: .leading, spacing: 7) {
                Label(l10n.s.homebrewShellSetupTitle, systemImage: "terminal")
                    .font(.system(size: 10.5, weight: .semibold))
                Text(homebrew.didOpenShellConfig ? l10n.s.homebrewShellSetupOpened : l10n.s.homebrewShellSetupBody)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 7) {
                    Button {
                        homebrew.openShellConfiguration()
                    } label: {
                        Label(l10n.s.homebrewShellSetupButton, systemImage: "wrench.and.screwdriver")
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    Button {
                        homebrew.refreshShellConfigurationStatus()
                    } label: {
                        Label(l10n.s.homebrewRefresh, systemImage: "arrow.clockwise")
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .panelCard()
        }
    }

    private var searchControls: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                PanelHomebrewSearchField(text: $query,
                                         placeholder: l10n.s.homebrewSearchPlaceholder,
                                         onSubmit: search)
                    .frame(height: 24)
                Button {
                    search()
                } label: {
                    Image(systemName: "magnifyingglass")
                        .frame(width: 20, height: 18)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || homebrew.isBusy)
            }
            Picker("", selection: $searchKind) {
                Text(l10n.s.homebrewCasks).tag(HomebrewPackageKind.cask)
                Text(l10n.s.homebrewFormulas).tag(HomebrewPackageKind.formula)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            Text(l10n.s.homebrewKeyboardHint)
                .font(.system(size: 9))
                .foregroundStyle(.tertiary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .panelCard()
    }

    private var installedControls: some View {
        VStack(alignment: .leading, spacing: 7) {
            PanelHomebrewFilterPicker(selection: $filter, strings: l10n.s,
                                      totalCount: homebrew.installed.count,
                                      caskCount: homebrew.installed(.cask).count, formulaCount: homebrew.installed(.formula).count)

            HStack(spacing: 7) {
                Button {
                    homebrew.refreshInstalled()
                } label: {
                    Label(l10n.s.homebrewCheckPackages, systemImage: "arrow.clockwise")
                        .font(.system(size: 10.5, weight: .medium))
                        .lineLimit(1)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help(l10n.s.homebrewCheckPackages)
                .disabled(homebrew.isBusy)
                Button {
                    presentConfirmation(HomebrewPendingAction(action: .updateHomebrew))
                } label: {
                    Label(l10n.s.homebrewUpdateHomebrew, systemImage: "arrow.triangle.2.circlepath")
                        .font(.system(size: 10.5, weight: .medium))
                        .lineLimit(1)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help(l10n.s.homebrewUpdateHomebrew)
                .disabled(homebrew.isBusy)
                Spacer(minLength: 0)
            }
            outdatedSummary
        }
        .panelCard()
    }

    @ViewBuilder
    private var outdatedSummary: some View {
        if homebrew.isLoadingOutdated {
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.mini)
                Text(l10n.s.homebrewUpdates)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
        } else if homebrew.outdatedCount > 0 {
            HStack(spacing: 7) {
                Label("\(l10n.s.homebrewUpdates) \(homebrew.outdatedCount)",
                      systemImage: "arrow.up.circle.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.orange)
                Spacer(minLength: 0)
                Button {
                    presentConfirmation(HomebrewPendingAction(action: .upgradeAll))
                } label: {
                    Label(l10n.s.homebrewUpgradeAll, systemImage: "arrow.up.circle")
                        .font(.system(size: 10.5, weight: .medium))
                        .lineLimit(1)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help(l10n.s.homebrewUpgradeAll)
                .disabled(homebrew.isBusy)
            }
        } else {
            Label("\(l10n.s.homebrewUpdates) 0", systemImage: "checkmark.circle.fill")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
        }
    }

    private func packageList(_ packages: [HomebrewPackage],
                             emptyText: String,
                             isLoading: Bool) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(mode == .search ? l10n.s.homebrewSearchResults : l10n.s.homebrewInstalled)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
                if !isLoading {
                    countBadge(packages.count)
                }
                Spacer()
                if isLoading {
                    ProgressView()
                        .controlSize(.mini)
                }
            }
            if packages.isEmpty {
                Text(isLoading ? l10n.s.homebrewLoading : emptyText)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: 64)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 5) {
                            Color.clear
                                .frame(height: 0)
                                .id(Self.packageListTopID)
                            ForEach(packages) { package in
                                row(package)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .onChange(of: homebrew.operationStatus?.result) { _, result in
                        guard result == .succeeded,
                              homebrew.operationStatus?.action.clearsSelectionOnSuccess == true else { return }
                        proxy.scrollTo(Self.packageListTopID, anchor: .top)
                    }
                }
                .frame(height: 162)
            }
        }
        .panelCard()
    }

    private func countBadge(_ count: Int) -> some View {
        Text("\(count)")
            .font(.system(size: 8.5, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(Capsule().fill(Color.primary.opacity(0.07)))
    }

    private func row(_ package: HomebrewPackage) -> some View {
        HStack(spacing: 8) {
            Button {
                homebrew.select(package)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: package.kind == .formula ? "terminal" : "app")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 15)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(package.displayName)
                            .font(.system(size: 11.5, weight: selected(package) ? .semibold : .regular))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text(package.versionText ?? package.name)
                            .font(.system(size: 9.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .layoutPriority(1)
                    Spacer(minLength: 0)
                    if let popularity = package.popularity {
                        HomebrewBadge(popularity.compactCount, tint: .accentColor, size: 9,
                                      padding: CGSize(width: 5, height: 2))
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
                    .font(.system(size: 10))
                    .foregroundStyle(.green)
            } else {
                Button {
                    presentConfirmation(HomebrewPendingAction(action: .install, package: package))
                } label: {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 22, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(homebrew.isBusy)
                .help(l10n.s.homebrewInstall)
                .accessibilityLabel(l10n.s.homebrewInstall)
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(selected(package) ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.035))
        )
        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .contextMenu {
            packageContextMenu(package)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func updateButton(_ package: HomebrewPackage, update: HomebrewPackageUpdate) -> some View {
        Button {
            presentConfirmation(HomebrewPendingAction(action: .upgrade, package: package))
        } label: {
            Image(systemName: "arrow.up.circle.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.orange)
                .frame(width: 20, height: 18)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(homebrew.isBusy)
        .help("\(l10n.s.homebrewUpgrade): \(update.versionSummary)")
        .accessibilityLabel(l10n.s.homebrewUpgrade)
    }

    @ViewBuilder
    private func packageContextMenu(_ package: HomebrewPackage) -> some View {
        let isBusy = homebrew.isBusy || homebrew.activeStatus(for: package) != nil
        Button {
            homebrew.select(package)
        } label: {
            Label(l10n.s.homebrewDetailsTitle, systemImage: "info.circle")
        }
        if package.update != nil {
            Button {
                presentConfirmation(HomebrewPendingAction(action: .upgrade, package: package))
            } label: {
                Label(l10n.s.homebrewUpgrade, systemImage: "arrow.up.circle")
            }
            .disabled(isBusy)
        }
        if package.isInstalled {
            Button(role: .destructive) {
                presentConfirmation(HomebrewPendingAction(action: .uninstall, package: package))
            } label: {
                Label(l10n.s.homebrewUninstall, systemImage: "trash")
            }
            .disabled(isBusy)
        } else {
            Button {
                presentConfirmation(HomebrewPendingAction(action: .install, package: package))
            } label: {
                Label(l10n.s.homebrewInstall, systemImage: "arrow.down.circle")
            }
            .disabled(isBusy)
        }
    }

    @ViewBuilder
    private var errorBanner: some View {
        if let tap = homebrew.untrustedTap {
            HomebrewTrustCard(tap: tap, compact: true)
        }
        if let error = homebrew.errorMessage, !error.isEmpty {
            Label(error, systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 10))
                .foregroundStyle(.orange)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
                .panelCard()
        }
    }

    @ViewBuilder
    private var detailCard: some View {
        if let package = homebrew.selectedPackage {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text(package.displayName)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(2)
                    HomebrewBadge(statusOf: package, size: 9, padding: CGSize(width: 6, height: 2))
                    Spacer(minLength: 0)
                }
                if let desc = package.desc, !desc.isEmpty {
                    Text(desc)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 8) {
                    Text(package.name)
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 0)
                    if let version = package.versionText {
                        Text(version)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                if let popularity = package.popularity {
                    Label(popularity.explanation, systemImage: "chart.bar.fill")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if let update = package.update {
                    Label(update.versionSummary, systemImage: "arrow.up.circle.fill")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                        .help(updateHelp(update))
                }
                if let homepage = package.homepage, let url = URL(string: homepage) {
                    Link(l10n.s.homebrewHomepage, destination: url)
                        .font(.system(size: 10.5))
                        .lineLimit(1)
                }
                HStack(spacing: 7) {
                    Spacer(minLength: 0)
                    detailActions(for: package)
                }
                .controlSize(.small)
                .disabled(homebrew.isBusy)
            }
            .panelCard()
        } else {
            Text(l10n.s.homebrewNoSelection)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .panelCard()
        }
    }

    @ViewBuilder
    private var operationCard: some View {
        if let output = homebrew.operationOutput {
            HomebrewOperationOutputView(homebrew: homebrew, output: output, compact: true)
                .panelCard()
        }
    }

    @ViewBuilder
    private func detailActions(for package: HomebrewPackage) -> some View {
        if let status = homebrew.activeStatus(for: package) {
            Label(status.action.running, systemImage: "hourglass")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
        } else if package.isInstalled {
            if package.update != nil {
                VStack(alignment: .trailing, spacing: 6) {
                    Button {
                        presentConfirmation(HomebrewPendingAction(action: .upgrade, package: package))
                    } label: {
                        Label(l10n.s.homebrewUpgrade, systemImage: "arrow.up.circle")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    Button(role: .destructive) {
                        presentConfirmation(HomebrewPendingAction(action: .uninstall, package: package))
                    } label: {
                        Label(l10n.s.homebrewUninstall, systemImage: "trash")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .tint(.red)
                }
            } else {
                Button(role: .destructive) {
                    presentConfirmation(HomebrewPendingAction(action: .uninstall, package: package))
                } label: {
                    Label(l10n.s.homebrewUninstall, systemImage: "trash")
                        .font(.system(size: 11, weight: .semibold))
                }
                .tint(.red)
            }
        } else {
            Button {
                presentConfirmation(HomebrewPendingAction(action: .install, package: package))
            } label: {
                Label(l10n.s.homebrewInstall, systemImage: "arrow.down.circle")
                    .font(.system(size: 11, weight: .semibold))
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private func updateHelp(_ update: HomebrewPackageUpdate) -> String {
        "\(l10n.s.homebrewUpdateAvailableBadge): \(update.versionSummary)"
    }

    private var searchEmptyText: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? l10n.s.homebrewNoSelection
            : l10n.s.homebrewSearchEmpty
    }

    private var filteredInstalled: [HomebrewPackage] {
        HomebrewPackageOrdering.updatesFirst(homebrew.installed(filter))
    }

    private func search() {
        resetContextSelection()
        mode = .search
        homebrew.search(query: query, kind: searchKind)
    }

    private func selected(_ package: HomebrewPackage) -> Bool {
        homebrew.selectedPackage?.id == package.id
    }

    private func presentConfirmation(_ action: HomebrewPendingAction) {
        // The dialog would hang from the island as a sheet; there it asks on its own.
        guard !inNotch else {
            DispatchQueue.main.async {
                guard NSAlert.confirmAboveIsland(action.action.question, message: action.explanation,
                                                 action: action.action.title, destructive: action.action == .uninstall,
                                                 cancel: l10n.s.uninstallerCancel) else { return }
                action.run(on: homebrew)
                dismissConfirmation()
            }
            return
        }
        PanelInteractionState.shared.isPresentingPopoverModal = true
        pendingAction = action
    }

    private func dismissConfirmation() {
        pendingAction = nil
        PanelInteractionState.shared.isPresentingPopoverModal = false
    }

    private func resetContextSelection() {
        dismissConfirmation()
        homebrew.clearSelection()
    }
}

private enum PanelHomebrewMode: String, CaseIterable, Identifiable {
    case search
    case installed

    var id: String { rawValue }
}

private struct PanelHomebrewSearchField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let onSubmit: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text, onSubmit: onSubmit)
    }

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.delegate = context.coordinator
        field.target = context.coordinator
        field.action = #selector(Coordinator.submitFromSearchField(_:))
        field.font = .systemFont(ofSize: 11)
        field.controlSize = .small
        field.placeholderString = placeholder
        field.sendsSearchStringImmediately = false
        field.sendsWholeSearchString = true
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        field.placeholderString = placeholder
        field.target = context.coordinator
        field.action = #selector(Coordinator.submitFromSearchField(_:))
        if field.stringValue != text {
            field.stringValue = text
        }
        context.coordinator.onSubmit = onSubmit
        context.coordinator.focusIfNeeded(field)
    }

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        @Binding var text: String
        var onSubmit: () -> Void
        private var didFocus = false

        init(text: Binding<String>, onSubmit: @escaping () -> Void) {
            _text = text
            self.onSubmit = onSubmit
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSSearchField else { return }
            text = field.stringValue
        }

        func control(_ control: NSControl,
                     textView: NSTextView,
                     doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                text = (control as? NSSearchField)?.stringValue ?? text
                submit()
                return true
            }
            return false
        }

        @objc func submitFromSearchField(_ sender: NSSearchField) {
            text = sender.stringValue
            submit()
        }

        private func submit() {
            onSubmit()
        }

        func focusIfNeeded(_ field: NSSearchField) {
            guard !didFocus else { return }
            DispatchQueue.main.async { [weak self, weak field] in
                guard let self, let field, let window = field.window else { return }
                window.makeFirstResponder(field)
                self.didFocus = true
            }
        }
    }
}
