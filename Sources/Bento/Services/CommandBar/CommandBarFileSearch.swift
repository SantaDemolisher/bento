// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import CoreServices
import Foundation

/// Spotlight handles nested folders and PDF titles. Downloads also has a
/// shallow filename lookup so a missing Spotlight result cannot hide a book.
/// Neither search runs on an empty field or persists names between openings.
///
/// `MDQuery` rather than `NSMetadataQuery` for one reason: it can be told to
/// stop at a thousand names. A broad word has hundreds of thousands of answers
/// on a full disk, and the newer class has no way to say no to them.
///
/// Not part of the pure-function test harness (`./build.sh --test`): the rules
/// live in `CommandBarFileSearchSupport` and are tested there; what is left is
/// the asynchronous search and filesystem access.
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
    // Keep a folder permission prompt or a slow Spotlight query from holding
    // up the other source. Only the download queue touches the name list.
    private let downloadQueue = DispatchQueue(label: "com.sachinmitra.bento.commandbar.downloads",
                                              qos: .userInitiated)
    private var downloads: CommandBarFileSearchSupport.DownloadNames?
    private var remainingBatches = 0
    private let activeQueryLock = NSLock()
    private var cancellationGeneration = 0
    private var activeQuery: (generation: Int, query: MDQuery)?

    /// One opening of the bar owns its results. Clearing the session also
    /// stops a search started before it closed from publishing into the next.
    func reset() {
        cancelPending()
        cache.removeAll()
        downloadQueue.async { [weak self] in self?.downloads = nil }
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
        let folder = CommandBarFileSearchSupport.downloadsScope(in: scopes, home: NSHomeDirectory())
        let batches = [Array(scopes.prefix(1)), Array(scopes.dropFirst())].filter { !$0.isEmpty }
        remainingBatches = batches.count + (folder == nil ? 0 : 1)

        if let folder {
            downloadQueue.async { [weak self] in
                guard let self, self.isCurrent(runCancellationGeneration) else { return }
                if self.downloads == nil {
                    let names = try? FileManager.default.contentsOfDirectory(atPath: folder)
                    self.downloads = CommandBarFileSearchSupport.DownloadNames(names ?? [])
                }
                guard self.isCurrent(runCancellationGeneration) else { return }
                let hits = self.downloads?.matches(request.query, in: folder) { path in
                    (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)?.intValue
                } ?? []
                self.publish(hits, request: request, patterns: patterns)
            }
        }
        searchQueue.async { [weak self] in
            guard let self else { return }
            let words = request.query.split(whereSeparator: \.isWhitespace).map(String.init)
            for batch in batches {
                let found = self.search(expression: expression, words: words, scopes: batch,
                                        cancellationGeneration: runCancellationGeneration)
                guard self.isCurrent(runCancellationGeneration) else { return }
                self.publish(found, request: request, patterns: patterns)
            }
        }
    }

    private func isCurrent(_ generation: Int) -> Bool {
        activeQueryLock.withLock { cancellationGeneration == generation }
    }

    private func publish(_ found: [Hit], request: CommandBarFileSearchSupport.Requests.Request,
                         patterns: [String]) {
        let hits = CommandBarFileSearchSupport.offerable(found, query: request.query,
                                                          patterns: patterns, isPackage: Self.isPackage)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.requests.current == request else { return }
            self.remainingBatches -= 1
            let previous = self.partialHits ?? []
            // Each worker already filtered packages and ignored paths. Merge
            // at most two short lists, with no filesystem work on this queue.
            let merged = CommandBarFileSearchSupport.merge(previous, hits, query: request.query)
            if self.remainingBatches == 0 {
                _ = self.requests.finish(request)
                self.cache[request.query] = merged
                self.partialHits = nil
            } else {
                guard merged != previous else { return }
                self.partialHits = merged
            }
            self.onResult?(merged != previous)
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
            guard !CommandBarFileSearchSupport.isEmptyPDF(name, size:
                (MDItemCopyAttribute(item, kMDItemFSSize) as? NSNumber)?.intValue) else { continue }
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
