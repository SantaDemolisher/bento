// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI

final class RecallWindow: ObservableObject {
    static let shared = RecallWindow()

    enum Tab: String, CaseIterable, Identifiable {
        case search = "Search", timeline = "Timeline"
        var id: Self { self }
    }

    enum Range: String, CaseIterable, Identifiable {
        case day = "Today", week = "Last 7 Days", month = "Last 30 Days", all = "All History"
        var id: Self { self }

        func start(now: Date) -> Date {
            let calendar = Calendar.current
            let today = calendar.startOfDay(for: now)
            switch self {
            case .day: return today
            case .week: return calendar.date(byAdding: .day, value: -6, to: today) ?? today
            case .month: return calendar.date(byAdding: .day, value: -29, to: today) ?? today
            case .all: return Date(timeIntervalSince1970: 0)
            }
        }
    }

    @Published var tab: Tab = .search
    @Published var range: Range = .week
    @Published var query = ""
    @Published var app = ""
    @Published var day = Date()
    @Published var selection: UUID?
    @Published var frameIndex = 0
    @Published private(set) var moments: [RecallMoment] = []
    @Published private(set) var frames: [RecallMoment] = []
    @Published private(set) var total = 0
    @Published private(set) var searched = false
    @Published private(set) var offset = 0
    @Published private(set) var loading = false
    @Published private(set) var error: String?
    @Published private(set) var playing = false

    // Bento: aiusage — a dropdown from the menu bar, or a window.
    private let window: BentoSurfacePresenter = {
        let surface = BentoSurfacePresenter(id: "recall", title: "Recall", styleKey: DefaultsKey.recallOpenAs,
                                            dropdownSize: CGSize(width: 780, height: 540),
                                            windowSize: CGSize(width: 920, height: 620),
                                            minimumSize: CGSize(width: 720, height: 450))
        surface.settingsDestination = AppFeature.recall.settingsDestination // Bento: settingslinks
        return surface
    }()
    private var job: Task<Void, Never>?
    private var playback: Task<Void, Never>?
    private var generation = 0
    private var loadedDay: Date?
    private var target: RecallMoment?
    private var searchFilters: RecallClient.SearchFilters?
    private var requestedOffset = 0

    func show(tab: Tab = .search) {
        guard AppFeature.recall.isAvailable else { return }
        open(tab)
        window.show(onClose: { [weak self] in self?.stop() }) { RecallView(model: self) }
    }

    func close() {
        stop()
        moments = []
        searched = false
        frames = []
        selection = nil
        frameIndex = 0
        loadedDay = nil
        target = nil
        searchFilters = nil
        offset = 0
        requestedOffset = 0
        total = 0
        error = nil
        window.close()
    }

    private func stop() {
        generation += 1
        job?.cancel()
        job = nil
        loading = false
        stopPlayback()
    }

    var selectedMoment: RecallMoment? {
        switch tab {
        case .search: return moments.first { $0.id == selection }
        case .timeline: return frames.indices.contains(frameIndex) ? frames[frameIndex] : nil
        }
    }

    func open(_ tab: Tab) {
        if self.tab != tab { stop(); error = nil }
        self.tab = tab
        if tab == .timeline, loadedDay.map({ Calendar.current.isDate($0, inSameDayAs: day) }) != true {
            loadTimeline()
        }
    }

    func search() {
        let now = Date()
        searchFilters = RecallClient.SearchFilters(query: query, start: range.start(now: now), end: now, app: app)
        moments = []
        selection = nil
        searched = false
        offset = 0
        total = 0
        search(page: 0)
    }

    func search(page: Int) {
        guard let filters = searchFilters else { return search() }
        let nextOffset = max(0, page)
        requestedOffset = nextOffset
        run { [weak self] in
            let result = try await RecallClient.shared.search(filters, offset: nextOffset)
            try Task.checkCancellation()
            guard let self else { return }
            self.offset = nextOffset
            self.total = result.total
            self.searched = true
            self.moments = result.moments
            self.selection = result.moments.first?.id
        }
    }

    func retry() {
        switch tab {
        case .search: search(page: requestedOffset)
        case .timeline: loadTimeline()
        }
    }

    func openInTimeline(_ moment: RecallMoment) {
        stop()
        day = moment.date
        target = moment
        tab = .timeline
        loadTimeline()
    }

    func moveDay(_ offset: Int) {
        guard let next = Calendar.current.date(byAdding: .day, value: offset, to: day),
              Calendar.current.startOfDay(for: next) <= Date() else { return }
        selectDay(next)
    }

    func selectDay(_ next: Date) {
        guard !Calendar.current.isDate(next, inSameDayAs: day), next <= Date() else { return }
        day = next
        target = nil
        loadTimeline()
    }

    func loadTimeline() {
        stopPlayback()
        let date = day
        let target = self.target
        loadedDay = nil
        frames = []
        frameIndex = 0
        run { [weak self] in
            var frames = try await RecallClient.shared.timeline(date: date)
            try Task.checkCancellation()
            if let target, !frames.contains(where: { $0.frameID == target.frameID }) {
                frames.append(target)
                frames.sort { $0.date < $1.date }
            }
            guard let self else { return }
            self.loadedDay = date
            self.target = nil
            self.frames = frames
            self.frameIndex = frames.firstIndex { target != nil && $0.frameID == target?.frameID }
                ?? max(0, frames.count - 1)
        }
    }

    func moveFrame(_ offset: Int) { selectFrame(frameIndex + offset) }

    func selectFrame(_ index: Int) {
        stopPlayback()
        frameIndex = max(0, min(frames.count - 1, index))
    }

    func togglePlayback() {
        if playing { stopPlayback(); return }
        guard frames.count > 1 else { return }
        if frameIndex == frames.count - 1 { frameIndex = 0 }
        playing = true
        playback = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_050_000_000)
                guard let self, !Task.isCancelled else { return }
                guard self.frameIndex + 1 < self.frames.count else {
                    self.stopPlayback()
                    return
                }
                self.frameIndex += 1
            }
        }
    }

    private func stopPlayback() {
        playback?.cancel()
        playback = nil
        playing = false
    }

    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        stop()
        let generation = self.generation
        loading = true
        error = nil
        job = Task { @MainActor [weak self] in
            do {
                try await action()
            } catch is CancellationError {
                return
            } catch {
                guard self?.generation == generation else { return }
                self?.error = error.localizedDescription
            }
            guard self?.generation == generation else { return }
            self?.job = nil
            self?.loading = false
        }
    }

    #if VORSSAINT_DEVELOPMENT
    func prepareSnapshot(_ tab: Tab, moments: [RecallMoment]) {
        self.tab = tab
        self.moments = moments
        frames = moments
        selection = moments.first?.id
        frameIndex = 0
        total = moments.count
        searched = true
        query = "release checklist"
    }
    #endif
}
