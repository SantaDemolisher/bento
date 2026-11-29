// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

struct RecallMoment: Identifiable, Equatable, Sendable {
    var id = UUID()
    var frameID: Int?
    var date: Date
    var app: String?
    var window: String?
    var link: String?
    var text: String

    var title: String {
        if let window, !window.isEmpty { return window }
        if let app, !app.isEmpty { return app }
        return frameID == nil ? "Audio Transcript" : "Screen Capture"
    }

    var website: URL? { link.flatMap(BrowserRules.webURL) }
}

actor RecallClient {
    static let shared = RecallClient()
    static let pageSize = 40

    struct SearchFilters: Sendable {
        let query: String
        let start: Date
        let end: Date
        let app: String

        init(query: String, start: Date, end: Date, app: String) {
            self.query = String(query.trimmingCharacters(in: .whitespacesAndNewlines).prefix(512))
            self.start = start
            self.end = end
            self.app = String(app.trimmingCharacters(in: .whitespacesAndNewlines).prefix(128))
        }

        func parameters(offset: Int) -> [URLQueryItem] {
            [
                URLQueryItem(name: "q", value: query),
                URLQueryItem(name: "start_time", value: start.ISO8601Format()),
                URLQueryItem(name: "end_time", value: end.ISO8601Format()),
                URLQueryItem(name: "app_name", value: app),
                URLQueryItem(name: "content_type", value: "all"),
                URLQueryItem(name: "limit", value: String(RecallClient.pageSize)),
                URLQueryItem(name: "offset", value: String(max(0, offset))),
                URLQueryItem(name: "max_content_length", value: "4000"),
            ].filter { $0.value?.isEmpty == false }
        }
    }

    struct SearchPage {
        let moments: [RecallMoment]
        let total: Int
    }

    struct Context: Decodable {
        let text: String?
    }

    private static let base = URL(string: "http://127.0.0.1:3030")!
    private var token: String?
    private let session: URLSession

    private let readToken: () async throws -> String

    init(configuration config: URLSessionConfiguration = .ephemeral,
         readToken: @escaping () async throws -> String = RecallClient.readLocalToken) {
        self.readToken = readToken
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 35
        session = URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
    }

    func launcherSearch(_ term: String) async throws -> Data {
        try await request("/search", query: [URLQueryItem(name: "q", value: term),
                                            URLQueryItem(name: "limit", value: "30"),
                                            URLQueryItem(name: "content_type", value: "all")])
    }

    func search(_ filters: SearchFilters, offset: Int) async throws -> SearchPage {
        struct Response: Decodable {
            struct Item: Decodable {
                struct Content: Decodable {
                    var frameId: Int?
                    var timestamp: String
                    var text: String?
                    var transcription: String?
                    var appName: String?
                    var windowName: String?
                    var browserUrl: String?
                }
                let content: Content
            }
            struct Pagination: Decodable { let total: Int }
            let data: [Item]
            let pagination: Pagination
        }

        let data = try await request("/search", query: filters.parameters(offset: offset))
        let result = try Self.decode(Response.self, from: data)
        return SearchPage(moments: result.data.compactMap { item in
            let row = item.content
            guard let date = Self.date(row.timestamp) else { return nil }
            return RecallMoment(frameID: row.frameId, date: date, app: row.appName, window: row.windowName,
                                link: row.browserUrl, text: row.text ?? row.transcription ?? "")
        }, total: result.pagination.total)
    }

    func timeline(date: Date) async throws -> [RecallMoment] {
        struct Frame: Decodable {
            let id: Int
            let timestamp: String
            let appName: String?
            let windowName: String?
            let browserUrl: String?
        }
        let calendar = Calendar.current
        guard let day = calendar.dateInterval(of: .day, for: date) else { return [] }
        // Sample at most one frame per ten-second interval. Times
        // are produced by Date, never by a string from the user.
        let sql = """
            SELECT id, timestamp, app_name, window_name, browser_url
            FROM frames
            WHERE id IN (
                SELECT MAX(id) FROM frames
                WHERE julianday(timestamp) >= julianday('\(day.start.ISO8601Format())')
                  AND julianday(timestamp) < julianday('\(day.end.ISO8601Format())')
                GROUP BY CAST(julianday(timestamp) * 8640 AS INTEGER)
                LIMIT 10000
            )
            ORDER BY julianday(timestamp) ASC, id ASC
            LIMIT 10000
            """
        let data = try await request("/raw_sql", body: ["query": sql])
        return try Self.decode([Frame].self, from: data).compactMap { row in
            guard let date = Self.date(row.timestamp) else { return nil }
            return RecallMoment(frameID: row.id, date: date, app: row.appName, window: row.windowName,
                                link: row.browserUrl, text: "")
        }
    }

    func image(_ id: Int) async throws -> Data {
        try await request("/frames/\(id)")
    }

    func context(_ id: Int) async throws -> Context {
        try Self.decode(Context.self, from: await request("/frames/\(id)/context"))
    }

    private func request(_ path: String, query: [URLQueryItem] = [], body: [String: String]? = nil) async throws -> Data {
        var request = URLRequest(url: Self.requestURL(path, query: query))
        request.setValue("api", forHTTPHeaderField: "X-Screenpipe-Client")
        request.setValue("unknown", forHTTPHeaderField: "X-Screenpipe-Agent")
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }

        for attempt in 0...1 {
            if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
            let result: (Data, URLResponse)
            do {
                result = try await session.data(for: request)
            } catch {
                try Task.checkCancellation()
                throw FileToolError.message("Bento couldn’t reach the local screenpipe recorder.")
            }
            let (data, response) = result
            guard let status = (response as? HTTPURLResponse)?.statusCode else {
                throw FileToolError.message("The screenpipe recorder returned an unreadable response.")
            }
            if (200..<300).contains(status) { return data }
            if attempt == 0, [401, 403].contains(status) {
                token = try await readToken()
                continue
            }
            if status == 404, path.hasPrefix("/frames/") {
                throw FileToolError.message("This frame is no longer available in screenpipe.")
            }
            throw FileToolError.message("The screenpipe recorder returned HTTP \(status).")
        }
        throw FileToolError.message("Bento couldn’t authenticate with the local recorder.")
    }

    static func requestURL(_ path: String, query: [URLQueryItem]) -> URL {
        let address = base.appendingPathComponent(String(path.dropFirst()))
        var components = URLComponents(url: address, resolvingAgainstBaseURL: false)!
        if !query.isEmpty {
            components.queryItems = query
            // screenpipe parses query parameters as form data.
            components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        return components.url!
    }

    private static func readLocalToken() async throws -> String {
        let agent = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/com.screenpipe.agent.plist")
        let plist = (try? Data(contentsOf: agent)).flatMap {
            (try? PropertyListSerialization.propertyList(from: $0, format: nil)) as? [String: Any]
        }
        let args = plist?["ProgramArguments"] as? [String] ?? []
        var candidates = ["/opt/homebrew/bin/screenpipe", "/usr/local/bin/screenpipe"]
        if args.count >= 2, args[1] == "record", URL(fileURLWithPath: args[0]).lastPathComponent == "screenpipe" {
            candidates.insert(args[0], at: 0)
        }
        guard let executable = candidates.first(where: FileManager.default.isExecutableFile(atPath:)) else {
            throw FileToolError.message("Bento couldn’t locate the screenpipe command to authenticate.")
        }
        let result = try await FileToolProcess.run(executable, arguments: ["auth", "token"], requireSuccess: false)
        let token = String(decoding: result.output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard result.status == 0, !token.isEmpty, !token.contains(where: \.isWhitespace) else {
            throw FileToolError.message("Bento couldn’t read the recorder’s access token.")
        }
        return token
    }

    private static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        do {
            return try decoder.decode(type, from: data)
        } catch {
            throw FileToolError.message("This screenpipe version returned an unexpected response.")
        }
    }

    private static func date(_ value: String) -> Date? {
        (try? Date(value, strategy: .iso8601)) ??
            (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(value))
    }

    private final class NoRedirects: NSObject, URLSessionTaskDelegate, Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
}
