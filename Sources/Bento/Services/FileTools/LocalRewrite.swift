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

    static let noLocalModelMessage = "No local Ollama model is available. Install a local model or choose another one."

    static func models() async throws -> [String] {
        let url = LauncherAIWire.ollamaBase.appendingPathComponent("api/tags")
        let data = try await data(for: URLRequest(url: url))
        return LauncherAIWire.ollamaModels(data).sorted()
    }

    static func rewrite(_ text: String, style: Style, model: String) async throws -> String {
        guard try await models().contains(model) else {
            throw FileToolError.message(noLocalModelMessage)
        }
        struct Message: Encodable { let role: String; let content: String }
        struct Request: Encodable { let model: String; let messages: [Message]; let stream: Bool }
        struct Response: Decodable {
            struct Message: Decodable { let content: String }
            let message: Message
        }
        let instruction = "\(style.instruction) Preserve the meaning and language. Return only the edited text."
        var request = URLRequest(url: LauncherAIWire.ollamaBase.appendingPathComponent("api/chat"))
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
        let session = URLSession(configuration: config, delegate: OllamaNoRedirects(), delegateQueue: nil)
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
}
