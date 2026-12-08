// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

struct AgentProviderStatus: Equatable, Sendable {
    enum Severity: String, Decodable, Sendable {
        case none, minor, major, critical, maintenance
    }

    let summary: String
    let severity: Severity
    let checkedAt: Date

    static func page(for provider: AgentProvider) -> URL? {
        let host: String
        switch provider {
        case .codex: host = "status.openai.com"
        case .claude: host = "status.claude.com"
        case .cursor: host = "status.cursor.com"
        case .copilot: host = "www.githubstatus.com"
        case .opencode, .gemini: return nil
        }
        return URL(string: "https://" + host)
    }

    static func read(_ provider: AgentProvider) async -> Self? {
        guard let url = page(for: provider)?.appendingPathComponent("api/v2/status.json") else { return nil }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 9)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return decode(data)
    }

    static func decode(_ data: Data, now: Date = Date()) -> Self? {
        struct Response: Decodable {
            struct Status: Decodable {
                let description: String
                let indicator: Severity
            }
            let status: Status
        }
        guard let status = (try? JSONDecoder().decode(Response.self, from: data))?.status else { return nil }
        return Self(summary: status.description, severity: status.indicator, checkedAt: now)
    }
}
