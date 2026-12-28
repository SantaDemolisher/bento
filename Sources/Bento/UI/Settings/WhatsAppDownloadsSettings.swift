// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import SwiftUI

struct WhatsAppDownloadsSettings: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var manager = WhatsAppDownloadManager.shared
    @ObservedObject private var scheduler = WhatsAppDownloadScheduler.shared
    @ObservedObject private var organizer = WhatsAppDownloadOrganizer.shared
    @ObservedObject private var permissions = Permissions.shared

    @AppStorage(DefaultsKey.whatsAppDownloadsEnabled) private var enabled = false
    @AppStorage(DefaultsKey.whatsAppDownloadsAutomaticEnabled) private var automatic = false
    @AppStorage(DefaultsKey.whatsAppDownloadsCategories) private var categoriesRaw = "image,video,audio"
    @AppStorage(DefaultsKey.whatsAppDownloadsRetentionDays) private var retentionDays = 7
    @AppStorage(DefaultsKey.whatsAppDownloadsNotify) private var notify = true
    @AppStorage(DefaultsKey.whatsAppDownloadsLastCleanup) private var lastCleanup = 0.0
    @AppStorage(DefaultsKey.whatsAppDownloadsLastCleanupCount) private var lastCount = 0
    @AppStorage(DefaultsKey.whatsAppDownloadsLastCleanupBytes) private var lastBytes = 0
    @AppStorage(DefaultsKey.whatsAppDownloadsLastCleanupFailed) private var lastFailed = 0
    @AppStorage(DefaultsKey.whatsAppOrganizerEnabled) private var organizerEnabled = false
    @AppStorage(DefaultsKey.whatsAppOrganizerDestinationPath) private var organizerDestination = ""
    @AppStorage(DefaultsKey.whatsAppOrganizerDelayMinutes) private var organizerDelay = 5
    @AppStorage(DefaultsKey.whatsAppOrganizerCategories) private var organizerCategoriesRaw = "image,video,audio,document,archive,other"
    @AppStorage(DefaultsKey.whatsAppOrganizerLayout) private var organizerLayout = "flat"
    @AppStorage(DefaultsKey.whatsAppOrganizerDuplicateAction) private var duplicateAction = "trashNew"
    @AppStorage(DefaultsKey.whatsAppOrganizerLastRun) private var organizerLastRun = 0.0
    @AppStorage(DefaultsKey.whatsAppOrganizerLastMoved) private var organizerLastMoved = 0
    @AppStorage(DefaultsKey.whatsAppOrganizerLastDuplicates) private var organizerLastDuplicates = 0
    @AppStorage(DefaultsKey.whatsAppOrganizerLastFailed) private var organizerLastFailed = 0

    @State private var waitingToEnable = false
    @State private var showingExistingChoice = false
    @State private var showingInvalidDestination = false
    @State private var showingOrganizerFileTypes = false

    private var text: WhatsAppDownloadStrings {
        FeatureStrings.whatsAppDownloads(l10n.language)
    }

    private var organizerText: WhatsAppOrganizerStrings {
        WhatsAppOrganizerStrings.localized(l10n.language)
    }

    var body: some View {
        Form {
            introductionSection
            automationSection
            typesSection
            organizerSection
            manualSection
            activitySection
            privacySection
        }
        .formStyle(.grouped)
        .onAppear {
            manager.setReviewVisible(true)
            retentionDays = WhatsAppDownloadSupport.sanitizedRetentionDays(retentionDays)
            organizerDelay = WhatsAppDownloadSupport.sanitizedOrganizerDelayMinutes(organizerDelay)
            if manager.phase == .idle { manager.scan() }
        }
        .onDisappear { manager.setReviewVisible(false) }
        .onChange(of: manager.phase) { _, phase in
            if phase == .results || phase == .failed {
                if automatic { scheduler.syncWithPreferences() }
                if organizerEnabled { organizer.syncWithPreferences() }
            }
            guard waitingToEnable else { return }
            switch phase {
            case .results:
                waitingToEnable = false
                showingExistingChoice = manager.eligibleCount > 0
                if !showingExistingChoice { enableAutomation(includeExisting: false) }
            case .failed:
                waitingToEnable = false
            default:
                break
            }
        }
        .alert(text.firstTitle, isPresented: $showingExistingChoice) {
            Button(text.futureOnly) { enableAutomation(includeExisting: false) }
            Button(text.includeExisting) { enableAutomation(includeExisting: true) }
            Button(FeatureStrings.hub(l10n.language).presetConfirmCancel, role: .cancel) {}
        } message: {
            Text(String(format: text.firstMessageFormat, manager.eligibleCount))
        }
        .alert(organizerText.invalidDestination, isPresented: $showingInvalidDestination) {
            Button("OK", role: .cancel) {}
        }
    }

    private var introductionSection: some View {
        Section {
            Toggle(text.title, isOn: $enabled)
            Text(organizerEnabled ? organizerText.privacyNote : text.intro)
                .font(.callout)
            HStack(spacing: 8) {
                Image(systemName: "folder")
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Caption(text.folder)
                    Text(manager.downloadsURL?.path.replacingOccurrences(
                        of: NSHomeDirectory(), with: "~") ?? "~/Downloads")
                        .font(.system(.caption, design: .monospaced))
                }
                Spacer()
                Button(l10n.s.cleanerRevealInFinder) {
                    if let url = manager.downloadsURL {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }
                }
            }
            accessRow
        }
    }

    @ViewBuilder
    private var accessRow: some View {
        switch manager.accessStatus {
        case .available:
            Label(text.accessReady, systemImage: "checkmark.circle.fill").captionStyle(.green)
        case .denied:
            HStack(alignment: .firstTextBaseline) {
                Label(text.accessDenied, systemImage: "exclamationmark.triangle.fill").captionStyle(.orange)
                Spacer()
                Button(FeatureStrings.hub(l10n.language).openSystemSettings) {
                    permissions.openFilesAndFoldersSettings()
                }
                .controlSize(.small)
            }
        case .unknown:
            EmptyView()
        }
    }

    private var automationSection: some View {
        Section {
            Toggle(text.automatic, isOn: automaticBinding)
            Caption(text.automaticCaption)
            Picker(text.retention, selection: $retentionDays) {
                ForEach(WhatsAppDownloadSupport.allowedRetentionDays, id: \.self) { days in
                    Text(String(format: text.daysFormat, days)).tag(days)
                }
            }
            .onChange(of: retentionDays) { _, value in
                retentionDays = WhatsAppDownloadSupport.sanitizedRetentionDays(value)
                refreshResultsIfVisible()
            }
            Caption(text.retentionCaption)
            Toggle(l10n.s.cleanerScheduleNotifyToggle, isOn: $notify)
                .onChange(of: notify) { _, enabled in
                    if enabled { Notifier.requestPermission() }
                }
            if notify, permissions.notifications == .denied {
                HStack {
                    Caption(l10n.s.cleanerNotifDenied, .orange)
                    Spacer()
                    Button(l10n.s.cleanerNotifOpenSettings) {
                        permissions.openNotificationSettings()
                    }
                    .controlSize(.small)
                }
            }
        }
    }

    private var automaticBinding: Binding<Bool> {
        Binding(
            get: { automatic },
            set: { enabled in
                if enabled {
                    waitingToEnable = true
                    manager.scan()
                } else {
                    automatic = false
                    WhatsAppDownloadScheduler.shared.syncWithPreferences()
                }
            }
        )
    }

    private var typesSection: some View {
        Section(text.fileTypes) {
            CategoryToggles(text: text, stored: $categoriesRaw, changed: refreshResultsIfVisible)
        }
    }

    private var organizerSection: some View {
        Section {
            HStack(spacing: 8) {
                Text(organizerText.title)
                    .font(.headline)
                Text(organizerText.experimental.uppercased())
                    .font(.system(size: 9, weight: .bold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .foregroundStyle(.orange)
                    .background(Capsule().fill(Color.orange.opacity(0.14)))
            }
            Caption(organizerText.description)
            Toggle(organizerText.enabled, isOn: $organizerEnabled)
                .onChange(of: organizerEnabled) { _, enabled in
                    if enabled {
                        manager.scan()
                        if notify { Notifier.requestPermission() }
                    }
                    organizer.syncWithPreferences()
                }
                .disabled(organizer.isBusy)

            if organizerEnabled {
                Caption(organizerText.enabledCaption, .orange)
                organizerDestinationRow

                ChoicePicker(organizerText.organization, $organizerLayout, [
                    (organizerText.flat, WhatsAppOrganizerLayout.flat.rawValue),
                    (organizerText.byType, WhatsAppOrganizerLayout.category.rawValue),
                    (organizerText.byMonth, WhatsAppOrganizerLayout.month.rawValue),
                ])
                .onChange(of: organizerLayout) { _, _ in organizer.syncWithPreferences() }
                .disabled(organizer.isBusy)

                Picker(organizerText.delay, selection: $organizerDelay) {
                    ForEach(WhatsAppDownloadSupport.allowedOrganizerDelayMinutes, id: \.self) {
                        Text(String(format: organizerText.minutesFormat, $0)).tag($0)
                    }
                }
                .onChange(of: organizerDelay) { _, value in
                    organizerDelay = WhatsAppDownloadSupport.sanitizedOrganizerDelayMinutes(value)
                    organizer.syncWithPreferences()
                }
                .disabled(organizer.isBusy)

                ChoicePicker(organizerText.duplicateAction, $duplicateAction, [
                    (organizerText.trashDuplicate, WhatsAppDuplicateAction.trashNew.rawValue),
                    (organizerText.keepBoth, WhatsAppDuplicateAction.keepBoth.rawValue),
                    (organizerText.replaceExisting, WhatsAppDuplicateAction.replaceExisting.rawValue),
                ])
                .onChange(of: duplicateAction) { _, _ in organizer.syncWithPreferences() }
                .disabled(organizer.isBusy)
                Caption(organizerText.duplicateCaption)

                Group {
                    DisclosureHeaderRow(isExpanded: $showingOrganizerFileTypes) {
                        Text(text.fileTypes)
                        Spacer()
                    }
                    if showingOrganizerFileTypes {
                        CategoryToggles(text: text, stored: $organizerCategoriesRaw,
                                        changed: organizer.syncWithPreferences)
                            .disclosureIndent()
                    }
                }
                .disabled(organizer.isBusy)

                HStack {
                    Button(organizerText.organizeNow) { organizer.runNow() }
                        .buttonStyle(.borderedProminent)
                        .disabled(organizer.isBusy)
                    if organizer.isBusy { ProgressView().controlSize(.small) }
                    Spacer()
                    Button(organizerText.undo) { organizer.undoLastRun() }
                        .disabled(!organizer.canUndo || organizer.isBusy)
                }
                organizerStatus
                Text(organizerText.privacyNote)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var organizerDestinationRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            Caption(organizerText.destination)
            HStack {
                Image(systemName: "folder.fill")
                    .foregroundStyle(.secondary)
                Text(organizerDestinationDisplayPath)
                    .font(.system(.caption, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Button(organizerText.chooseFolder) { chooseOrganizerDestination() }
                    .controlSize(.small)
                    .disabled(organizer.isBusy)
                if !organizerDestination.isEmpty {
                    Button(organizerText.useDefault) { _ = organizer.setDestination(nil) }
                    .controlSize(.small)
                    .disabled(organizer.isBusy)
                }
                Button {
                    if let url = WhatsAppDownloadOrganizer.destinationURL() {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }
                } label: {
                    Image(systemName: "arrow.forward.circle")
                }
                .buttonStyle(.borderless)
                .help(l10n.s.cleanerRevealInFinder)
            }
        }
    }

    @ViewBuilder
    private var organizerStatus: some View {
        switch organizer.phase {
        case .organizing, .undoing:
            Caption(organizerText.working)
        case let .done(moved, duplicates, failed):
            Text(String(format: organizerText.resultFormat, moved, duplicates, failed))
                .font(.caption)
                .foregroundStyle(failed == 0 ? Color.green : Color.orange)
        case .failed:
            Caption(String(format: organizerText.resultFormat, 0, 0, 1), .orange)
        case .idle, .waiting:
            if organizerLastRun > 0 {
                Text(String(format: organizerText.lastRunFormat,
                            Self.activityDate.string(from: Date(timeIntervalSince1970: organizerLastRun)),
                            organizerLastMoved, organizerLastDuplicates, organizerLastFailed))
                    .captionStyle()
            } else {
                Caption(organizerText.neverRun)
            }
        }
    }

    private var organizerDestinationDisplayPath: String {
        (WhatsAppDownloadOrganizer.destinationURL()?.path ?? "~/Downloads/WhatsApp")
            .replacingOccurrences(of: NSHomeDirectory(), with: "~")
    }

    private func chooseOrganizerDestination() {
        guard let url = NSOpenPanel.pickFolder(from: WhatsAppDownloadOrganizer.destinationURL()) else { return }
        showingInvalidDestination = !organizer.setDestination(url)
    }

    @ViewBuilder
    private var manualSection: some View {
        Section {
            Caption(text.manualIntro)
            HStack {
                Button(l10n.s.cleanerScan, systemImage: "magnifyingglass") { manager.scan() }
                    .buttonStyle(.borderedProminent)
                    .disabled(manager.phase == .scanning || manager.phase == .cleaning)
                if manager.phase == .scanning {
                    ProgressView()
                        .controlSize(.small)
                    Caption(l10n.s.cleanerScanning)
                }
            }

            switch manager.phase {
            case .idle, .scanning:
                EmptyView()
            case .results:
                resultsView
            case .cleaning:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(l10n.s.cleanerCleaning)
                        .foregroundStyle(.secondary)
                }
            case let .done(moved, bytes, failed):
                cleanupResult(moved: moved, bytes: bytes, failed: failed)
            case .failed:
                Caption(text.scanFailed, .orange)
            }
        } header: {
            Text(l10n.s.urlCleanerManualTitle)
        }
    }

    @ViewBuilder
    private var resultsView: some View {
        if manager.candidates.isEmpty {
            Label(text.noFiles, systemImage: "checkmark.circle")
                .foregroundStyle(.secondary)
        } else {
            HStack {
                Text(String(format: text.resultsFormat,
                            manager.candidates.count, byteString(manager.totalBytes)))
                    .captionStyle()
                Spacer()
                Button(text.selectRules) { manager.selectRules() }
                    .controlSize(.small)
            }

            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(manager.candidates) { candidate in
                        candidateRow(candidate)
                        if candidate.id != manager.candidates.last?.id { Divider() }
                    }
                }
            }
            .frame(maxHeight: 320)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.035))
            )

            HStack {
                Text(text.trashNote)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                Spacer()
                Button(String(format: text.cleanSelectedFormat,
                              manager.selectedCount, byteString(manager.selectedBytes))) {
                    manager.cleanSelected(automatic: false)
                }
                .buttonStyle(.borderedProminent)
                .disabled(manager.selectedCount == 0)
            }
        }
    }

    private func candidateRow(_ candidate: WhatsAppDownloadManager.Candidate) -> some View {
        HStack(spacing: 9) {
            Toggle("", isOn: Binding(
                get: { manager.candidates.first(where: { $0.id == candidate.id })?.include ?? false },
                set: { manager.setInclude($0, for: candidate.id) }
            ))
            .labelsHidden()
            .toggleStyle(.checkbox)
            .disabled(candidate.excluded)
            Image(systemName: candidate.category.symbol)
                .frame(width: 18)
                .foregroundStyle(candidate.excluded ? Color.secondary : Color.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text(candidate.name)
                    .font(.system(size: 12))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("\(candidate.category.name(text)) · \(Self.shortDate.string(from: candidate.downloadedAt))")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }
            Spacer(minLength: 8)
            Text(byteString(candidate.size))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .monospacedDigit()
            if candidate.excluded {
                Button(text.manageAgain) { manager.removeExclusion(candidate.id) }
                    .controlSize(.mini)
            } else {
                Menu {
                    Button(text.keep) { manager.exclude(candidate.id) }
                    Button(l10n.s.cleanerRevealInFinder) { manager.reveal(candidate.id) }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .contextMenu {
            if candidate.excluded {
                Button(text.manageAgain) { manager.removeExclusion(candidate.id) }
            } else {
                Button(text.keep) { manager.exclude(candidate.id) }
            }
            Button(l10n.s.cleanerRevealInFinder) { manager.reveal(candidate.id) }
        }
    }

    private func cleanupResult(moved: Int, bytes: Int64, failed: Int) -> some View {
        HStack(spacing: 9) {
            Image(systemName: failed == 0 ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(failed == 0 ? Color.green : Color.orange)
            Text(String(format: text.notificationFormat, moved, byteString(bytes), failed))
                .font(.caption)
        }
    }

    private var activitySection: some View {
        Section(text.activity) {
            if lastCleanup > 0 {
                Text(String(format: text.lastRunFormat,
                            Self.activityDate.string(from: Date(timeIntervalSince1970: lastCleanup)),
                            lastCount, byteString(Int64(lastBytes)), lastFailed))
                    .font(.caption)
            } else {
                Caption(text.neverRun)
            }
            if automatic, let next = scheduler.nextFire {
                Caption(String(format: text.nextRunFormat, Self.activityDate.string(from: next)))
            }
        }
    }

    private var privacySection: some View {
        Section {
            Label(organizerEnabled ? organizerText.privacyNote : text.localNote,
                  systemImage: "hand.raised.fill")
                .captionStyle()
            Caption(text.trashNote)
        }
    }

    private func enableAutomation(includeExisting: Bool) {
        let defaults = UserDefaults.standard
        defaults.set(includeExisting, forKey: DefaultsKey.whatsAppDownloadsIncludeExisting)
        defaults.set(Date().timeIntervalSince1970,
                     forKey: DefaultsKey.whatsAppDownloadsAutomaticStartDate)
        automatic = true
        if notify { Notifier.requestPermission() }
        WhatsAppDownloadScheduler.shared.syncWithPreferences()
        manager.scan()
    }

    private func refreshResultsIfVisible() {
        switch manager.phase {
        case .results, .done:
            manager.scan()
        default:
            break
        }
    }

    private func byteString(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private static let shortDate = dateFormatter(relative: false)
    private static let activityDate = dateFormatter(relative: true)

    private static func dateFormatter(relative: Bool) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        formatter.doesRelativeDateFormatting = relative
        return formatter
    }
}

/// Which kinds of files take part: all of them, or each on its own.
private struct CategoryToggles: View {
    let text: WhatsAppDownloadStrings
    @Binding var stored: String
    let changed: () -> Void

    var body: some View {
        Toggle(text.allTypes,
               isOn: Binding(get: { enabled.wrappedValue.count == WhatsAppDownloadCategory.allCases.count },
                                            set: { enabled.wrappedValue = $0 ? Set(WhatsAppDownloadCategory.allCases) : [] }))
            .toggleStyle(.checkbox)
        ForEach([[WhatsAppDownloadCategory.image, .video], [.audio, .document], [.archive, .other]],
                id: \.self) { pair in
            HStack(spacing: 24) {
                ForEach(pair, id: \.self) { category in
                    Toggle(category.name(text), isOn: enabled.contains(category))
                        .toggleStyle(.checkbox)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private var enabled: Binding<Set<WhatsAppDownloadCategory>> {
        Binding(get: { WhatsAppDownloadSupport.decodedCategories(stored) }, set: {
            stored = WhatsAppDownloadSupport.encodedCategories($0)
            changed()
        })
    }
}

private extension WhatsAppDownloadCategory {
    func name(_ text: WhatsAppDownloadStrings) -> String {
        switch self {
        case .image: return text.image
        case .video: return text.video
        case .audio: return text.audio
        case .document: return text.document
        case .archive: return text.archive
        case .other: return text.other
        }
    }

    var symbol: String {
        switch self {
        case .image: return "photo"
        case .video: return "film"
        case .audio: return "waveform"
        case .document: return "doc.text"
        case .archive: return "archivebox"
        case .other: return "doc"
        }
    }
}
