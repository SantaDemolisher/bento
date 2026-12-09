// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Runs saved scripts in the background, debounced while typing and cached
/// by link and argument so a stale answer never lands on another query.
final class CommandBarScriptRunner {
    struct Result: Equatable {
        let text: String
    }

    static let debounce: TimeInterval = 0.25

    /// Called on the main thread whenever a result becomes ready.
    var onResult: (() -> Void)?

    private var cache: [String: Result] = [:]
    /// Runs that printed nothing, not restarted by a refresh.
    private var silentCompletions: Set<String> = []
    /// Running now, so a refresh doesn't launch a slow script twice.
    private var inFlight: Set<String> = []
    /// What the last Return on a script row does with its answer.
    private var answerHandlers: [String: (Result) -> Void] = [:]
    private var pending: (key: String, workItem: DispatchWorkItem)?
    private var generation = 0

    /// Forgets this opening of the bar, so late runs publish nothing.
    func reset() {
        generation &+= 1
        cancelPending()
        cache.removeAll()
        silentCompletions.removeAll()
        inFlight.removeAll()
        answerHandlers.removeAll()
    }

    func cancelPending() {
        pending?.workItem.cancel()
        pending = nil
    }

    func cachedResult(linkID: UUID, argument: String) -> Result? {
        cache[key(linkID, argument)]
    }

    /// Schedules a debounced run unless one is cached or going.
    func schedule(link: CommandBarLink, argument: String) {
        let cacheKey = key(link.id, argument)
        guard pending?.key != cacheKey else { return }
        cancelPending()
        guard cache[cacheKey] == nil, !silentCompletions.contains(cacheKey),
              !inFlight.contains(cacheKey) else { return }
        let workItem = DispatchWorkItem { [weak self] in self?.execute(link: link, argument: argument) }
        pending = (cacheKey, workItem)
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.debounce, execute: workItem)
    }

    /// Runs at once, for Return before a result exists. `whenAnswered`
    /// replaces any earlier handler and also fires for a run already going.
    func runNow(link: CommandBarLink, argument: String,
                whenAnswered: ((Result) -> Void)? = nil) {
        guard cachedResult(linkID: link.id, argument: argument) == nil else { return }
        let cacheKey = key(link.id, argument)
        answerHandlers = whenAnswered.map { [cacheKey: $0] } ?? [:]
        cancelPending()
        guard !inFlight.contains(cacheKey) else { return }
        execute(link: link, argument: argument)
    }

    /// A run waits out its debounce or is going.
    var isAwaiting: Bool { pending != nil || !inFlight.isEmpty }

    private func execute(link: CommandBarLink, argument: String) {
        pending = nil
        let cacheKey = key(link.id, argument)
        let runGeneration = generation
        let path = (link.destination as NSString).expandingTildeInPath
        inFlight.insert(cacheKey)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let (status, output) = Shell.run(path, [argument], maxOutputBytes: 64 * 1024)
            let text = CommandBarLinks.resultText(output)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                guard self.generation == runGeneration else { return }
                self.inFlight.remove(cacheKey)
                let whenAnswered = self.answerHandlers.removeValue(forKey: cacheKey)
                guard let text = text ?? (status == 0 ? nil : self.failureText) else {
                    self.silentCompletions.insert(cacheKey)
                    self.onResult?()
                    return
                }
                let result = Result(text: text)
                self.cache[cacheKey] = result
                self.onResult?()
                whenAnswered?(result)
            }
        }
    }

    private var failureText: String {
        FeatureStrings.commandBar(L10n.shared.language).scriptRunFailed
    }

    private func key(_ linkID: UUID, _ argument: String) -> String {
        "\(linkID.uuidString)|\(argument)"
    }
}
