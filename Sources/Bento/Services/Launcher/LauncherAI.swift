// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation
import Security

/// What an answer is to the text it was asked about.
enum LauncherAITask {
    /// Ask AI: a conversation.
    case chat
    /// Shorter than the text: a summary, an explanation.
    case digest
    /// The whole text again, corrected or reworded.
    case edit
    /// The same in the selection toolbar's window, which never left this Mac until 3.7.1.
    case rewrite

    var returnsWholeText: Bool { self == .edit || self == .rewrite }
}

/// Bento's AI: Apple's model or a local Ollama one, both on this Mac, or
/// Claude through Anthropic's Messages API with the person's own key.
enum LauncherAIProvider: String, CaseIterable, Identifiable {
    case automatic, apple, ollama, anthropic

    var id: String { rawValue }

    /// The person's choice. Until 3.7.1 it covered Ask AI and the launcher's
    /// commands. The commands now start at Automatic, on this Mac, except where
    /// Claude was chosen and Apple's model can't take over: there Claude keeps
    /// them. Nothing saved means nobody chose, but a saved Ollama model does
    /// count: Ollama was the default then, and people picked a model without
    /// touching the provider.
    static func saved(for task: LauncherAITask, in defaults: UserDefaults = .standard,
                      knowsApple: Bool = AppleModel.isKnown,
                      appleProblem: @autoclosure () -> AppleModel.Problem? = AppleModel.problem) -> Self {
        func text(_ key: String) -> String { defaults.string(forKey: key) ?? "" }
        var choice = Self(rawValue: text(DefaultsKey.launcherAIProvider))
            ?? (text(DefaultsKey.launcherOllamaModel).isEmpty ? .automatic : .ollama)
        if task != .chat {
            let writing = Self(rawValue: text(DefaultsKey.launcherAIWritingProvider)) ?? .automatic
            let keepsClaude = writing == .automatic && choice == .anthropic && task != .rewrite
                && [.unsupported, .off].contains(appleProblem())
            if !keepsClaude { choice = writing }
        }
        return choices(knowsApple: knowsApple).contains(choice) ? choice : .ollama
    }

    /// Chosen in Settings, for everything.
    static func save(_ choice: Self, in defaults: UserDefaults = .standard) {
        defaults.set(choice.rawValue, forKey: DefaultsKey.launcherAIProvider)
        defaults.set(choice.rawValue, forKey: DefaultsKey.launcherAIWritingProvider)
    }

    static func choices(knowsApple: Bool = AppleModel.isKnown) -> [Self] {
        knowsApple ? allCases : [.ollama, .anthropic]
    }

    /// Automatic is Apple's model when it can answer, else Ollama. Never Claude.
    func resolved(appleProblem: @autoclosure () -> AppleModel.Problem? = AppleModel.problem) -> Self {
        self == .automatic ? (appleProblem() == nil ? .apple : .ollama) : self
    }

    var title: String {
        switch self {
        case .automatic: return "Automatic"
        case .apple: return "Apple"
        case .ollama: return "Ollama"
        case .anthropic: return "Claude"
        }
    }

    /// Who answers, and whether the text leaves this Mac.
    var label: String { title + (self == .anthropic ? ", sent to Anthropic" : ", on this Mac") }
}

enum LauncherAIError: Error, Equatable {
    case apple(AppleModel.Problem)
    case noAnswer
    case ollamaUnreachable
    case noModel
    case missingKey
    case http(Int, String)
    case cancelled

    func message(_ text: LauncherFeatureStrings) -> String {
        switch self {
        case .apple(let problem): return problem.rawValue
        case .noAnswer: return text.aiNoAnswer
        case .ollamaUnreachable: return text.aiOllamaUnreachable
        case .noModel: return text.aiNoModel
        case .missingKey: return text.aiNeedsKey
        case .http(let status, let detail):
            if detail.isEmpty { return "The AI service answered \(status)." }
            return status == 200 ? detail : "\(detail) (\(status))"
        case .cancelled: return text.aiStopped
        }
    }
}

/// Streams one answer, each time all of it so far. Callbacks arrive on the
/// main thread.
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

    /// The other models that could answer: Apple's when it is on, Ollama with a
    /// model, Claude with a key. Only this Mac is asked, and never for the key.
    func alternatives(to provider: LauncherAIProvider, completion: @escaping ([LauncherAIProvider]) -> Void) {
        ollamaModels { result in
            DispatchQueue.global(qos: .userInitiated).async {
                let ready = LauncherAIProvider.allCases.filter { other in
                    switch other {
                    case .automatic, provider: return false
                    case .apple: return AppleModel.problem == nil
                    case .ollama: return (try? result.get().isEmpty) == false
                    case .anthropic: return LauncherKeychain.hasAnthropicKey
                    }
                }
                DispatchQueue.main.async { completion(ready) }
            }
        }
    }

    /// The model the person chose for a provider, or the first one Ollama has.
    private func resolveModel(for provider: LauncherAIProvider, task: LauncherAITask,
                              completion: @escaping (Result<String, LauncherAIError>) -> Void) {
        switch provider {
        case .automatic, .apple: completion(.success(""))
        case .anthropic:
            guard LauncherKeychain.hasAnthropicKey else { return completion(.failure(.missingKey)) }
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
                    // Rewrite has always preferred this one to the quickest.
                    guard let first = models.first(where: { task == .rewrite && $0 == "gemma4:12b" }) ?? models.first
                    else { return completion(.failure(.noModel)) }
                    completion(.success(first))
                }
            }
        }
    }

    /// Streams the assistant's reply. Returns a handle that stops it.
    @discardableResult
    func stream(with choice: LauncherAIProvider, task: LauncherAITask, system: String, messages: [LauncherAIMessage],
                onModel: @escaping (String) -> Void = { _ in },
                onText: @escaping (String) -> Void,
                onFinish: @escaping (LauncherAIError?) -> Void) -> LauncherAIStream {
        let handle = LauncherAIStream()
        // Decided now: another choice in Settings while the model is being
        // found must never send a local prompt to a remote one.
        let problem = AppleModel.problem
        let provider = choice.resolved(appleProblem: problem)
        resolveModel(for: provider, task: task) { [weak self] result in
            guard let self, !handle.isCancelled else { return }
            switch result {
            case .failure(let error):
                // Without Ollama either, turning Apple's model on is the simplest way out.
                if choice == .automatic, let problem, problem != .unsupported { return onFinish(.apple(problem)) }
                onFinish(error)
            case .success(let model):
                if !model.isEmpty { onModel(model) }
                let session = provider == .ollama ? self.ollamaSession : self.anthropicSession
                handle.task = Task {
                    let error = provider == .apple
                        ? await AppleModel.stream(task, system: system, messages: messages, onText: onText)
                        : await Self.run(session: session, provider: provider, model: model,
                                         system: system, messages: messages, onText: onText)
                    await MainActor.run { onFinish(handle.isCancelled ? .cancelled : error) }
                }
            }
        }
        return handle
    }

    private static func run(session: URLSession, provider: LauncherAIProvider, model: String,
                            system: String, messages: [LauncherAIMessage],
                            onText: @escaping (String) -> Void) async -> LauncherAIError? {
        var request: URLRequest
        if provider == .ollama {
            request = URLRequest(url: LauncherAIWire.ollamaBase.appendingPathComponent("api/chat"))
            request.httpBody = LauncherAIWire.ollamaChatBody(model: model, system: system, messages: messages)
        } else {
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
            var answer = ""
            for try await line in bytes.lines {
                if Task.isCancelled { return .cancelled }
                let delta = provider == .ollama
                    ? LauncherAIWire.ollamaDelta(line) : LauncherAIWire.anthropicDelta(line)
                guard let delta else { continue }
                if let error = delta.error { return .http(status, error) }
                if !delta.text.isEmpty {
                    answer += delta.text
                    let text = answer
                    await MainActor.run { onText(text) }
                }
                if delta.done { return nil }
            }
            // The connection ended before the answer did.
            return .http(status, LauncherAIWire.cutOff)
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

    /// Whether a key is saved, without reading it, so macOS never asks to.
    static var hasAnthropicKey: Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }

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

/// One conversation: the messages, the reply streaming in, and what can be
/// done with the last answer. The launcher's pages and the selection toolbar's
/// Rewrite window both use it.
final class LauncherChatSession: ObservableObject {
    @Published private(set) var messages: [LauncherAIMessage] = []
    @Published private(set) var streaming = false
    @Published private(set) var failure: LauncherAIError?
    /// The other models that are set up, known once an answer has ended.
    @Published private(set) var alternatives: [LauncherAIProvider] = []
    /// Who answers, and whether the text leaves this Mac.
    @Published private(set) var modelName: String?
    let system: String
    let task: LauncherAITask
    /// Spaces and line breaks around the selection, which the answer goes back between.
    let margins: (before: String, after: String)
    /// The answer that starting over took off the page. An attempt that fails brings it back.
    private(set) var earlierAnswer: String?
    /// Another model on this Mac, picked for this conversation.
    private var picked: LauncherAIProvider?
    /// The text looks like a password or key, so Claude is not offered.
    private let holdsSecret: Bool
    /// For quick commands: the person's text is sent, but the transcript
    /// shows this short label in its place.
    private var displayOverride: [Int: String] = [:]
    private var stream: LauncherAIStream?
    private var generation = 0

    init(system: String = "", task: LauncherAITask = .chat, holdsSecret: Bool = false,
         margins: (before: String, after: String) = ("", "")) {
        self.system = system
        self.task = task
        self.holdsSecret = holdsSecret
        self.margins = margins
    }

    deinit { stream?.cancel() }

    func displayText(at index: Int) -> String {
        displayOverride[index] ?? messages[index].text
    }

    var lastAnswer: String? {
        messages.last?.role == .assistant ? messages.last?.text : nil
    }

    /// The last answer once it is whole. Small models end lines with two
    /// spaces, Markdown's line break, which other apps have no use for.
    var finishedAnswer: String? {
        guard !streaming, failure == nil else { return nil }
        return lastAnswer?.replacingOccurrences(of: "[ \\t]+(?=\\n|$)", with: "", options: .regularExpression)
    }

    /// Read again each time, so a choice made in Settings meanwhile counts. It
    /// never takes a secret kept on this Mac to Claude.
    private var next: LauncherAIProvider {
        let choice = picked ?? .saved(for: task)
        return holdsSecret && choice == .anthropic ? .automatic : choice
    }

    /// Who answers or did. Once done, Claude instead if the next text would go there.
    var destination: String {
        let coming = next.resolved().label
        guard let modelName, streaming || next != .anthropic || modelName.hasPrefix(coming) else { return coming }
        return modelName
    }

    var errorMessage: String? { failure?.message(FeatureStrings.launcher(L10n.shared.language)) }

    func send(_ text: String, displayAs label: String? = nil) {
        stop()
        failure = nil
        modelName = nil
        if let label { displayOverride[messages.count] = label }
        messages.append(LauncherAIMessage(role: .user, text: text))
        if label == nil, let answer = CommandBarDates.clockAnswer(text, now: Date()) {
            messages.append(LauncherAIMessage(role: .assistant, text: answer.formatted + " · " + answer.detail))
            return
        }
        ask(next)
    }

    /// Asks for the last answer again. Claude is asked for this one only, so
    /// what follows stays on this Mac if the conversation was there.
    private func retry(with choice: LauncherAIProvider) {
        guard alternatives.contains(choice) else { return }
        earlierAnswer = finishedAnswer ?? earlierAnswer
        stop()
        if messages.last?.role == .assistant { messages.removeLast() }
        if choice != .anthropic { picked = choice }
        ask(choice)
    }

    private func ask(_ choice: LauncherAIProvider) {
        let current = generation
        let target = choice.resolved()
        failure = nil
        modelName = target.label
        let history = messages
        let answerIndex = messages.count
        messages.append(LauncherAIMessage(role: .assistant, text: ""))
        streaming = true
        let timestamp = ISO8601DateFormatter()
        timestamp.timeZone = .current
        stream = LauncherAIClient.shared.stream(
            with: choice, task: task,
            system: system + "\nCurrent local date and time: " + timestamp.string(from: Date()), messages: history,
            onModel: { [weak self] model in
                guard let self, self.generation == current else { return }
                self.modelName = target.label + " · " + model
            },
            onText: { [weak self] text in
                guard let self, self.generation == current else { return }
                self.messages[answerIndex].text = text
            },
            onFinish: { [weak self] error in
                guard let self, self.generation == current else { return }
                self.streaming = false
                if error == nil, self.task != .chat {
                    self.messages[answerIndex].text = LauncherAICommands.withoutWrapping(
                        self.messages[answerIndex].text, asked: history.last?.text ?? "")
                }
                let isEmpty = self.messages[answerIndex].text.isEmpty
                self.failure = error ?? (isEmpty ? .noAnswer : nil)
                if case .apple = error { self.modelName = LauncherAIProvider.apple.label }
                if isEmpty { self.messages.remove(at: answerIndex) }
                LauncherAIClient.shared.alternatives(to: target) { [weak self] ready in
                    guard let self, self.generation == current else { return }
                    self.alternatives = ready.filter { $0 != .anthropic || !self.holdsSecret }
                }
            })
    }

    /// Ends the answer that is streaming in. What came of it stays to be read,
    /// but is not offered as an answer.
    func stop() {
        generation &+= 1
        alternatives = []
        stream?.cancel()
        stream = nil
        guard streaming else { return }
        streaming = false
        failure = .cancelled
        if lastAnswer?.isEmpty == true { messages.removeLast() }
    }

    /// A new conversation in the same window.
    func startOver() {
        earlierAnswer = finishedAnswer ?? earlierAnswer
        stop()
        messages = []
        displayOverride = [:]
    }

    /// The first pastes and the second copies, for Return and ⌘Return.
    var actions: [CommandBarService.RowAction] {
        guard let answer = finishedAnswer, !answer.isEmpty else { return otherWays }
        let text = FeatureStrings.launcher(L10n.shared.language)
        return [
            CommandBarService.RowAction(id: "paste", title: text.actionPaste,
                                        symbolName: "doc.on.clipboard") { [margins] in
                LauncherActions.pasteText(margins.before + answer + margins.after)
            },
            CommandBarService.RowAction(id: "copy", title: text.actionCopy, symbolName: "doc.on.doc") {
                LauncherActions.copyText(answer)
            },
        ] + otherWays
    }

    /// Another model for the same question, and the way to turn Apple's on.
    /// These only run when picked by name, never from a key.
    var otherWays: [CommandBarService.RowAction] {
        guard !streaming else { return [] }
        let text = FeatureStrings.launcher(L10n.shared.language)
        let settings = failure == .apple(.off)
            ? [CommandBarService.RowAction(id: "settings", title: text.aiOpenAppleSettings, symbolName: "gear") {
                LauncherActions.open(AppleModel.settingsURL)
            }] : []
        return settings + alternatives.map { choice in
            CommandBarService.RowAction(
                id: "retry." + choice.rawValue,
                title: String(format: choice == .anthropic ? text.aiRetryRemoteFormat : text.aiRetryFormat, choice.title),
                symbolName: choice == .anthropic ? "cloud" : "arrow.clockwise") { [weak self] in
                self?.retry(with: choice)
            }
        }
    }
}
