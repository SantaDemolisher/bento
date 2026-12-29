// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The app update list for Settings and (`compact`) the menu bar panel.
struct AppUpdatesListView: View {
    @ObservedObject private var updates = AppUpdatesService.shared
    @ObservedObject private var homebrew = HomebrewManager.shared
    @Environment(\.notchPresentation) private var inNotch
    @AppStorage(DefaultsKey.appUpdatesIncludeOnlineCatalog)
    private var includeOnlineCatalog = true
    @AppStorage(DefaultsKey.appUpdatesIncludeAppStore)
    private var includeAppStore = true
    var compact = false

    private var text: AppUpdateStrings { FeatureStrings.appUpdates }
    /// The row menu holds both rule actions, so it is named for neither.
    private var moreOptions: String { FeatureStrings.mouseClickDebounce.moreOptions }
    private var isBusy: Bool { updates.isChecking || homebrew.operation != nil }
    private var storeCoverageIncomplete: Bool {
        includeAppStore && !updates.appStoreAvailable
    }
    private var coverageIncomplete: Bool {
        updates.hasCheckedThisSession
            && !updates.isChecking
            && (storeCoverageIncomplete || (includeOnlineCatalog && !updates.onlineCatalogAvailable))
    }
    private var versionsUncompared: Bool {
        updates.hasCheckedThisSession
            && !updates.isChecking
            && includeOnlineCatalog && !updates.uncomparableAppNames.isEmpty
    }
    /// An app named as not compared is not known to be current either.
    private var coveragePartial: Bool { coverageIncomplete || versionsUncompared || updates.lastError != nil }

    private var operationLog: HomebrewOperationOutputView? {
        guard let output = homebrew.operationOutput else { return nil }
        return HomebrewOperationOutputView(homebrew: homebrew, output: output, compact: compact)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 8 : 12) {
            summaryRow
            if updates.items.isEmpty {
                emptyState
            } else {
                if updates.selectableCount > 0 { selectionBar }
                list
                if updates.selectableCount > 0 { updateButton }
            }
            rulesSection
            if coverageIncomplete {
                incompleteCheck
            }
            if versionsUncompared {
                uncomparableVersions
            }
            if let operationLog {
                operationLog
                    .padding(compact ? 0 : 4)
            }
            if let error = updates.lastError, !error.isEmpty {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: compact ? 10 : 11))
                    .foregroundStyle(.orange)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Header

    private var summaryRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            // Both hosts already show the title.
            Text(lastCheckLine)
                .font(.system(size: compact ? 10.5 : 12))
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Button {
                updates.check()
            } label: {
                if updates.isChecking {
                    HStack(spacing: 5) {
                        ProgressView().controlSize(.mini)
                        Text(text.checking)
                    }
                    .font(.system(size: compact ? 10.5 : 12, weight: .medium))
                } else {
                    Label(text.checkNow, systemImage: "arrow.clockwise")
                        .font(.system(size: compact ? 10.5 : 12, weight: .medium))
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(isBusy)
        }
    }

    private var lastCheckLine: String {
        guard let last = updates.lastCheck else { return "Not checked yet" }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        // Named style reads "now", not "in 0 seconds".
        formatter.dateTimeStyle = .named
        return String(format: text.lastCheckFormat,
                      formatter.localizedString(for: last, relativeTo: Date()))
    }

    // MARK: - States

    @ViewBuilder
    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 6) {
            if updates.hasCheckedThisSession, !updates.isChecking {
                Label(coveragePartial ? text.partialUpToDate
                      : (updates.rules.isEmpty ? text.upToDate : "No updates outside your rules"),
                      systemImage: coveragePartial || !updates.rules.isEmpty
                          ? "info.circle" : "checkmark.circle.fill")
                    .font(.system(size: compact ? 11 : 12, weight: .medium))
                    .foregroundStyle(coveragePartial || !updates.rules.isEmpty
                                     ? Color.secondary : Color.green)
            }
            Text(text.coverageNote)
                .font(.system(size: compact ? 9.5 : 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if updates.hasCheckedThisSession, !updates.packageManagerAvailable {
                Text("Homebrew is not installed, so apps cannot be updated from here yet.")
                    .font(.system(size: compact ? 9.5 : 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var incompleteCheck: some View {
        VStack(alignment: .leading, spacing: 3) {
            Label(text.incompleteCheck, systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: compact ? 10.5 : 11.5, weight: .medium))
                .foregroundStyle(.orange)
            if !updates.uncheckedAppNames.isEmpty {
                Text(updates.uncheckedAppNames.joined(separator: ", "))
                    .font(.system(size: compact ? 9.5 : 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(compact ? 3 : nil)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(updates.uncheckedAppNames.joined(separator: ", "))
            }
            Text("The online check could not be completed. Other results are still shown.")
                .font(.system(size: compact ? 9.5 : 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if storeCoverageIncomplete {
                Button("Open the App Store") { updates.openAppStoreUpdates() }
                    .buttonStyle(.link)
                    .font(.system(size: compact ? 10 : 11))
            }
        }
    }

    /// Not a warning: the catalog answered but cannot be compared.
    private var uncomparableVersions: some View {
        VStack(alignment: .leading, spacing: 3) {
            Label(text.uncomparableVersions, systemImage: "info.circle")
                .font(.system(size: compact ? 10.5 : 11.5, weight: .medium))
                .foregroundStyle(.secondary)
            Text(updates.uncomparableAppNames.joined(separator: ", "))
                .font(.system(size: compact ? 9.5 : 11))
                .foregroundStyle(.secondary)
                .lineLimit(compact ? 3 : nil)
                .fixedSize(horizontal: false, vertical: true)
                .help(updates.uncomparableAppNames.joined(separator: ", "))
            Text(text.uncomparableVersionsNote)
                .font(.system(size: compact ? 9.5 : 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Rules

    private var rulesSection: some View {
        DisclosureGroup("Update exceptions") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 8) {
                    Text(text.rulesHint)
                        .font(.system(size: compact ? 9.5 : 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button(action: chooseExceptionApp) {
                        Image(systemName: "plus")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(isBusy)
                    .help(text.addException)
                    .accessibilityLabel(text.addException)
                }
                if updates.rules.isEmpty {
                    EmptyView()
                } else if compact {
                    ScrollView { ruleRows }
                        .frame(height: CGFloat(min(updates.rules.count, 3)) * 54)
                } else {
                    ruleRows
                }
            }
            .padding(.top, 4)
        }
        .font(.system(size: compact ? 10.5 : 12))
    }

    private func chooseExceptionApp() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.message = text.addException
        // The island floats above modal panels, so open the picker above it.
        guard !inNotch else {
            DispatchQueue.main.async {
                guard panel.runAboveIsland() == .OK, let url = panel.url else { return }
                updates.addExclusion(appAt: url)
            }
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        updates.addExclusion(appAt: url)
    }

    private var ruleRows: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(updates.rules) { rule in
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(rule.name).fontWeight(.medium).lineLimit(1)
                        Text(rule.version.map { String(format: text.skippedVersionFormat, $0) }
                             ?? "Not checked until this rule is removed")
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .help(rule.bundleID)
                    Spacer(minLength: 0)
                    Button(text.removeRule) { updates.removeRule(rule) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(isBusy)
                        .accessibilityLabel("\(text.removeRule): \(rule.name)")
                }
                .frame(height: compact ? 48 : nil)
            }
        }
    }

    // MARK: - Selection

    private var selectionBar: some View {
        HStack(spacing: 8) {
            Button(text.selectAll) { updates.selectAll() }
                .disabled(updates.selectedCount == updates.selectableCount)
            Button(text.clearSelection) { updates.selectNone() }
                .disabled(updates.selectedCount == 0)
            Spacer(minLength: 0)
        }
        .buttonStyle(.link)
        .font(.system(size: compact ? 10 : 11))
    }

    @ViewBuilder
    private var list: some View {
        let rows = LazyVStack(alignment: .leading, spacing: Self.compactRowSpacing) {
            ForEach(updates.items) { item in
                row(item)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)

        if compact {
            // Whole rows only.
            ScrollView { rows }
                .frame(height: Self.compactHeight(rowCount: updates.items.count))
        } else {
            rows
        }
    }

    private static let compactRowHeight: CGFloat = 40
    private static let compactRowSpacing: CGFloat = 5
    private static let compactVisibleRows = 4

    static func compactHeight(rowCount: Int) -> CGFloat {
        let visible = min(max(rowCount, 1), compactVisibleRows)
        return CGFloat(visible) * compactRowHeight
            + CGFloat(visible - 1) * compactRowSpacing
    }

    private func row(_ item: AppUpdatesSupport.Item) -> some View {
        HStack(spacing: 9) {
            if item.isSelectable {
                Toggle(isOn: Binding(get: { updates.selection.contains(item.id) },
                                     set: { _ in updates.toggle(item) })) {
                    EmptyView()
                }
                .labelsHidden()
                .toggleStyle(.checkbox)
                .accessibilityLabel(item.name)
            } else {
                Color.clear
                    .frame(width: 14, height: 14)
                    .accessibilityHidden(true)
            }

            Image(nsImage: icon(for: item))
                .resizable()
                .frame(width: compact ? 22 : 26, height: compact ? 22 : 26)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(item.name)
                        .font(.system(size: compact ? 11.5 : 12.5, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(sourceBadge(for: item))
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.accentColor.opacity(0.12)))
                }
                Text(item.versionSummary)
                    .font(.system(size: compact ? 9.5 : 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)

            Button {
                updates.update(item)
            } label: {
                Text(actionTitle(for: item))
                    .font(.system(size: compact ? 10 : 11, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(isBusy)
            .help(actionHint(for: item))

            // A visible menu in Settings; the narrow panel row keeps the context menu.
            if !compact, item.bundleID != nil {
                Menu {
                    ruleActions(for: item)
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                // A borderless popup ignores foreground style; tint greys it.
                .tint(.secondary)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(moreOptions)
                .accessibilityLabel("\(moreOptions): \(item.name)")
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .frame(height: compact ? Self.compactRowHeight : nil)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.035))
        )
        .contextMenu { ruleActions(for: item) }
    }

    @ViewBuilder
    private func ruleActions(for item: AppUpdatesSupport.Item) -> some View {
        if item.bundleID != nil {
            Button(String(format: text.skipVersionFormat, item.latestVersion)) {
                updates.skipVersion(item)
            }
            .disabled(isBusy)
            Button(text.excludeApp) { updates.excludeApp(item) }
                .disabled(isBusy)
        }
    }

    private func icon(for item: AppUpdatesSupport.Item) -> NSImage {
        guard let path = item.bundlePath, FileManager.default.fileExists(atPath: path) else {
            return NSWorkspace.shared.icon(for: .applicationBundle)
        }
        return NSWorkspace.shared.icon(forFile: path)
    }

    private func sourceBadge(for item: AppUpdatesSupport.Item) -> String {
        switch item.source {
        case .packageManager: return "Homebrew"
        case .appStore: return text.appStoreBadge
        case .onlineCatalog: return "Online"
        }
    }

    private func actionTitle(for item: AppUpdatesSupport.Item) -> String {
        switch item.source {
        case .packageManager: return text.updateOne
        case .appStore: return text.appStoreBadge
        case .onlineCatalog: return text.openApp
        }
    }

    private func actionHint(for item: AppUpdatesSupport.Item) -> String {
        switch item.source {
        case .packageManager: return text.updateOne
        case .appStore: return "Opens the App Store, where this update is installed"
        case .onlineCatalog: return "Opens the app so its own updater can finish"
        }
    }

    // MARK: - Primary action

    @ViewBuilder
    private var updateButton: some View {
        HStack(spacing: 8) {
            Button {
                updates.updateSelected()
            } label: {
                Text(String(format: text.updateSelectedFormat, updates.selectedCount))
                    .font(.system(size: compact ? 11 : 12, weight: .semibold))
                    .frame(maxWidth: compact ? .infinity : nil)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(compact ? .small : .regular)
            .disabled(updates.selectedCount == 0 || isBusy)
            if !compact {
                Spacer(minLength: 0)
            }
        }
    }
}
