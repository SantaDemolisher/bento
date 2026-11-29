// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI

final class FileToolsWindow: ObservableObject {
    static let shared = FileToolsWindow()

    enum Tab: String, CaseIterable, Identifiable {
        case converter = "Convert", archives = "Archives"
        var id: Self { self }
    }

    struct Row: Identifiable {
        var id: URL { input }
        let input: URL
        var inspection: BentoFileConverter.Inspection?
        var format = ""
        var output: URL?
        var error: String?
    }

    @Published var tab: Tab = .converter
    @Published var quality: BentoFileConverter.Quality = .best
    @Published var archiveFormat: FileArchive.Format = .zip
    @Published var destination: URL?
    @Published private(set) var rows: [Row] = []
    @Published private(set) var archiveInputs: [URL] = []
    @Published private(set) var archiveEntries: [FileArchive.Entry] = []
    @Published private(set) var archiveOutput: URL?
    @Published private(set) var archiveError: String?
    @Published private(set) var busy = false

    // Bento: aiusage — a dropdown from the menu bar, or a window. Files
    // dragged in from Finder keep the dropdown open.
    private lazy var window: BentoSurfacePresenter = {
        let surface = BentoSurfacePresenter(id: "fileTools", title: "File Tools", styleKey: DefaultsKey.fileToolsOpenAs,
                                            dropdownSize: CGSize(width: 660, height: 500),
                                            windowSize: CGSize(width: 730, height: 530))
        surface.acceptsFileDrops = true
        surface.settingsDestination = AppFeature.fileTools.settingsDestination // Bento: settingslinks
        return surface
    }()
    private var job: Task<Void, Never>?
    private var pendingIntake: [(tab: Tab, urls: [URL])] = []

    func show(tab: Tab = .converter, inputs: [URL] = []) {
        guard AppFeature.fileTools.isAvailable else { return }
        if busy {
            if !inputs.isEmpty { pendingIntake.append((tab, inputs)) }
        } else {
            acceptIntake(tab, urls: inputs)
        }
        window.show { FileToolsView(model: self) }
    }

    func add(_ inputs: [URL]) {
        guard !busy else { return }
        let urls = inputs.filter(\.isFileURL).map(\.standardizedFileURL)
        guard !urls.isEmpty else { return }
        if tab == .archives {
            for url in urls where !archiveInputs.contains(url) { archiveInputs.append(url) }
            archiveOutput = nil
            archiveEntries = []
            archiveError = nil
            if canExtract { preview() }
            return
        }
        var added: [URL] = []
        for url in urls where !rows.contains(where: { $0.input == url }) {
            rows.append(Row(input: url))
            added.append(url)
        }
        guard !added.isEmpty else { return }
        run {
            for url in added {
                try Task.checkCancellation()
                do {
                    let result = try await BentoFileConverter.inspect(url)
                    self.update(url) {
                        $0.inspection = result
                        $0.format = result.formats.first?.id ?? ""
                    }
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    self.update(url) { $0.error = error.localizedDescription }
                }
            }
        }
    }

    func pickInputs() {
        let picker = NSOpenPanel()
        picker.canChooseDirectories = true
        picker.allowsMultipleSelection = true
        picker.prompt = "Add"
        if picker.runModal() == .OK { add(picker.urls) }
    }

    func pickDestination() {
        let picker = NSOpenPanel()
        picker.canChooseFiles = false
        picker.canChooseDirectories = true
        picker.canCreateDirectories = true
        picker.prompt = "Choose"
        if picker.runModal() == .OK { destination = picker.url }
    }

    var canConvert: Bool {
        !busy && rows.contains { !$0.format.isEmpty && $0.output == nil }
    }

    var canExtract: Bool {
        archiveInputs.count == 1 && archiveInputs.first.map(FileArchive.supports) == true
    }

    func setFormat(_ format: String, for url: URL) {
        update(url) { row in
            row.format = format
            row.output = nil
            row.error = nil
        }
    }

    func remove(_ url: URL) { rows.removeAll { $0.input == url } }

    func clearArchives() {
        archiveInputs = []
        archiveEntries = []
        archiveError = nil
        archiveOutput = nil
    }

    func stop() { job?.cancel() }

    func disable() {
        stop()
        pendingIntake = []
        rows = []
        clearArchives()
        window.close()
    }

    func convert() {
        guard canConvert else { return }
        let targets = rows.filter { !$0.format.isEmpty && $0.output == nil }
        let quality = self.quality
        let destination = self.destination
        run {
            for row in targets {
                try Task.checkCancellation()
                do {
                    let file = try await BentoFileConverter.convert(row.input, format: row.format,
                                                                     quality: quality, destination: destination)
                    self.update(row.input) { $0.output = file; $0.error = nil }
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    self.update(row.input) { $0.error = error.localizedDescription }
                }
            }
        }
    }

    private func preview() {
        guard let first = archiveInputs.first else { return }
        run {
            self.archiveEntries = try await Self.background { try FileArchive.preview(first) }
        }
    }

    func extract() {
        guard canExtract, let first = archiveInputs.first else { return }
        let destination = self.destination ?? first.deletingLastPathComponent()
        run {
            self.archiveOutput = try await Self.background { try FileArchive.extract(first, to: destination) }
        }
    }

    func compress() {
        guard let first = archiveInputs.first else { return }
        let inputs = archiveInputs
        let format = archiveFormat
        let destination = self.destination ?? first.deletingLastPathComponent()
        run {
            self.archiveOutput = try await FileArchive.compress(inputs, to: destination, format: format)
        }
    }

    private func update(_ url: URL, _ change: (inout Row) -> Void) {
        guard let index = rows.firstIndex(where: { $0.input == url }) else { return }
        change(&rows[index])
    }

    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        archiveError = nil
        job = Task { @MainActor in
            defer {
                self.job = nil
                self.busy = false
                self.drainIntake()
            }
            do {
                try await action()
            } catch is CancellationError {
                self.rows.removeAll { $0.inspection == nil && $0.error == nil }
            } catch {
                self.archiveError = error.localizedDescription
            }
        }
    }

    private func drainIntake() {
        while !busy, !pendingIntake.isEmpty, AppFeature.fileTools.isAvailable {
            let request = pendingIntake.removeFirst()
            acceptIntake(request.tab, urls: request.urls)
        }
    }

    private func acceptIntake(_ tab: Tab, urls: [URL]) {
        self.tab = tab
        guard !urls.isEmpty else { return }
        if tab == .archives, canExtract { clearArchives() }
        add(urls)
    }

    #if VORSSAINT_DEVELOPMENT
    func prepareSnapshot(rows: [Row]) {
        tab = .converter
        self.rows = rows
    }

    func prepareSnapshot(archive: URL, entries: [FileArchive.Entry]) {
        tab = .archives
        archiveInputs = [archive]
        archiveEntries = entries
    }
    #endif

    private static func background<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        let task = Task.detached(priority: .userInitiated, operation: work)
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }
}
