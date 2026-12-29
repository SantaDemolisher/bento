// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import Carbon.HIToolbox
import Combine

/// One thing a launcher command can push on top of the search: a list with
/// its own filter, a detail view, an AI chat, or a short form that asks for
/// a command's arguments one field at a time. Esc pops it.
final class LauncherPage: ObservableObject, Identifiable {
    enum Content {
        case list(LauncherListModel)
        case detail(LauncherDetailModel)
        case chat(LauncherChatSession)
        case form(LauncherFormModel)
    }

    let id = UUID()
    let title: String
    let icon: CommandBarEntry.Icon
    let content: Content
    /// What the field says while this page owns it.
    let placeholder: String

    init(title: String, icon: CommandBarEntry.Icon, placeholder: String, content: Content) {
        self.title = title
        self.icon = icon
        self.placeholder = placeholder
        self.content = content
    }

    static func list(_ title: String, icon: CommandBarEntry.Icon, placeholder: String? = nil,
                     model: LauncherListModel) -> LauncherPage {
        LauncherPage(title: title, icon: icon,
                     placeholder: placeholder ?? "Search \(title)…",
                     content: .list(model))
    }

    static func detail(_ title: String, icon: CommandBarEntry.Icon,
                       model: LauncherDetailModel) -> LauncherPage {
        LauncherPage(title: title, icon: icon, placeholder: "", content: .detail(model))
    }
}

/// A list page: rows that the field filters with the same ranking as the
/// root search, or rows a loader produces for the typed text (an online or
/// slow source), shown as they arrive.
final class LauncherListModel: ObservableObject {
    @Published private(set) var rows: [CommandBarEntry] = []
    @Published var selectedIndex = 0
    @Published private(set) var isLoading = false
    @Published var emptyMessage: String?
    /// What Return does on a row, said in the footer.
    var primaryActionTitle: String
    private var allRows: [CommandBarEntry]
    private let loader: ((String, @escaping ([CommandBarEntry], String?) -> Void) -> Void)?
    private var query = ""
    private var generation = 0

    /// A fixed list, filtered locally.
    init(rows: [CommandBarEntry], primaryActionTitle: String) {
        allRows = rows
        loader = nil
        self.primaryActionTitle = primaryActionTitle
        self.rows = rows
    }

    /// Rows produced for the typed text by `load`, which calls back once
    /// (from any thread). Typing again supersedes a pending load.
    init(primaryActionTitle: String,
         load: @escaping (String, @escaping ([CommandBarEntry], String?) -> Void) -> Void) {
        allRows = []
        loader = load
        self.primaryActionTitle = primaryActionTitle
    }

    /// A fixed list that takes time to read. Subsequent typing filters the snapshot.
    func loadRows(_ read: @escaping () -> [CommandBarEntry]) {
        isLoading = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let found = read()
            DispatchQueue.main.async {
                self?.replaceRows(found)
                self?.isLoading = false
            }
        }
    }

    func start() {
        if loader != nil { reload() }
    }

    func setQuery(_ text: String) {
        query = text
        if loader != nil {
            reload()
        } else {
            rows = LauncherListModel.filter(allRows, query: text)
            selectedIndex = 0
        }
    }

    func replaceRows(_ newRows: [CommandBarEntry]) {
        allRows = newRows
        rows = LauncherListModel.filter(newRows, query: query)
        selectedIndex = min(selectedIndex, max(rows.count - 1, 0))
    }

    private func reload() {
        guard let loader else { return }
        generation &+= 1
        let current = generation
        isLoading = true
        rows = []
        selectedIndex = 0
        loader(query) { [weak self] found, message in
            DispatchQueue.main.async {
                guard let self, self.generation == current else { return }
                self.isLoading = false
                self.emptyMessage = message
                self.rows = found
                self.selectedIndex = 0
            }
        }
    }

    var selectedEntry: CommandBarEntry? {
        rows.indices.contains(selectedIndex) ? rows[selectedIndex] : nil
    }

    func move(_ delta: Int) {
        guard !rows.isEmpty else { return }
        let next = (selectedIndex + delta) % rows.count
        selectedIndex = next < 0 ? next + rows.count : next
    }

    /// The root search's ranking over one list; the order is kept when the
    /// field is empty.
    static func filter(_ rows: [CommandBarEntry], query: String) -> [CommandBarEntry] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return rows }
        let candidates = rows.enumerated().map { index, entry in
            CommandBarCandidate(index: index, title: entry.matchTitle ?? entry.title,
                                keywords: entry.keywords + " " + entry.subtitle)
        }
        return CommandBarSearch.rankedIndexes(candidates: candidates, matching: trimmed).map { rows[$0] }
    }
}

/// A detail page: a title, a body that can grow as it streams, optional
/// metadata lines, and the actions that apply to the body.
final class LauncherDetailModel: ObservableObject {
    @Published var body: String
    @Published var metadata: [(label: String, value: String)]
    @Published var isLoading: Bool
    @Published var monospaced: Bool
    @Published var icon: CommandBarEntry.Icon?
    /// Return runs the first; ⌘K lists all of them.
    var actions: [CommandBarService.RowAction]

    init(body: String = "", metadata: [(label: String, value: String)] = [], isLoading: Bool = false,
         monospaced: Bool = false, icon: CommandBarEntry.Icon? = nil,
         actions: [CommandBarService.RowAction] = []) {
        self.body = body
        self.metadata = metadata
        self.isLoading = isLoading
        self.monospaced = monospaced
        self.icon = icon
        self.actions = actions
    }
}

/// A short form: one field at a time in the bar's own text field, Return to
/// go on, the last Return submits. Optional fields may be left empty.
final class LauncherFormModel: ObservableObject {
    struct Field: Equatable {
        let placeholder: String
        let isOptional: Bool
        let isSecure: Bool

        init(placeholder: String, isOptional: Bool = false, isSecure: Bool = false) {
            self.placeholder = placeholder
            self.isOptional = isOptional
            self.isSecure = isSecure
        }
    }

    let fields: [Field]
    @Published private(set) var index = 0
    @Published private(set) var values: [String]
    let submit: ([String]) -> Void

    init(fields: [Field], submit: @escaping ([String]) -> Void) {
        self.fields = fields
        values = Array(repeating: "", count: fields.count)
        self.submit = submit
    }

    var current: Field? { fields.indices.contains(index) ? fields[index] : nil }

    func setValue(_ text: String) {
        guard values.indices.contains(index) else { return }
        values[index] = text
    }

    /// Moves on, or submits after the last field. Returns the text the field
    /// should show next, or nil when the form is done or refused.
    enum Step: Equatable { case next(String), done, refused }

    func advance() -> Step {
        guard let field = current else { return .refused }
        let value = values[index].trimmingCharacters(in: .whitespaces)
        if value.isEmpty, !field.isOptional { return .refused }
        if index + 1 < fields.count {
            index += 1
            return .next(values[index])
        }
        submit(values)
        return .done
    }

    func goBack() -> String? {
        guard index > 0 else { return nil }
        index -= 1
        return values[index]
    }
}

/// The stack of pushed pages. The bar's field and keys belong to the page on
/// top while there is one; the search underneath keeps its query for when
/// the last page pops.
final class LauncherNavigator: ObservableObject {
    static let shared = LauncherNavigator()

    @Published private(set) var stack: [LauncherPage] = [] { didSet { followChat() } }
    @Published var actionsOpen = false
    @Published var actionIndex = 0
    private(set) var savedQuery = ""
    private var pageQueries: [UUID: String] = [:]
    private var chatChanges: AnyCancellable?

    /// The footer and the action list belong to the page on top, and a chat's
    /// actions change when its answer ends and again when other models are found.
    private func followChat() {
        guard case .chat(let session)? = top?.content else { return chatChanges = nil }
        chatChanges = session.$streaming.combineLatest(session.$alternatives).dropFirst()
            .sink { [weak self] _ in self?.objectWillChange.send() }
    }

    var top: LauncherPage? { stack.last }

    private var service: CommandBarService { CommandBarService.shared }

    func push(_ page: LauncherPage, query: String = "") {
        if stack.isEmpty {
            savedQuery = service.query
        } else if let top {
            pageQueries[top.id] = service.query
        }
        actionsOpen = false
        stack.append(page)
        service.enterPageMode()
        switch page.content {
        case .chat(let session):
            // The prompt goes to the conversation, not into the field.
            service.query = ""
            if !query.isEmpty { session.send(query) }
        case .list(let model):
            // Setting the field reaches the list through `queryChanged`; an
            // unchanged field would not, so the list is asked directly.
            if service.query == query { model.setQuery(query) } else { service.query = query }
        case .detail, .form:
            service.query = query
        }
        service.refreshPanelLayout()
    }

    func pop() {
        if actionsOpen {
            actionsOpen = false
            return
        }
        if case .form(let form)? = top?.content, let previous = form.goBack() {
            service.query = previous
            return
        }
        removeTopPage()
    }

    private func removeTopPage() {
        guard let popped = stack.popLast() else { return }
        if case .chat(let session) = popped.content { session.stop() }
        pageQueries[popped.id] = nil
        if let top {
            service.query = pageQueries[top.id] ?? ""
        } else {
            service.leavePageMode(restoring: savedQuery)
        }
        service.refreshPanelLayout()
    }

    func reset() {
        for page in stack {
            if case .chat(let session) = page.content { session.stop() }
        }
        stack = []
        savedQuery = ""
        pageQueries = [:]
        actionsOpen = false
    }

    func queryChanged(_ text: String) {
        guard let top else { return }
        switch top.content {
        case .list(let model): model.setQuery(text)
        case .form(let model): model.setValue(text)
        case .chat, .detail: break
        }
    }

    // MARK: - Actions on the page

    var pageActions: [CommandBarService.RowAction] {
        guard let top else { return [] }
        switch top.content {
        case .detail(let model): return model.actions
        case .chat(let session): return session.actions
        case .list(let model):
            guard let entry = model.selectedEntry else { return [] }
            return LauncherRowActions.actions(for: entry)
        case .form: return []
        }
    }

    var primaryActionTitle: String? {
        guard let top else { return nil }
        let text = FeatureStrings.launcher(L10n.shared.language)
        switch top.content {
        case .list(let model): return model.selectedEntry == nil ? nil : model.primaryActionTitle
        case .detail(let model): return model.actions.first?.title
        case .chat(let session): return pasteOnReturn(session)?.title ?? text.primarySend
        case .form(let model):
            return model.index + 1 < model.fields.count ? "Next" : text.primarySubmit
        }
    }

    /// An empty Return on a finished answer pastes it, the way the quick AI
    /// commands do. It never asks another model.
    private func pasteOnReturn(_ session: LauncherChatSession) -> CommandBarService.RowAction? {
        guard service.query.allSatisfy(\.isWhitespace) else { return nil }
        return session.actions.first { $0.id == "paste" }
    }

    func openActions() {
        guard !pageActions.isEmpty else { return }
        actionIndex = 0
        actionsOpen = true
    }

    /// Return on the page.
    func activate() {
        if actionsOpen {
            let actions = pageActions
            guard actions.indices.contains(actionIndex) else { return }
            actionsOpen = false
            actions[actionIndex].run()
            return
        }
        guard let top else { return }
        switch top.content {
        case .list(let model):
            guard let entry = model.selectedEntry else { NSSound.beep(); return }
            service.runFromPage(entry)
        case .detail(let model):
            model.actions.first?.run()
        case .chat(let session):
            let text = service.query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else {
                pasteOnReturn(session)?.run()
                return
            }
            service.query = ""
            session.send(text)
        case .form(let model):
            switch model.advance() {
            case .next(let text): service.query = text
            case .done:
                if self.top === top { removeTopPage() }
            case .refused: NSSound.beep()
            }
        }
    }

    /// Keys while a page is on top. Returns true when handled.
    func handleKey(_ event: NSEvent) -> Bool {
        guard let top else { return false }
        let modifiers = event.modifierFlags.intersection([.command, .option, .shift, .control])
        let keyCode = Int(event.keyCode)
        if modifiers == [.command], event.charactersIgnoringModifiers?.lowercased() == "k" {
            actionsOpen ? (actionsOpen = false) : openActions()
            return true
        }
        if modifiers == [.command], event.charactersIgnoringModifiers?.lowercased() == "c",
           service.query.isEmpty, let copy = pageActions.first(where: { $0.id == "copy" }) {
            copy.run()
            return true
        }
        switch keyCode {
        case kVK_Escape:
            pop()
            return true
        case kVK_Return, kVK_ANSI_KeypadEnter:
            if modifiers.contains(.command), let second = secondaryAction() {
                second.run()
                return true
            }
            activate()
            return true
        case kVK_UpArrow, kVK_DownArrow:
            let delta = keyCode == kVK_UpArrow ? -1 : 1
            if actionsOpen {
                let count = pageActions.count
                guard count > 0 else { return true }
                actionIndex = ((actionIndex + delta) % count + count) % count
                return true
            }
            if case .list(let model) = top.content { model.move(delta) }
            return true
        case kVK_Tab:
            if case .form = top.content {
                activate()
                return true
            }
            return true
        default:
            if modifiers == [.control], let key = event.charactersIgnoringModifiers?.lowercased(),
               key == "n" || key == "p" {
                if case .list(let model) = top.content { model.move(key == "n" ? 1 : -1) }
                return true
            }
            if actionsOpen, modifiers.isEmpty { actionsOpen = false }
            return false
        }
    }

    private func secondaryAction() -> CommandBarService.RowAction? {
        let actions = pageActions
        if case .chat? = top?.content { return actions.first(where: { $0.id == "copy" }) }
        return actions.count > 1 ? actions[1] : nil
    }

    // MARK: - Developer hook

    func handleDevCommand(verb: String, argument: String) {
        switch verb {
        case "push-ai":
            LauncherAICommands.openChat(prompt: argument)
        case "page-down":
            if case .list(let model)? = top?.content { model.move(1) }
        case "page-actions":
            openActions()
        case "chat-dump":
            guard case .chat(let session)? = top?.content, !argument.isEmpty else { return }
            let transcript = session.messages.map { "[\($0.role.rawValue)] \($0.text)" }
                + ["[model] \(session.modelName ?? "-")", "[streaming] \(session.streaming)",
                   "[error] \(session.errorMessage ?? "-")"]
            try? transcript.joined(separator: "\n").write(toFile: argument, atomically: true, encoding: .utf8)
        default:
            break
        }
    }
}
