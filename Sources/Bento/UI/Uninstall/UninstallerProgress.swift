// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import SwiftUI

/// Where the uninstaller is shown. All three draw the same steps; only their
/// sizes and the frame around them differ.
enum UninstallerPlace {
    case settings, panel, launcher

    fileprivate func pick<Value>(_ settings: Value, _ panel: Value, _ launcher: Value) -> Value {
        switch self {
        case .settings: return settings
        case .panel: return panel
        case .launcher: return launcher
        }
    }

    fileprivate func pick<Value>(_ settings: Value, compact: Value) -> Value { pick(settings, compact, compact) }
}

/// Everything after an app was chosen: the search for its files, the checklist
/// with sizes, the removal (Homebrew's own output included) and what came of it.
struct UninstallerProgress: View {
    let place: UninstallerPlace
    /// Leaves the checklist, or stops the search, without removing anything.
    let onCancel: () -> Void
    let onRemove: () -> Void
    /// From the finished state on to the next app.
    let onAnother: () -> Void

    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var uninstaller = AppUninstaller.shared
    @ObservedObject private var homebrew = HomebrewManager.shared

    var body: some View {
        switch uninstaller.phase {
        case .empty: EmptyView()
        case .scanning: busy(l10n.s.uninstallerScanning)
        case .results: results
        case .removing: busy(l10n.s.uninstallerRemoving)
        case let .done(freed, failed): done(freed: freed, failed: failed)
        }
    }

    // MARK: - Working

    private func busy(_ message: String) -> some View {
        VStack(spacing: place.pick(14, compact: 10)) {
            ProgressView().controlSize(place.pick(.large, compact: .small))
            Text(message)
                .font(place.pick(.body, compact: .system(size: 11)))
                .foregroundStyle(.secondary)
            if let target = uninstaller.target {
                HStack(spacing: 7) {
                    Image(nsImage: target.icon).resizable().frame(width: 18, height: 18)
                    Text(target.name)
                        .font(place.pick(.callout, compact: .system(size: 11.5, weight: .medium)))
                        .lineLimit(1)
                }
            }
            // The launcher's own Esc and back button leave the search.
            if uninstaller.phase == .scanning, place != .launcher {
                Button(l10n.s.uninstallerCancel, action: onCancel)
                    .controlSize(place.pick(.large, compact: .small))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: place.pick(.infinity, compact: nil))
        .frame(height: place.pick(nil, 118, nil))
        .padding(.vertical, place.pick(0, 0, 22))
    }

    // MARK: - Checklist

    private var results: some View {
        VStack(alignment: .leading, spacing: place.pick(0, 10, 8)) {
            header.padding(margins)
            if place != .launcher { Divider() }
            checklist
            Divider().padding(.horizontal, place.pick(0, 0, 17))
            homebrewStatus
            footer.padding(margins)
        }
        .padding(.vertical, place.pick(0, 0, 12))
    }

    private var margins: EdgeInsets {
        place.pick(EdgeInsets(top: 16, leading: 16, bottom: 16, trailing: 16), EdgeInsets(),
                   EdgeInsets(top: 0, leading: 17, bottom: 0, trailing: 17))
    }

    private var header: some View {
        HStack(spacing: place.pick(12, compact: 9)) {
            if let target = uninstaller.target {
                let side: CGFloat = place.pick(44, 28, 26)
                Image(nsImage: target.icon).resizable().frame(width: side, height: side)
                VStack(alignment: .leading, spacing: place.pick(2, compact: 1)) {
                    Text(target.name)
                        .font(.system(size: place.pick(16, compact: 12.5), weight: .semibold))
                        .lineLimit(1)
                    Text(target.bundleID ?? target.url.path)
                        .font(place.pick(.caption, compact: .system(size: 9.5)))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: place.pick(2, compact: 1)) {
                Text(uninstaller.totalSize.fileSize)
                    .font(.system(size: place.pick(15, compact: 12), weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Text(l10n.s.uninstallerFoundTitle)
                    .font(place.pick(.caption2, compact: .system(size: 9)))
                    .foregroundStyle(.secondary)
            }
            if place != .launcher {
                Button(action: onCancel) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: place.pick(16, compact: 14)))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .disabled(uninstaller.isRemovingWithHomebrew)
            }
        }
    }

    private var groups: [(category: AppUninstaller.Category, items: [AppUninstaller.Leftover])] {
        AppUninstaller.Category.allCases.compactMap { category in
            let items = uninstaller.items.filter { $0.category == category }
            return items.isEmpty ? nil : (category, items)
        }
    }

    @ViewBuilder
    private var checklist: some View {
        switch place {
        case .settings:
            List {
                ForEach(groups, id: \.category) { group in
                    Section(group.category.title(l10n.s)) { ForEach(group.items, content: row) }
                }
            }
            .listStyle(.inset)
        case .panel:
            VStack(alignment: .leading, spacing: 8) { compactGroups }
        case .launcher:
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) { compactGroups }
                    .padding(.horizontal, 17)
            }
            .frame(maxHeight: CommandBarView.listCeiling - 90)
        }
    }

    private var compactGroups: some View {
        ForEach(groups, id: \.category) { group in
            VStack(alignment: .leading, spacing: 4) {
                Text(group.category.title(l10n.s).uppercased())
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.tertiary)
                ForEach(group.items, content: row)
            }
        }
    }

    private func row(_ item: AppUninstaller.Leftover) -> some View {
        let folder = item.url.enclosingFolderFromHome
        let side: CGFloat = place.pick(22, 17, 16)
        return HStack(spacing: place.pick(10, compact: 7)) {
            checkbox(item).accessibilityLabel("\(item.name), \(folder)")
            Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path))
                .resizable()
                .frame(width: side, height: side)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name)
                    .font(.system(size: place.pick(12.5, compact: 11)))
                    .lineLimit(1)
                    .truncationMode(.middle)
                HStack(spacing: 5) {
                    if item.confidence == .related {
                        optionalMark
                    }
                    Text(folder)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
                .font(.system(size: place.pick(10.5, compact: 9.5)))
            }
            Spacer(minLength: 0)
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([item.url])
            } label: {
                Image(systemName: "folder")
            }
            .buttonStyle(.plain)
            .help(l10n.s.cleanerRevealInFinder)
            .accessibilityLabel(l10n.s.cleanerRevealInFinder)
            Text(item.size.fileSize)
                .font(.system(size: place.pick(11.5, compact: 10)))
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .frame(minHeight: place.pick(nil, 24, 22))
        .padding(.vertical, place.pick(2, compact: 0))
    }

    /// The file may belong to another app too. The panel is too narrow to spell that out.
    @ViewBuilder
    private var optionalMark: some View {
        let label = Label(l10n.s.cleanerOptionalSection, systemImage: "questionmark.circle").foregroundStyle(.orange)
        if place == .panel {
            label.labelStyle(.iconOnly).help(l10n.s.cleanerOptionalSection)
        } else {
            label
        }
    }

    private func checkbox(_ item: AppUninstaller.Leftover) -> some View {
        let isIncluded = Binding(
            get: { uninstaller.items.first { $0.id == item.id }?.include ?? false },
            set: { uninstaller.setInclude($0, for: item.id) }
        )
        let toggle = Toggle(item.name, isOn: isIncluded).labelsHidden().toggleStyle(.checkbox)
        return Group {
            if place == .launcher {
                // The launcher is used from the keyboard: Tab reaches each box.
                toggle
                    .focusable(interactions: .edit)
                    .onKeyPress(.space) {
                        isIncluded.wrappedValue.toggle()
                        return .handled
                    }
            } else {
                toggle
            }
        }
        .disabled(uninstaller.isRemoving)
    }

    // MARK: - Homebrew

    /// An app Homebrew installed is removed by Homebrew, with its live output here.
    @ViewBuilder
    private var homebrewStatus: some View {
        if uninstaller.homebrewCheckFailed || uninstaller.selectedHomebrewPackage != nil {
            VStack(alignment: .leading, spacing: place.pick(12, 10, 8)) {
                if uninstaller.homebrewCheckFailed {
                    UninstallerHomebrewFailureNote(onRetry: uninstaller.retryHomebrewCheck)
                } else if let package = uninstaller.selectedHomebrewPackage {
                    homebrewRemoval(of: package)
                }
            }
            .padding(.horizontal, place.pick(16, 0, 17))
            .padding(.vertical, place.pick(12, compact: 0))
            Divider().padding(.horizontal, place.pick(0, 0, 17))
        }
    }

    @ViewBuilder
    private func homebrewRemoval(of package: HomebrewPackage) -> some View {
        let font: Font = place.pick(.caption, compact: .system(size: 9.5))
        if let status = homebrew.operationStatus, status.action == .uninstall, status.package?.id == package.id {
            HomebrewOperationOutputView(homebrew: homebrew, output: .status(status), compact: place != .settings)
            if let tap = homebrew.untrustedTap {
                HomebrewTrustCard(tap: tap, compact: place != .settings)
            }
            if let error = homebrew.errorMessage, !error.isEmpty {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(font)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            Label(String(format: l10n.s.uninstallerHomebrewPackageFormat, package.displayName),
                  systemImage: "shippingbox")
                .font(font)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Choosing and removing

    @ViewBuilder
    private var footer: some View {
        switch place {
        case .settings:
            HStack(spacing: 12) {
                selectAll
                selection
                Spacer()
                buttons
            }
        case .panel:
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    selectAll
                    selectedCount
                    Spacer()
                    selectedSize.monospacedDigit()
                }
                HStack {
                    cancelButton
                    Spacer()
                    removeButton
                }
            }
        case .launcher:
            HStack {
                selection
                Spacer()
                buttons
            }
        }
    }

    private var selectAll: some View {
        MixedStateCheckbox(
            title: l10n.s.uninstallerSelectAll,
            isOn: uninstaller.bulkSelection == .all,
            isMixed: uninstaller.bulkSelection == .some,
            isEnabled: !uninstaller.isRemoving && !uninstaller.items.isEmpty,
            fontSize: place.pick(12, compact: 11)
        ) {
            uninstaller.setAllIncluded(uninstaller.bulkSelection.nextInclude)
        }
    }

    private var selectedCount: some View {
        Text(String(format: l10n.s.uninstallerSelectedFormat,
                    uninstaller.items.filter(\.include).count, uninstaller.items.count))
            .font(.system(size: place.pick(12, compact: 11), weight: .medium))
    }

    private var selectedSize: some View {
        Text(uninstaller.selectedSize.fileSize)
            .font(place.pick(.caption, .system(size: 10), .system(size: 9.5)))
            .foregroundStyle(.secondary)
    }

    private var selection: some View {
        VStack(alignment: .leading, spacing: 1) {
            selectedCount
            selectedSize
        }
    }

    @ViewBuilder
    private var buttons: some View {
        cancelButton
        removeButton
    }

    private var cancelButton: some View {
        Button(l10n.s.uninstallerCancel, action: onCancel)
            .controlSize(place.pick(.regular, compact: .small))
            .disabled(place != .launcher && uninstaller.isRemovingWithHomebrew)
    }

    private var removeButton: some View {
        let title = uninstaller.selectedHomebrewPackage == nil ? l10n.s.uninstallerRemove : l10n.s.homebrewUninstall
        return Button(action: onRemove) {
            if place == .settings {
                Text(title)
            } else {
                Label(title, systemImage: "trash")
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
            }
        }
        .buttonStyle(.borderedProminent)
        .controlSize(place.pick(.regular, compact: .small))
        .tint(.red)
        .disabled(!uninstaller.canRemoveSelected
                  || (uninstaller.selectedHomebrewPackage != nil && homebrew.isBusy))
    }

    // MARK: - Finished

    private func done(freed: Int64, failed: [AppUninstaller.Leftover]) -> some View {
        VStack(spacing: place.pick(16, compact: 10)) {
            Image(systemName: UninstallerSupport.doneSymbol(hasLeftovers: !failed.isEmpty))
                .font(.system(size: place.pick(54, 32, 28)))
                .foregroundStyle(failed.isEmpty ? .green : .orange)
            Text(l10n.s.uninstallerDoneTitle)
                .font(.system(size: place.pick(20, 14, 13), weight: .bold))
            Text(String(format: l10n.s.uninstallerFreedFormat, freed.fileSize))
                .font(.system(size: place.pick(13, compact: 11)))
                .foregroundStyle(.secondary)
            if !failed.isEmpty {
                UninstallFailureNote(items: failed, compact: place != .settings)
                    .frame(maxWidth: place.pick(360, compact: .infinity))
                    .padding(.horizontal, place.pick(0, 0, 17))
            }
            Button(l10n.s.uninstallerAnother, action: onAnother)
                .buttonStyle(.borderedProminent)
                .controlSize(place.pick(.large, compact: .small))
                .padding(.top, place.pick(6, compact: 0))
        }
        .padding(place.pick(28, compact: 0))
        .frame(maxWidth: .infinity, maxHeight: place.pick(.infinity, compact: nil))
        .padding(.vertical, place.pick(0, 0, 22))
    }
}

/// Where an app is dropped to be looked through.
struct UninstallerDropZone: View {
    let place: UninstallerPlace
    let isTargeted: Bool

    @ObservedObject private var l10n = L10n.shared

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: place.pick(18, compact: 12), style: .continuous)
        shape
            .strokeBorder(style: StrokeStyle(lineWidth: place.pick(2, compact: 1.5),
                                             dash: place.pick([9, 7], compact: [6, 5])))
            .foregroundStyle(isTargeted ? Color.accentColor : Color.secondary.opacity(0.35))
            .background(shape.fill(isTargeted ? Color.accentColor.opacity(place.pick(0.06, compact: 0.08))
                                   : place.pick(Color.clear, compact: Color.primary.opacity(0.025))))
            .frame(width: place.pick(360, compact: nil), height: place.pick(200, compact: 108))
            .overlay(
                VStack(spacing: place.pick(12, compact: 6)) {
                    Image(systemName: place.pick("trash.square", compact: "arrow.down.app"))
                        .font(.system(size: place.pick(44, compact: 28), weight: .light))
                        .foregroundStyle(isTargeted ? Color.accentColor : .secondary)
                    Text(l10n.s.uninstallerDropTitle)
                        .font(.system(size: place.pick(16, compact: 12), weight: .semibold))
                    Text(l10n.s.uninstallerDropSubtitle)
                        .font(.system(size: place.pick(12, compact: 10)))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, 12)
            )
            .animation(.easeOut(duration: 0.15), value: isTargeted)
    }
}

extension View {
    /// Homebrew removes an app its own way, so that is asked about first.
    func uninstallerHomebrewAlert(_ pending: Binding<AppUninstaller.HomebrewRemovalConfirmation?>) -> some View {
        let strings = L10n.shared.s
        return alert(strings.homebrewConfirmUninstallTitle,
                     isPresented: Binding(get: { pending.wrappedValue != nil },
                                          set: { if !$0 { pending.wrappedValue = nil } }),
                     presenting: pending.wrappedValue) { confirmation in
            Button(strings.uninstallerCancel, role: .cancel) { pending.wrappedValue = nil }
            Button(strings.homebrewUninstall, role: .destructive) {
                pending.wrappedValue = nil
                AppUninstaller.shared.removeSelectedWithHomebrew(confirmation: confirmation)
            }
        } message: { confirmation in
            Text(String(format: strings.homebrewConfirmUninstallBodyFormat, confirmation.package.displayName))
        }
    }
}

private extension AppUninstaller.Category {
    func title(_ strings: Strings) -> String {
        switch self {
        case .app: return strings.uninstallerCatApp
        case .support: return strings.uninstallerCatSupport
        case .caches: return strings.uninstallerCatCaches
        case .preferences: return strings.uninstallerCatPreferences
        case .containers: return strings.uninstallerCatContainers
        case .logs: return strings.uninstallerCatLogs
        case .state: return strings.uninstallerCatState
        case .other: return strings.uninstallerCatOther
        }
    }
}
