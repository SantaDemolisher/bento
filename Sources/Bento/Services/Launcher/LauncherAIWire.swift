// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

struct LauncherAIMessage: Equatable {
    enum Role: String { case user, assistant }
    let role: Role
    var text: String
}

/// Pure request building and stream parsing, so both wire formats are pinned
/// by tests without a network.
enum LauncherAIWire {
    static let ollamaBase = URL(string: "http://127.0.0.1:11434")!
    static let anthropicURL = URL(string: "https://api.anthropic.com/v1/messages")!
    static let anthropicVersion = "2023-06-01"
    static let anthropicModels = ["claude-sonnet-5-5", "claude-opus-5-5", "claude-haiku-5-5"]
    static let defaultAnthropicModel = "claude-sonnet-5-5"

    /// Said when an answer ends before it is finished.
    static let cutOff = "The answer was cut off. Use less text or another model."

    static func ollamaChatBody(model: String, system: String?, messages: [LauncherAIMessage]) -> Data? {
        var wire: [[String: String]] = []
        if let system, !system.isEmpty { wire.append(["role": "system", "content": system]) }
        wire += messages.map { ["role": $0.role.rawValue, "content": $0.text] }
        return try? JSONSerialization.data(withJSONObject: [
            "model": model, "messages": wire, "stream": true,
        ] as [String: Any])
    }

    static func anthropicBody(model: String, system: String?, messages: [LauncherAIMessage],
                              maxTokens: Int = 8192) -> Data? {
        var body: [String: Any] = [
            "model": model,
            "max_tokens": maxTokens,
            "stream": true,
            "messages": messages.map { ["role": $0.role.rawValue, "content": $0.text] },
        ]
        if let system, !system.isEmpty { body["system"] = system }
        return try? JSONSerialization.data(withJSONObject: body)
    }

    /// One NDJSON line of Ollama's /api/chat stream: the text it adds, and
    /// whether the answer is complete.
    static func ollamaDelta(_ line: String) -> (text: String, done: Bool, error: String?)? {
        guard let data = line.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let error = object["error"] as? String { return ("", true, error) }
        let message = object["message"] as? [String: Any]
        return ((message?["content"] as? String) ?? "", (object["done"] as? Bool) ?? false,
                object["done_reason"] as? String == "length" ? cutOff : nil)
    }

    /// One SSE line of Anthropic's stream. Only `data:` lines carry content;
    /// text arrives in `content_block_delta` events as `text_delta`.
    static func anthropicDelta(_ line: String) -> (text: String, done: Bool, error: String?)? {
        guard line.hasPrefix("data:") else { return nil }
        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        guard let data = payload.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = object["type"] as? String else { return nil }
        switch type {
        case "content_block_delta":
            let delta = object["delta"] as? [String: Any]
            guard (delta?["type"] as? String) == "text_delta" else { return nil }
            return ((delta?["text"] as? String) ?? "", false, nil)
        case "message_delta":
            let delta = object["delta"] as? [String: Any]
            return delta?["stop_reason"] as? String == "max_tokens" ? ("", true, cutOff) : nil
        case "message_stop":
            return ("", true, nil)
        case "error":
            let error = object["error"] as? [String: Any]
            return ("", true, (error?["message"] as? String) ?? "Error")
        default:
            return nil
        }
    }

    /// The local model names in an /api/tags answer, smallest first: the first is
    /// what "Automatic" uses, and a launcher wants the quickest answer.
    static func ollamaModels(_ data: Data) -> [String] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let models = object["models"] as? [[String: Any]] else { return [] }
        let named = models.enumerated().compactMap { offset, model -> (String, Int64, Int)? in
            // A remote-backed alias may have an ordinary name. Older cloud
            // entries also use :cloud or a -cloud tag.
            guard let name = model["name"] as? String, !name.isEmpty,
                  model["remote_model"] == nil || model["remote_model"] as? String == "",
                  model["remote_host"] == nil || model["remote_host"] as? String == "",
                  let modelName = name.lowercased().split(separator: "/").last,
                  !modelName.split(separator: ":").contains(where: { $0 == "cloud" || $0.hasSuffix("-cloud") })
            else { return nil }
            return (name, (model["size"] as? NSNumber)?.int64Value ?? .max, offset)
        }
        return named.sorted { $0.1 != $1.1 ? $0.1 < $1.1 : $0.2 < $1.2 }.map(\.0)
    }

    /// The error message an API put in a failed response body.
    static func errorDetail(_ data: Data) -> String {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return String(data: data.prefix(300), encoding: .utf8) ?? ""
        }
        if let error = object["error"] as? [String: Any], let message = error["message"] as? String {
            return message
        }
        return (object["error"] as? String) ?? ""
    }
}
