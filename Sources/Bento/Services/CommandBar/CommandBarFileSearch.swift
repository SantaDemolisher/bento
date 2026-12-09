// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import CoreServices
import Foundation

/// Finds files by name in the chosen folders through Spotlight, once per
/// query and only while the bar is open. `MDQuery` because, unlike
/// `NSMetadataQuery`, it can cap the number of results.
final class CommandBarFileSearch {
    static let debounce: TimeInterval = 0.12

    /// Called on the main thread when results for some query become ready.
    var onResult: (() -> Void)?

    private var cache: [String: [String]] = [:]
    private var pendingWorkItem: DispatchWorkItem?
    private var requests = CommandBarFileSearchSupport.Requests()
    private let searchQueue = DispatchQueue(label: "com.sachinmitra.bento.commandbar.files",
                                            qos: .userInitiated)
    private let activeQueryLock = NSLock()
    private var cancellationGeneration = 0
    private var activeQuery: (generation: Int, query: MDQuery)?

    /// Forgets this opening of the bar and stops any search still running.
    func reset() {
        cancelPending()
        cache.removeAll()
    }

    func cancelPending() {
        pendingWorkItem?.cancel()
        pendingWorkItem = nil
        requests.cancel()
        stopActiveQuery()
    }

    func cachedPaths(for query: String) -> [String]? {
        cache[query]
    }

    /// Asks for this query once typing pauses, unless it is answered or going.
    func schedule(query: String, scopes: [String], patterns: [String]) {
        guard !scopes.isEmpty,
              let expression = CommandBarFileSearchSupport.expression(for: query),
              cache[query] == nil else {
            cancelPending()
            return
        }
        guard let request = requests.begin(query) else { return }
        pendingWorkItem?.cancel()
        stopActiveQuery()
        let runCancellationGeneration = activeQueryLock.withLock { cancellationGeneration }
        let workItem = DispatchWorkItem { [weak self] in
            self?.execute(request: request, expression: expression, scopes: scopes, patterns: patterns,
                          cancellationGeneration: runCancellationGeneration)
        }
        pendingWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.debounce, execute: workItem)
    }

    /// A search waits out its debounce or is going.
    var isAwaiting: Bool { requests.current != nil }

    private func execute(request: CommandBarFileSearchSupport.Requests.Request, expression: String,
                         scopes: [String], patterns: [String],
                         cancellationGeneration runCancellationGeneration: Int) {
        guard requests.current == request else { return }
        pendingWorkItem = nil
        searchQueue.async { [weak self] in
            guard let self else { return }
            let found = self.search(expression: expression,
                                    scopes: scopes,
                                    cancellationGeneration: runCancellationGeneration)
            let paths = CommandBarFileSearchSupport.offerable(
                paths: found,
                patterns: patterns,
                isPackage: { Self.isPackage(atPath: $0) })
            DispatchQueue.main.async { [weak self] in
                guard let self, self.requests.finish(request) else { return }
                self.cache[request.query] = paths
                self.onResult?()
            }
        }
    }

    private func search(expression: String,
                        scopes: [String],
                        cancellationGeneration runGeneration: Int) -> [String] {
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
        let count = MDQueryGetResultCount(query)
        var paths: [String] = []
        paths.reserveCapacity(min(count, CommandBarFileSearchSupport.candidateLimit))
        for index in 0..<count {
            guard let raw = MDQueryGetResultAtIndex(query, index) else { continue }
            let item = unsafeBitCast(raw, to: MDItem.self)
            guard let path = MDItemCopyAttribute(item, kMDItemPath) as? String else { continue }
            paths.append(path)
        }
        // By name, then path, for a stable order.
        return paths.sorted {
            let left = ($0 as NSString).lastPathComponent
            let right = ($1 as NSString).lastPathComponent
            let byName = left.localizedCaseInsensitiveCompare(right)
            return byName == .orderedSame ? $0 < $1 : byName == .orderedAscending
        }
    }

    /// Stops the running Spotlight query itself, not merely its callback.
    private func stopActiveQuery() {
        activeQueryLock.withLock {
            cancellationGeneration &+= 1
            if let activeQuery { MDQueryStop(activeQuery.query) }
            activeQuery = nil
        }
    }

    private static func isPackage(atPath path: String) -> Bool {
        let url = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        return (try? url.resourceValues(forKeys: [.isPackageKey]).isPackage) == true
    }

    /// Only existing, ordinary directories become Spotlight scopes.
    static func isSearchableDirectory(atPath path: String) -> Bool {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory),
              isDirectory.boolValue else { return false }
        return !isPackage(atPath: path)
    }
}
