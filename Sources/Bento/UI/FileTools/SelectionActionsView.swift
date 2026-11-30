// SPDX-License-Identifier: GPL-3.0-or-later

import CoreServices
import NaturalLanguage
import SwiftUI
import Translation

struct SelectionToolbar: View {
    let actions: [SelectionAction]
    let onAction: (SelectionAction) -> Void

    static func availableActions(for text: String, hidden: Set<SelectionAction> = []) -> [SelectionAction] {
        SelectionAction.allCases.filter {
            guard !hidden.contains($0) else { return false }
            switch $0 {
            case .openLink: return BrowserRules.webURL(text) != nil
            case .define: return text.count <= 80
            case .translate, .rewrite: return text.count <= 12_000
            default: return true
            }
        }
    }

    // Bento: polish — the toolbar floats over another app in a panel that
    // never becomes key, where AppKit tooltips do not appear. The hovered
    // action names itself in a caption above the bar instead; the space it
    // uses is transparent (clicks pass through) until something is hovered.
    @State private var hovered: SelectionAction?

    var body: some View {
        VStack(spacing: 4) {
            Text(hovered?.title ?? " ")
                .font(.system(size: 11, weight: .medium))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(.regularMaterial, in: Capsule())
                .overlay { Capsule().strokeBorder(.primary.opacity(0.12)) }
                .opacity(hovered == nil ? 0 : 1)
                .animation(.easeOut(duration: 0.12), value: hovered)
                .accessibilityHidden(true)
            bar
        }
        .padding(.horizontal, 4)
        .fixedSize()
    }

    private var bar: some View {
        HStack(spacing: 2) {
            ForEach(actions) { action in
                Button(action.title, systemImage: action.symbol) { onAction(action) }
                    .labelStyle(.iconOnly)
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: 34, height: 30)
                    .background {
                        RoundedRectangle(cornerRadius: 7)
                            .fill(Color.primary.opacity(hovered == action ? 0.1 : 0))
                    }
                    .contentShape(Rectangle())
                    .buttonStyle(.plain)
                    .onHover { inside in
                        if inside { hovered = action } else if hovered == action { hovered = nil }
                    }
                    .help(action.title)
                    .accessibilityLabel(action.title)
            }
        }
        .padding(6)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 13))
        .overlay {
            RoundedRectangle(cornerRadius: 13).strokeBorder(.primary.opacity(0.12))
                .allowsHitTesting(false)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Selection Actions")
    }
}

final class SelectionResultController {
    static let shared = SelectionResultController()
    private let window = BentoUtilityWindow()

    func show(_ action: SelectionAction, text: String) {
        window.close()
        window.show(action.title, size: CGSize(width: 575, height: 400)) {
            SelectionResultView(action: action, text: text)
        }
    }

    func close() { window.close() }
}

struct SelectionResultView: View {
    let action: SelectionAction
    let text: String
    var snapshot = false

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Label(action.title, systemImage: action.symbol).font(.title2.weight(.semibold))
            Divider()
            switch action {
            case .count:
                count
            case .define:
                dictionary
            case .translate:
                if #available(macOS 15.0, *) {
                    TranslationResultView(text: text, snapshot: snapshot)
                } else {
                    Text("Translation requires macOS 15 or later.")
                    Spacer()
                }
            case .rewrite:
                RewriteResultView(text: text, snapshot: snapshot)
            default:
                EmptyView()
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var count: some View {
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = text
        let words = tokenizer.tokens(for: text.startIndex..<text.endIndex).count
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 22) {
                countLabel(words, "Words")
                countLabel(text.count, "Characters")
                countLabel(text.components(separatedBy: .newlines).count, "Lines")
            }
            TextEditor(text: .constant(text)).font(.body)
        }
    }

    private func countLabel(_ value: Int, _ title: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value.formatted()).font(.title.monospacedDigit())
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var dictionary: some View {
        let range = CFRange(location: 0, length: text.utf16.count)
        let definition = DCSCopyTextDefinition(nil, text as CFString, range)?.takeRetainedValue() as String?
        return ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text(text).font(.headline)
                Text(definition ?? "No definition was found in your local dictionaries.")
                    .textSelection(.enabled)
                    .foregroundStyle(definition == nil ? .secondary : .primary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct RewriteResultView: View {
    let text: String
    let snapshot: Bool

    @State private var models: [String] = []
    @State private var model = ""
    @State private var style = LocalRewrite.Style.clarity
    @State private var result = ""
    @State private var error: String?
    @State private var busy = false
    @State private var job: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Picker("Model", selection: $model) {
                    if models.isEmpty { Text("No Models").tag("") }
                    ForEach(models, id: \.self) { Text($0).tag($0) }
                }
                Picker("Style", selection: $style) {
                    ForEach(LocalRewrite.Style.allCases) { Text($0.rawValue).tag($0) }
                }
            }
            .disabled(busy)
            Text(result.isEmpty ? "Original Selection" : "Rewrite").font(.caption).foregroundStyle(.secondary)
            ScrollView {
                Text(result.isEmpty ? text : result)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 7))
            if let error { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
            HStack {
                Label("Ollama on this Mac", systemImage: "lock").font(.caption).foregroundStyle(.secondary)
                Spacer()
                if busy {
                    ProgressView().controlSize(.small)
                    Button("Stop") { job?.cancel() }
                } else {
                    if models.isEmpty || error != nil { Button("Reload Models", action: loadModels) }
                    if !result.isEmpty { Button("Copy") { SelectionActionsService.copy(result) } }
                    Button("Rewrite", action: rewrite)
                        .buttonStyle(.borderedProminent)
                        .disabled(model.isEmpty || text.count > 12_000)
                }
            }
        }
        .onAppear {
            if snapshot {
                models = ["gemma4:12b"]
                model = "gemma4:12b"
                result = "The release checklist is ready for final review."
            } else {
                loadModels()
            }
        }
        .onDisappear { job?.cancel() }
    }

    private func loadModels() {
        start {
            models = try await LocalRewrite.models()
            model = models.contains(model) ? model : (models.first { $0 == "gemma4:12b" } ?? models.first ?? "")
            if models.isEmpty { error = LocalRewrite.noLocalModelMessage }
        }
    }

    private func rewrite() {
        start { result = try await LocalRewrite.rewrite(text, style: style, model: model) }
    }

    private func start(_ action: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        error = nil
        job = Task { @MainActor in
            defer { busy = false; job = nil }
            do {
                try await action()
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }
}

@available(macOS 15.0, *)
private struct TranslationResultView: View {
    let text: String
    let snapshot: Bool
    @AppStorage(DefaultsKey.selectionTranslationLanguage) private var target = "en"
    @State private var configuration: TranslationSession.Configuration?
    @State private var translation = ""
    @State private var error: String?
    @State private var busy = false

    static let languages = [("en", "English"), ("es", "Spanish"), ("fr", "French"), ("de", "German"),
                            ("it", "Italian"), ("pt", "Portuguese"), ("ja", "Japanese"), ("ko", "Korean"),
                            ("zh-Hans", "Chinese (Simplified)"), ("hi", "Hindi")]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ScrollView {
                Text(translation.isEmpty ? text : translation)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 7))
            if let error { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
            HStack {
                Picker("Translate To", selection: $target) {
                    ForEach(Self.languages, id: \.0) { code, name in Text(name).tag(code) }
                }
                .fixedSize()
                .disabled(busy)
                Spacer()
                if !translation.isEmpty { Button("Copy") { SelectionActionsService.copy(translation) } }
                if busy { ProgressView().controlSize(.small) }
                Button("Translate") {
                    busy = true
                    error = nil
                    let language = Locale.Language(identifier: target)
                    if configuration?.target == language {
                        configuration?.invalidate()
                    } else {
                        configuration = .init(target: language)
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(busy)
            }
        }
        .onAppear { if snapshot { translation = "The release checklist is ready for review." } }
        .translationTask(configuration) { session in
            do {
                let translated = try await session.translate(text)
                await MainActor.run { translation = translated.targetText; busy = false }
            } catch {
                await MainActor.run {
                    self.error = error.localizedDescription
                    busy = false
                }
            }
        }
    }
}

struct SelectionActionsSettings: View {
    @ObservedObject private var permissions = Permissions.shared
    @AppStorage(DefaultsKey.selectionActionsEnabled) private var enabled = false
    @AppStorage(DefaultsKey.selectionActionsHidden) private var hiddenActions = ""
    @AppStorage(DefaultsKey.selectionActionsExcludedApps) private var excludedApps = ""

    private var excludedBundleIDs: [String] {
        excludedApps.split(separator: ",").map(String.init)
    }

    var body: some View {
        Form {
            Section("Selection Toolbar") {
                Toggle("Show actions after selecting text", isOn: $enabled)
                    .onChange(of: enabled) { _, _ in
                        if enabled && !permissions.accessibility { permissions.requestAccessibility() }
                        SelectionActionsService.shared.syncWithPreferences()
                    }
                Text("Select text with a drag, double-click, or Shift-arrow. Bento reads the selection through Accessibility.")
                    .font(.caption).foregroundStyle(.secondary)
                if enabled && !permissions.accessibility {
                    Button("Allow Accessibility…", action: permissions.requestAccessibility)
                }
            }
            Section("Actions") {
                ForEach(SelectionAction.allCases) { action in
                    Toggle(isOn: actionVisibility(action)) {
                        Label(action.title, systemImage: action.symbol)
                    }
                }
            }
            Section {
                AppBundleList(title: "Excluded Apps", caption: "The selection toolbar stays hidden in these apps.",
                              addTitle: "Add App", removeLabel: "Remove Exclusion", bundleIDs: excludedBundleIDs,
                              reachesEveryApp: true, onAdd: { id in
                                  let ids = Set(excludedBundleIDs + [id])
                                  excludedApps = ids.sorted().joined(separator: ",")
                              }, onRemove: { id in
                                  excludedApps = excludedBundleIDs.filter { $0 != id }.joined(separator: ",")
                              })
            }
        }
        .formStyle(.grouped)
    }

    private func actionVisibility(_ action: SelectionAction) -> Binding<Bool> {
        Binding {
            !hiddenActions.split(separator: ",").contains(Substring(action.rawValue))
        } set: { visible in
            var hidden = Set(hiddenActions.split(separator: ",").map(String.init))
            if visible { hidden.remove(action.rawValue) }
            else { hidden.insert(action.rawValue) }
            hiddenActions = hidden.sorted().joined(separator: ",")
        }
    }
}
