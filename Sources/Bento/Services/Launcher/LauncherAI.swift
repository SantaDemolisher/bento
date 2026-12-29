// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation
import Security

/// The launcher's AI: a local Ollama model by default, or Anthropic's
/// Messages API with the person's own key. Launcher settings can list
/// models from Ollama before a command runs.
enum LauncherAIProvider: String, CaseIterable, Identifiable {
    case ollama
    case anthropic

    var id: String { rawValue }

    static var current: LauncherAIProvider {
        LauncherAIProvider(rawValue: UserDefaults.standard.string(forKey: DefaultsKey.launcherAIProvider) ?? "")
            ?? .ollama
    }
}

enum LauncherAIError: Error, Equatable {
    case ollamaUnreachable
    case noModel
    case missingKey
    case http(Int, String)
    case cancelled

    func message(_ text: LauncherFeatureStrings) -> String {
        switch self {
        case .ollamaUnreachable: return text.aiOllamaUnreachable
        case .noModel: return text.aiNoModel
        case .missingKey: return text.aiNeedsKey
        case .http(let status, let detail):
            return detail.isEmpty ? "The AI service answered \(status)." : "\(detail) (\(status))"
        case .cancelled: return text.aiStopped
        }
    }
}

/// Streams one answer. Callbacks arrive on the main thread.
final class LauncherAIClient {
    static let shared = LauncherAIClient()

    private let anthropicSession = LauncherAIClient.makeSession()
    private let ollamaSession = LauncherAIClient.makeSession(delegate: OllamaNoRedirects())

    private static func makeSession(delegate: URLSessionDelegate? = nil) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        // A local model loading cold sends nothing for a while.
        configuration.timeoutIntervalForRequest = 300
        configuration.timeoutIntervalForResource = 600
        return URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
    }

    /// Ollama's installed local models, for commands and the settings picker.
    func ollamaModels(completion: @escaping (Result<[String], LauncherAIError>) -> Void) {
        var request = URLRequest(url: LauncherAIWire.ollamaBase.appendingPathComponent("api/tags"))
        // A busy Ollama can take several seconds to list its models.
        request.timeoutInterval = 15
        ollamaSession.dataTask(with: request) { data, response, _ in
            let result: Result<[String], LauncherAIError>
            if let data, (response as? HTTPURLResponse)?.statusCode == 200 {
                result = .success(LauncherAIWire.ollamaModels(data))
            } else {
                result = .failure(.ollamaUnreachable)
            }
            DispatchQueue.main.async { completion(result) }
        }.resume()
    }

    /// The model the person chose for the current provider, or the first
    /// one Ollama has.
    private func resolveModel(for provider: LauncherAIProvider,
                              completion: @escaping (Result<String, LauncherAIError>) -> Void) {
        switch provider {
        case .anthropic:
            guard LauncherKeychain.anthropicKey() != nil else { return completion(.failure(.missingKey)) }
            let saved = UserDefaults.standard.string(forKey: DefaultsKey.launcherAnthropicModel) ?? ""
            completion(.success(LauncherAIWire.anthropicModels.contains(saved)
                                ? saved : LauncherAIWire.defaultAnthropicModel))
        case .ollama:
            let saved = UserDefaults.standard.string(forKey: DefaultsKey.launcherOllamaModel) ?? ""
            ollamaModels { result in
                switch result {
                case .failure(let error): completion(.failure(error))
                case .success(let models):
                    if models.contains(saved) { return completion(.success(saved)) }
                    guard let first = models.first else { return completion(.failure(.noModel)) }
                    completion(.success(first))
                }
            }
        }
    }

    /// Streams the assistant's reply. Returns a handle that stops it.
    @discardableResult
    func stream(system: String?, messages: [LauncherAIMessage],
                onModel: @escaping (String) -> Void = { _ in },
                onText: @escaping (String) -> Void,
                onFinish: @escaping (LauncherAIError?) -> Void) -> LauncherAIStream {
        let handle = LauncherAIStream()
        // Capture the provider now: switching providers while the model is
        // being resolved must never send a local prompt to a remote one.
        let provider = LauncherAIProvider.current
        resolveModel(for: provider) { [weak self] result in
            guard let self, !handle.isCancelled else { return }
            switch result {
            case .failure(let error): onFinish(error)
            case .success(let model):
                onModel(model)
                let session = provider == .ollama ? self.ollamaSession : self.anthropicSession
                handle.task = Task {
                    let error = await Self.run(session: session, provider: provider, model: model,
                                               system: system, messages: messages, onText: onText)
                    await MainActor.run { onFinish(handle.isCancelled ? .cancelled : error) }
                }
            }
        }
        return handle
    }

    private static func run(session: URLSession, provider: LauncherAIProvider, model: String,
                            system: String?, messages: [LauncherAIMessage],
                            onText: @escaping (String) -> Void) async -> LauncherAIError? {
        var request: URLRequest
        switch provider {
        case .ollama:
            request = URLRequest(url: LauncherAIWire.ollamaBase.appendingPathComponent("api/chat"))
            request.httpBody = LauncherAIWire.ollamaChatBody(model: model, system: system, messages: messages)
        case .anthropic:
            guard let key = LauncherKeychain.anthropicKey() else { return .missingKey }
            request = URLRequest(url: LauncherAIWire.anthropicURL)
            request.setValue(key, forHTTPHeaderField: "x-api-key")
            request.setValue(LauncherAIWire.anthropicVersion, forHTTPHeaderField: "anthropic-version")
            request.httpBody = LauncherAIWire.anthropicBody(model: model, system: system, messages: messages)
        }
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        do {
            let (bytes, response) = try await session.bytes(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else {
                var body = Data()
                for try await byte in bytes {
                    body.append(byte)
                    if body.count > 4096 { break }
                }
                return .http(status, LauncherAIWire.errorDetail(body))
            }
            for try await line in bytes.lines {
                if Task.isCancelled { return .cancelled }
                let delta = provider == .ollama
                    ? LauncherAIWire.ollamaDelta(line) : LauncherAIWire.anthropicDelta(line)
                guard let delta else { continue }
                if let error = delta.error { return .http(status, error) }
                if !delta.text.isEmpty {
                    let text = delta.text
                    await MainActor.run { onText(text) }
                }
                if delta.done { break }
            }
            return nil
        } catch is CancellationError {
            return .cancelled
        } catch let error as URLError where error.code == .cancelled {
            return .cancelled
        } catch {
            return provider == .ollama ? .ollamaUnreachable : .http(0, error.localizedDescription)
        }
    }
}

final class OllamaNoRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

final class LauncherAIStream {
    fileprivate var task: Task<Void, Never>?
    private(set) var isCancelled = false

    func cancel() {
        isCancelled = true
        task?.cancel()
    }
}

/// The Anthropic key, in the login Keychain and nowhere else: never in
/// preferences, never in a settings backup.
enum LauncherKeychain {
    private static let service = "Bento Launcher Anthropic API Key"
    private static let account = "anthropic"

    static func anthropicKey() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data, let key = String(data: data, encoding: .utf8),
              !key.isEmpty else { return nil }
        return key
    }

    @discardableResult
    static func setAnthropicKey(_ key: String?) -> Bool {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let status = SecItemDelete(base as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { return false }
        guard let key = key?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else { return true }
        var item = base
        item[kSecValueData as String] = Data(key.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlocked
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }
}

/// One conversation in the launcher: the messages, the reply streaming in,
/// and what can be done with the last answer.
final class LauncherChatSession: ObservableObject {
    @Published private(set) var messages: [LauncherAIMessage] = []
    @Published private(set) var streaming = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var modelName: String?
    let system: String?
    /// For quick commands: the person's text is sent, but the transcript
    /// shows this short label in its place.
    private var displayOverride: [Int: String] = [:]
    private var stream: LauncherAIStream?
    private var generation = 0

    init(system: String? = nil) {
        self.system = system
    }

    func displayText(at index: Int) -> String {
        displayOverride[index] ?? messages[index].text
    }

    var lastAnswer: String? {
        messages.last(where: { $0.role == .assistant })?.text
    }

    func send(_ text: String, displayAs label: String? = nil) {
        stop()
        let current = generation
        errorMessage = nil
        modelName = nil
        if let label { displayOverride[messages.count] = label }
        messages.append(LauncherAIMessage(role: .user, text: text))
        let now = Date()
        if label == nil, let answer = CommandBarDates.clockAnswer(text, now: now) {
            messages.append(LauncherAIMessage(role: .assistant, text: answer.formatted + " · " + answer.detail))
            return
        }
        messages.append(LauncherAIMessage(role: .assistant, text: ""))
        streaming = true
        let answerIndex = messages.count - 1
        let history = Array(messages.dropLast())
        let timestamp = ISO8601DateFormatter()
        timestamp.timeZone = .current
        let clockContext = "Current local date and time: " + timestamp.string(from: now)
        stream = LauncherAIClient.shared.stream(
            system: [system, clockContext].compactMap { $0 }.joined(separator: "\n"), messages: history,
            onModel: { [weak self] model in
                guard let self, self.generation == current else { return }
                self.modelName = model
            },
            onText: { [weak self] piece in
                guard let self, self.generation == current else { return }
                self.messages[answerIndex].text += piece
            },
            onFinish: { [weak self] error in
                guard let self, self.generation == current else { return }
                self.streaming = false
                if let error, error != .cancelled || self.messages[answerIndex].text.isEmpty {
                    self.errorMessage = error.message(FeatureStrings.launcher(L10n.shared.language))
                }
                if self.messages.indices.contains(answerIndex), self.messages[answerIndex].text.isEmpty {
                    self.messages.remove(at: answerIndex)
                }
            })
    }

    #if BENTO_DEVELOPMENT
    /// Snapshot support: a finished conversation, without a network.
    func setTranscriptForSnapshot(_ transcript: [LauncherAIMessage], model: String) {
        messages = transcript
        modelName = model
    }
    #endif

    func stop() {
        generation &+= 1
        stream?.cancel()
        stream = nil
        guard streaming else { return }
        streaming = false
        if messages.last?.role == .assistant, messages.last?.text.isEmpty == true {
            messages.removeLast()
        }
    }

    var actions: [CommandBarService.RowAction] {
        guard !streaming, let answer = lastAnswer, !answer.isEmpty else { return [] }
        let text = FeatureStrings.launcher(L10n.shared.language)
        return [
            CommandBarService.RowAction(id: "paste", title: text.actionPaste,
                                        symbolName: "doc.on.clipboard") {
                LauncherActions.pasteText(answer)
            },
            CommandBarService.RowAction(id: "copy", title: text.actionCopy, symbolName: "doc.on.doc") {
                LauncherActions.copyText(answer)
            },
        ]
    }
}
