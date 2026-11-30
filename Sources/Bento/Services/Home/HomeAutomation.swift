// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// Bento: automation — the pure parts of the routine steps people point at
/// their own setup: Shortcuts, webhooks, shell scripts and links.
struct HomeAutomationError: LocalizedError, Equatable {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

enum HomeWebhook {
    enum Method: String, CaseIterable, Identifiable {
        case get = "GET", post = "POST"
        var id: String { rawValue }
    }

    static let timeout: TimeInterval = 15

    static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout
        return URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
    }

    private final class NoRedirects: NSObject, URLSessionTaskDelegate, Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    /// The request a webhook step sends. Only http and https addresses are
    /// accepted. A GET sends no body; a POST sends the body exactly as typed.
    static func request(url text: String, method: String?, body: String?,
                        contentType: String?) throws -> URLRequest {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw HomeAutomationError("Enter the webhook address.") }
        guard let url = URL(string: trimmed), HomeLink.isWebAddress(url)
        else { throw HomeAutomationError("Enter an http or https webhook address.") }
        guard let verb = Method(rawValue: (method ?? Method.post.rawValue).uppercased()) else {
            throw HomeAutomationError("Choose GET or POST for the webhook.")
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData,
                                 timeoutInterval: timeout)
        request.httpMethod = verb.rawValue
        guard verb == .post else { return request }
        if let body, !body.isEmpty { request.httpBody = Data(body.utf8) }
        let type = (contentType ?? "").trimmingCharacters(in: .whitespaces)
        if !type.isEmpty {
            guard !type.contains(where: \.isNewline) else {
                throw HomeAutomationError("The content type must be a single line.")
            }
            request.setValue(type, forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    /// Nil for a 2xx reply; otherwise the step's failure message.
    static func failure(status: Int) -> String? {
        (200..<300).contains(status) ? nil : "The webhook answered HTTP \(status)."
    }
}

enum HomeScript {
    static let timeout: TimeInterval = 30
    static let shell = "/bin/zsh"

    /// `zsh -c` runs the command; only its standard error reaches Bento, so a
    /// failure can quote it.
    static func arguments(for command: String) -> [String] {
        ["-c", #"eval "$1" 2>&1 >/dev/null"#, "bento-routine", command]
    }

    /// Apps opened from Finder get a minimal PATH; add Homebrew's so the
    /// commands people use in Terminal are found.
    static func environment(from base: [String: String]) -> [String: String] {
        var environment = base
        let path = base["PATH"].flatMap { $0.isEmpty ? nil : $0 } ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        let parts = path.split(separator: ":").map(String.init)
        let extra = ["/opt/homebrew/bin", "/usr/local/bin"].filter { !parts.contains($0) }
        environment["PATH"] = (extra + parts).joined(separator: ":")
        return environment
    }

    /// Nil for a clean exit; otherwise the step's failure message.
    static func failure(status: Int32, timedOut: Bool, output: Data) -> String? {
        if timedOut { return "The script didn't finish within \(Int(timeout)) seconds." }
        guard status != 0 else { return nil }
        return firstLine(of: output) ?? "The script exited with status \(status)."
    }

    static func firstLine(of output: Data) -> String? {
        String(decoding: output, as: UTF8.self)
            .split(whereSeparator: \.isNewline)
            .lazy
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty }
            .map { String($0.prefix(200)) }
    }
}

enum HomeShortcuts {
    static let timeout: TimeInterval = 60

    static func arguments(for name: String) -> [String] { ["run", "--", name] }

    /// `shortcuts list` prints one name per line.
    static func names(fromList output: Data) -> [String] {
        var seen = Set<String>()
        return String(decoding: output, as: UTF8.self)
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
}

enum HomeLink {
    /// Any scheme is allowed (https://, home://, shortcuts://, homeassistant://);
    /// the address just needs one.
    static func url(from text: String) throws -> URL {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw HomeAutomationError("Enter a link to open.") }
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(), !scheme.isEmpty else {
            throw HomeAutomationError("Enter a full link, such as https://… or home://.")
        }
        if ["http", "https"].contains(scheme), !isWebAddress(url) {
            throw HomeAutomationError("Enter a web address with a host and a valid port.")
        }
        return url
    }

    static func isWebAddress(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host, !host.isEmpty else { return false }
        return url.port.map { (1...65_535).contains($0) } ?? true
    }
}

enum HomeWait {
    static let range = 1...3_600
    static func seconds(_ count: Int) -> Int { min(max(count, range.lowerBound), range.upperBound) }
}
