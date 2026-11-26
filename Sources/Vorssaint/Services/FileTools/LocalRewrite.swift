// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

enum LocalRewrite {
    enum Style: String, CaseIterable, Identifiable {
        case clarity = "Clear and Concise", grammar = "Fix Grammar", professional = "Professional Tone"
        var id: Self { self }

        var instruction: String {
            switch self {
            case .clarity: return "Rewrite for clarity and concision."
            case .grammar: return "Fix spelling, punctuation, and grammar. Preserve the author's style."
            case .professional: return "Rewrite in a direct, professional tone."
            }
        }
    }

    private static let base = URL(string: "http://127.0.0.1:11434/api")!

    static func models() async throws -> [String] {
        struct List: Decodable {
            struct Model: Decodable { let name: String }
            let models: [Model]
        }
        let data = try await data(for: URLRequest(url: base.appendingPathComponent("tags")))
        return try JSONDecoder().decode(List.self, from: data).models.map(\.name).sorted()
    }

    static func rewrite(_ text: String, style: Style, model: String) async throws -> String {
        struct Message: Encodable { let role: String; let content: String }
        struct Request: Encodable { let model: String; let messages: [Message]; let stream: Bool }
        struct Response: Decodable {
            struct Message: Decodable { let content: String }
            let message: Message
        }
        let instruction = "\(style.instruction) Preserve the meaning and language. Return only the edited text."
        var request = URLRequest(url: base.appendingPathComponent("chat"))
        request.httpMethod = "POST"
        request.timeoutInterval = 140
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(Request(
            model: model, messages: [Message(role: "system", content: instruction),
                                     Message(role: "user", content: text)], stream: false))
        let result = try JSONDecoder().decode(Response.self, from: await data(for: request))
        let content = result.message.content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !content.isEmpty else { throw FileToolError.message("The model returned an empty rewrite.") }
        return content
    }

    private static func data(for request: URLRequest) async throws -> Data {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 10
        let session = URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let result: (Data, URLResponse)
        do {
            result = try await session.data(for: request)
        } catch {
            try Task.checkCancellation()
            throw FileToolError.message("Bento couldn’t connect to Ollama on this Mac.")
        }
        guard let status = (result.1 as? HTTPURLResponse)?.statusCode, (200..<300).contains(status) else {
            throw FileToolError.message("Ollama couldn’t complete this request. Verify the selected model is available.")
        }
        return result.0
    }

    private final class NoRedirects: NSObject, URLSessionTaskDelegate, Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
}
