// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import CoreServices
import Foundation

/// Finds filenames and PDF titles in the configured folders using the macOS index.
///
/// Nothing is indexed, watched or remembered here: an empty field does no
/// work, a query is asked of Spotlight once and its answer is thrown away when
/// the bar closes. No permission is asked for either, because what comes back
/// is filtered down to what the person can already see in Finder.
///
/// `MDQuery` rather than `NSMetadataQuery` for one reason: it can be told to
/// stop at a thousand names. A broad word has hundreds of thousands of answers
/// on a full disk, and the newer class has no way to say no to them.
///
/// Not part of the pure-function test harness (`./build.sh --test`): the rules
/// live in `CommandBarFileSearchSupport` and are tested there; what is left is
/// a timer and a call into Spotlight.
final class CommandBarFileSearch {
    /// How long the field has to sit still before Spotlight is asked. Typing
    /// is faster than this, which is the point: a query per keystroke would
    /// ask for eight searches to answer one.
    static let debounce: TimeInterval = 0.12

    /// On the main thread. A completion with identical rows only updates the spinner.
    var onResult: ((_ rowsChanged: Bool) -> Void)?

    typealias Hit = CommandBarFileSearchSupport.Hit
    private var cache: [String: [Hit]] = [:]
    private var partialHits: [Hit]?
    private var pendingWorkItem: DispatchWorkItem?
    private var requests = CommandBarFileSearchSupport.Requests()
    private let searchQueue = DispatchQueue(label: "com.sachinmitra.bento.commandbar.files",
                                            qos: .userInitiated)
    private let activeQueryLock = NSLock()
    private var cancellationGeneration = 0
    private var activeQuery: (generation: Int, query: MDQuery)?

    /// One opening of the bar owns its results. Clearing the session also
    /// stops a search started before it closed from publishing into the next.
    func reset() {
        cancelPending()
        cache.removeAll()
    }

    func cancelPending() {
        guard requests.current != nil else { return }
        pendingWorkItem?.cancel()
        pendingWorkItem = nil
        partialHits = nil
        requests.cancel()
        stopActiveQuery()
    }

    /// The paths already found for exactly this query, or nil while nothing
    /// has been asked for it yet.
    func cachedHits(for query: String) -> [Hit]? {
        cache[query] ?? (requests.current?.query == query ? partialHits : nil)
    }

    /// Asks for this query once the field stops moving. A query already
    /// answered, or already being answered, is left alone.
    func schedule(query: String, scopes: [String], patterns: [String]) {
        guard !scopes.isEmpty,
              query.count >= CommandBarFileSearchSupport.shortestQuery,
              cache[query] == nil else {
            cancelPending()
            return
        }
        guard let request = requests.begin(query) else { return }
        partialHits = nil
        // The newest query is the only one worth waiting for: a search whose
        // text the person has already typed past must never land.
        pendingWorkItem?.cancel()
        stopActiveQuery()
        let runCancellationGeneration = activeQueryLock.withLock { cancellationGeneration }
        let workItem = DispatchWorkItem { [weak self] in
            self?.execute(request: request, scopes: scopes, patterns: patterns,
                          cancellationGeneration: runCancellationGeneration)
        }
        pendingWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.debounce, execute: workItem)
    }

    /// A search waits out its debounce or is going.
    var isAwaiting: Bool { requests.current != nil }

    private func execute(request: CommandBarFileSearchSupport.Requests.Request,
                         scopes: [String], patterns: [String],
                         cancellationGeneration runCancellationGeneration: Int) {
        guard requests.current == request else { return }
        pendingWorkItem = nil
        guard let expression = CommandBarFileSearchSupport.expression(for: request.query) else {
            cancelPending()
            onResult?(false)
            return
        }
        searchQueue.async { [weak self] in
            guard let self else { return }
            let words = request.query.split(whereSeparator: \.isWhitespace).map(String.init)
            // A large Documents folder can take much longer than Downloads.
            // Publish the first folder promptly, then gather the rest in one query.
            let batches = [Array(scopes.prefix(1)), Array(scopes.dropFirst())].filter { !$0.isEmpty }
            var hits: [Hit] = []
            for (index, batch) in batches.enumerated() {
                let found = self.search(expression: expression, words: words, scopes: batch,
                                        cancellationGeneration: runCancellationGeneration)
                let isCurrent = self.activeQueryLock.withLock { self.cancellationGeneration == runCancellationGeneration }
                guard isCurrent else { return }
                if !found.isEmpty {
                    hits = CommandBarFileSearchSupport.offerable(hits + found, query: request.query,
                                                                 patterns: patterns, isPackage: Self.isPackage)
                }
                let finished = index + 1 == batches.count
                guard finished || !hits.isEmpty else { continue }
                DispatchQueue.main.async { [weak self, hits] in
                    guard let self, self.requests.current == request else { return }
                    let changed = hits != (self.partialHits ?? [])
                    if finished {
                        _ = self.requests.finish(request)
                        self.cache[request.query] = hits
                        self.partialHits = nil
                    } else {
                        self.partialHits = hits
                    }
                    self.onResult?(changed)
                }
            }
        }
    }

    /// The Spotlight call itself, kept inside one synchronous function so the
    /// query object never outlives it.
    private func search(expression: String, words: [String],
                        scopes: [String],
                        cancellationGeneration runGeneration: Int) -> [Hit] {
        let liveScopes = scopes.filter(Self.isSearchableDirectory)
        guard !liveScopes.isEmpty else { return [] }
        guard let query = MDQueryCreate(kCFAllocatorDefault, expression as CFString, nil, nil)
        else { return [] }
        let canStart = activeQueryLock.withLock {
            guard cancellationGeneration == runGeneration else { return false }
            activeQuery = (runGeneration, query)
            return true
        }
        guard canStart else { return [] }
        defer {
            activeQueryLock.withLock {
                if activeQuery?.generation == runGeneration { activeQuery = nil }
            }
        }
        MDQuerySetMaxCount(query, CFIndex(CommandBarFileSearchSupport.candidateLimit))
        MDQuerySetSearchScope(query, liveScopes as CFArray, 0)
        guard MDQueryExecute(query, CFOptionFlags(kMDQuerySynchronous.rawValue)) else { return [] }
        let count = min(MDQueryGetResultCount(query), CommandBarFileSearchSupport.candidateLimit)
        var hits: [Hit] = []
        hits.reserveCapacity(count)
        for index in 0..<count {
            guard let raw = MDQueryGetResultAtIndex(query, index) else { continue }
            let item = unsafeBitCast(raw, to: MDItem.self)
            guard let path = MDItemCopyAttribute(item, kMDItemPath) as? String else { continue }
            let name = (path as NSString).lastPathComponent
            let matchedName = words.allSatisfy {
                name.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil
            }
            let title = matchedName ? nil : MDItemCopyAttribute(item, kMDItemTitle) as? String
            hits.append(Hit(path: path, documentTitle: title))
        }
        return hits
    }

    /// Stops the synchronous Spotlight query itself, not merely its callback.
    /// The queue is serial, so a slow old query can never overlap the text the
    /// person is typing now or keep working after the bar closes.
    private func stopActiveQuery() {
        let query = activeQueryLock.withLock {
            cancellationGeneration &+= 1
            defer { activeQuery = nil }
            return activeQuery?.query
        }
        // Stopping Spotlight can flush pending results. Keep that off the typing thread.
        if let query { DispatchQueue.global(qos: .userInitiated).async { MDQueryStop(query) } }
    }

    /// Finder package status comes from the filesystem, so document bundles
    /// and future package types are sealed without maintaining an extension list.
    private static func isPackage(atPath path: String) -> Bool {
        let url = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        return (try? url.resourceValues(forKeys: [.isPackageKey]).isPackage) == true
    }

    /// A restored preference can point at something that moved or became a
    /// file. Only live, ordinary directories become Spotlight scopes.
    static func isSearchableDirectory(atPath path: String) -> Bool {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory),
              isDirectory.boolValue else { return false }
        return !isPackage(atPath: path)
    }
}
