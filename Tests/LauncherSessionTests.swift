// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation
import Contacts

enum LauncherSessionTests {
    final class CommandBarService {
        struct RowAction {
            let id: String
            let title: String
            let symbolName: String
            let run: () -> Void
        }

        static let shared = CommandBarService()
        var query = "" {
            didSet { if query != oldValue { LauncherNavigator.shared.queryChanged(query) } }
        }
        func enterPageMode() {}
        func leavePageMode(restoring savedQuery: String) { query = savedQuery }
        func refreshPanelLayout() {}
        func runFromPage(_ entry: CommandBarEntry) { entry.run(nil) }
    }

    enum LauncherRowActions {
        static func actions(for entry: CommandBarEntry) -> [CommandBarService.RowAction] { [] }
    }
    enum LauncherActions {
        static var pasted: [String] = []
        static var opened: [URL] = []
        static func pasteText(_ text: String) { pasted.append(text) }
        static func copyText(_ text: String) {}
        static func open(_ url: URL) { opened.append(url) }
    }
    enum LauncherAICommands {
        static func openChat(prompt: String) {}
        static func withoutWrapping(_ answer: String, asked prompt: String) -> String {
            Bento.LauncherAICommands.withoutWrapping(answer, asked: prompt)
        }
    }
    final class LauncherAIStream { func cancel() {} }

    final class LauncherAIClient {
        struct Request {
            let choice: LauncherAIProvider
            let history: [LauncherAIMessage]
            let onText: (String) -> Void
            let onFinish: (LauncherAIError?) -> Void
        }
        static let shared = LauncherAIClient()
        var requests: [Request] = []
        var ready: [LauncherAIProvider] = []
        func alternatives(to provider: LauncherAIProvider, completion: @escaping ([LauncherAIProvider]) -> Void) {
            completion(ready)
        }
        func stream(with choice: LauncherAIProvider, task: LauncherAITask, system: String,
                    messages: [LauncherAIMessage], onModel: (String) -> Void,
                    onText: @escaping (String) -> Void, onFinish: @escaping (LauncherAIError?) -> Void) -> LauncherAIStream {
            requests.append(Request(choice: choice, history: messages, onText: onText, onFinish: onFinish))
            return LauncherAIStream()
        }
    }

    final class EKEventStore {
        enum Entity { case event }
        enum Access { case fullAccess, denied }
        static var access = Access.fullAccess
        static func authorizationStatus(for entity: Entity) -> Access { access }
    }
    enum LauncherSchedule {
        static func events(store: EKEventStore, days: Int) -> [String] { ["event"] }
        static func row(for event: String) -> CommandBarEntry {
            CommandBarEntry(id: event, title: event, subtitle: "", icon: .symbol("calendar"), run: { _ in })
        }
    }
    final class LauncherRegistry {
        static let shared = LauncherRegistry()
        var changes = 0
        func providerDidChange() { changes += 1 }
    }

    class ContactsFixture {
        static var status = CNAuthorizationStatus.authorized
        var lastRead: Date?
        var reading = false
        var searchableEntries: [CommandBarEntry] = []
        static func readRows() -> [CommandBarEntry] {
            [CommandBarEntry(id: "person", title: "Person", subtitle: "", icon: .symbol("person"), run: { _ in })]
        }
    }

    static func run(_ suite: TestSuite) {
        let calendar = LauncherCalendarProvider()
        func waitForRead(_ action: () -> Void) {
            let before = LauncherRegistry.shared.changes
            action()
            let deadline = Date().addingTimeInterval(2)
            while LauncherRegistry.shared.changes == before && Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            }
        }
        waitForRead {
            calendar.launcherWillOpen()
            EKEventStore.access = .denied
        }
        suite.expect(calendar.searchableEntries.isEmpty, "a completed read drops events after Calendar access is revoked")
        // Access is asked off the main thread, so each opening has to hear
        // the answer before the next one changes it.
        func hearAnswer() { RunLoop.main.run(until: Date().addingTimeInterval(0.2)) }
        calendar.launcherWillOpen()
        hearAnswer()
        EKEventStore.access = .fullAccess
        waitForRead { calendar.launcherWillOpen() }
        suite.expect(calendar.searchableEntries.map(\.id) == ["event"], "Calendar reloads after access returns")
        let contacts = Contacts()
        waitForRead {
            contacts.launcherWillOpen()
            Contacts.status = .denied
        }
        suite.expect(contacts.searchableEntries.isEmpty && contacts.lastRead == nil,
                     "an in-flight read cannot publish contacts after access was revoked")
        contacts.lastRead = Date()
        contacts.launcherWillOpen()
        hearAnswer()
        suite.expect(contacts.lastRead == nil, "an opening without Contacts access forgets the last read")
        Contacts.status = .authorized
        waitForRead { contacts.launcherWillOpen() }
        suite.expect(contacts.searchableEntries.map(\.id) == ["person"], "restoring Contacts access permits an immediate fresh read")
        scriptOutput(suite)
        otherModels(suite)
        let client = LauncherAIClient.shared
        client.requests = []
        let chat = LauncherChatSession()
        chat.send("first")
        chat.send("second", displayAs: "Follow up")
        let old = client.requests[0], current = client.requests[1]
        suite.expect(!current.history.contains(where: { $0.role == .assistant && $0.text.isEmpty }),
                     "replacing a pending reply omits its empty placeholder from the new request")
        old.onFinish(.cancelled)
        current.onText("the new")
        current.onText("the new answer")
        old.onText("late text")
        suite.expect(chat.streaming && chat.actions.isEmpty && chat.lastAnswer == "the new answer" && chat.errorMessage == nil,
                     "a cancelled callback cannot end or edit the replacement stream")
        current.onFinish(nil)
        suite.expect(!chat.streaming && chat.messages.last?.text == "the new answer"
                     && chat.messages.indices.contains(1) && chat.displayText(at: 1) == "Follow up",
                     "the replacement reply finishes at its own index and keeps the visible prompt label")
        client.requests = []

        chat.send("eight hours from now")
        suite.expect(client.requests.isEmpty && !chat.streaming && chat.modelName == nil
                     && chat.lastAnswer?.contains(" · ") == true && !chat.actions.isEmpty,
                     "an ordinary time question immediately produces a usable local chat reply")
        let localAnswer = chat.lastAnswer
        chat.send("Explain that")
        suite.expect(client.requests.first?.history.contains(where: { $0.role == .assistant && $0.text == localAnswer }) == true,
                     "a follow-up can refer to the local clock answer")
        chat.stop()
        client.requests = []

        let navigator = LauncherNavigator.shared
        navigator.reset()
        CommandBarService.shared.query = "my script"
        var submissions: [[String]] = []
        let form = LauncherFormModel(fields: [.init(placeholder: "First"), .init(placeholder: "Second")]) {
            submissions.append($0)
        }
        navigator.push(LauncherPage(title: "Script", icon: .symbol("terminal"), placeholder: "", content: .form(form)))
        CommandBarService.shared.query = "one"
        navigator.activate()
        CommandBarService.shared.query = "two"
        navigator.activate()
        suite.expect(submissions == [["one", "two"]] && navigator.top == nil
                     && CommandBarService.shared.query == "my script",
                     "submitting a multi-field form exits it and restores the original search")
        navigator.reset()

        let row = CommandBarEntry(id: "hit", title: "First", subtitle: "", icon: .symbol("doc"), run: { _ in })
        var loads: [([CommandBarEntry], String?) -> Void] = []
        let list = LauncherListModel(primaryActionTitle: "Open") { _, done in loads.append(done) }
        list.setQuery("first")
        loads[0]([row], nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        suite.expect(list.selectedEntry?.id == row.id, "the completed list query is actionable")
        list.setQuery("second")
        suite.expect(list.selectedEntry == nil && list.isLoading, "Return cannot run rows from the previous query")

        loads[1]([], "Unavailable")
        list.setQuery("third")
        loads[2]([], nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        suite.expect(list.emptyMessage == nil && !list.isLoading, "a stale failed load cannot replace the new empty state")
        let schedule = LauncherListModel(rows: [], primaryActionTitle: "Open")
        schedule.loadRows { [row] }
        schedule.setQuery("unrelated")
        let deadline = Date().addingTimeInterval(2)
        while schedule.isLoading && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        suite.expect(!schedule.isLoading && schedule.rows.isEmpty, "typing during a schedule read filters the arriving rows")
        schedule.setQuery("first")
        suite.expect(schedule.selectedEntry?.id == row.id, "schedule search can recover the event from its snapshot")
        suite.expect(LauncherMeetingLinks.isMeeting("https://team.zoom.us/j/123")
                     && !LauncherMeetingLinks.isMeeting("https://example.org/doc/zoom.us/agenda")
                     && !LauncherMeetingLinks.isMeeting("https://notzoom.us/agenda"),
                     "Join chooses the URL's meeting host, including real subdomains")
    }

    // Bento: built-in-ai
    private static func otherModels(_ suite: TestSuite) {
        let client = LauncherAIClient.shared, navigator = LauncherNavigator.shared
        client.requests = []
        client.ready = [.ollama, .anthropic]
        LauncherActions.pasted = []
        defer { navigator.reset(); client.requests = []; client.ready = []; LauncherActions.pasted = []; LauncherActions.opened = [] }
        func open(_ chat: LauncherChatSession) {
            navigator.reset()
            navigator.push(LauncherPage(title: "Fix", icon: .symbol("sparkles"), placeholder: "", content: .chat(chat)))
        }
        func pick(_ id: String, in chat: LauncherChatSession) { chat.otherWays.first { $0.id == id }?.run() }

        let chat = LauncherChatSession(task: .edit)
        open(chat)
        chat.send("fix this", displayAs: "Fix")
        let first = client.requests[0]
        first.onText("Half of")
        suite.expect(navigator.primaryActionTitle == "Send", "and doesn't promise to paste an answer still coming")
        suite.expect(chat.actions.isEmpty, "nothing can be done with an answer that is still coming")
        first.onFinish(.apple(.refused))
        navigator.activate()
        suite.expect(chat.errorMessage == AppleModel.Problem.refused.rawValue && chat.lastAnswer == "Half of"
                     && chat.actions.map(\.id) == ["retry.ollama", "retry.anthropic"]
                     && LauncherActions.pasted.isEmpty && client.requests.count == 1,
                     "a failed answer can't be pasted, and Return neither pastes it nor asks another model")
        suite.expect(chat.actions.last?.title.contains("Anthropic") == true && chat.actions.first?.title.contains("Anthropic") == false,
                     "only the button that sends text away says so")

        pick("retry.anthropic", in: chat)
        guard client.requests.count == 2 else { return suite.expect(false, "another model can be asked by name") }
        let second = client.requests[1]
        suite.expect(second.choice == .anthropic && second.history == first.history && chat.errorMessage == nil
                     && chat.displayText(at: 0) == "Fix", "another model gets the same question, without the failed answer")
        second.onText("- Fixed  \n- text ")
        first.onText("Late")
        first.onFinish(.apple(.failed))
        second.onFinish(nil)
        suite.expect(chat.lastAnswer == "- Fixed  \n- text " && chat.errorMessage == nil, "the first model can't change the second one's answer")
        let service = CommandBarService.shared, titles = ["", "  ", "and"].map { typed -> String? in
            service.query = typed
            return navigator.primaryActionTitle
        }
        service.query = ""
        suite.expect(titles == ["Paste", "Paste", "Send"], "the footer says what Return does: \(titles)")
        navigator.activate()
        suite.expect(LauncherActions.pasted == ["- Fixed\n- text"], "Return pastes the whole answer, without spaces at line ends")

        chat.send("friendlier", displayAs: "Friendlier")
        suite.expect(client.requests.count == 3 && client.requests[2].choice == first.choice
                     && client.requests[2].history.map(\.text) == ["fix this", "- Fixed  \n- text ", "friendlier"],
                     "asking Claude once doesn't send the next question there")
        client.requests[2].onText("Friendly")
        client.requests[2].onFinish(nil)
        pick("retry.ollama", in: chat)
        client.requests[3].onFinish(nil)
        suite.expect(chat.failure == .noAnswer && chat.lastAnswer == nil, "an empty answer is said to be empty")
        chat.send("again", displayAs: "Again")
        suite.expect(client.requests.last?.choice == .ollama, "another model on this Mac stays for what follows")

        client.requests.last?.onText("Part")
        chat.stop()
        suite.expect(chat.failure == .cancelled && chat.lastAnswer == "Part" && chat.actions.isEmpty,
                     "a stopped answer stays readable but can't be pasted")
        chat.startOver()
        chat.send("fresh", displayAs: "Fresh")
        suite.expect(client.requests.last?.history.map(\.text) == ["fresh"], "starting over forgets what came before")
        client.requests.last?.onFinish(.apple(.off))
        pick("settings", in: chat)
        suite.expect(LauncherActions.opened == [AppleModel.settingsURL], "with Apple Intelligence off, its settings are one click away")

        // The window of the selection toolbar stays open while Settings is used.
        let keys = [DefaultsKey.launcherAIProvider, DefaultsKey.launcherAIWritingProvider], defaults = UserDefaults.standard
        let before = keys.map { defaults.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "")?[$0] }
        defer { for (key, value) in zip(keys, before) { defaults.set(value, forKey: key) } }
        LauncherAIProvider.save(.anthropic)
        let window = LauncherChatSession(task: .rewrite, margins: ("  ", "\n"))
        suite.expect(window.destination == "Claude, sent to Anthropic", "the window says Claude before anything is sent")
        LauncherAIProvider.save(.apple)
        window.startOver()
        window.send("one", displayAs: "Rewrite")
        suite.expect(client.requests.last?.choice == .apple && window.destination == "Apple, on this Mac",
                     "a model changed in Settings meanwhile is the one that is asked, and the one the window names")
        client.requests.last?.onText("<text>\nOne\n</text>")
        client.requests.last?.onFinish(nil)
        suite.expect(window.finishedAnswer == "One", "the tags around the text are not part of the answer")
        LauncherActions.pasted = []
        window.actions.first { $0.id == "paste" }?.run()
        suite.expect(LauncherActions.pasted == ["  One\n"], "the answer goes back between the spaces the selection had")
        LauncherAIProvider.save(.anthropic)
        suite.expect(window.destination == "Claude, sent to Anthropic", "nor does it still say Apple when the next text would go to Claude")
        pick("retry.ollama", in: window)
        suite.expect(window.earlierAnswer == "One" && window.lastAnswer == "", "another try keeps the answer there was")
        client.requests.last?.onFinish(.ollamaUnreachable)
        window.startOver()
        window.send("one", displayAs: "Rewrite")
        suite.expect(client.requests.last?.choice == .ollama && window.earlierAnswer == "One",
                     "a model on this Mac picked in the window stays picked, and a failed try takes nothing away")
        window.stop()

        let secret = LauncherChatSession(task: .edit, holdsSecret: true)
        secret.send("key", displayAs: "Fix")
        client.requests.last?.onFinish(.apple(.refused))
        suite.expect(secret.otherWays.map(\.id) == ["retry.ollama"], "what looks like a password is never offered to Claude")
        secret.send("again", displayAs: "Fix")
        suite.expect(client.requests.last?.choice == .automatic, "nor sent there when Claude is chosen meanwhile")
    }

    class ScriptFolders {
        static var paths: [String] = []
        static func folders() -> [String] { paths }
    }

    private static func scriptOutput(_ suite: TestSuite) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let script = folder.appendingPathComponent("output.sh")
            let contents = """
            # @raycast.title Output
            # @raycast.mode fullOutput
            test -f output.sh || exit 2
            test "$1" = "two words" || exit 3
            printf A
            head -c 600000 /dev/zero | tr '\\0' B
            """
            try contents.write(to: script, atomically: true, encoding: .utf8)
            guard let command = LauncherScriptCommandParser.parse(contents, path: script.path) else {
                suite.expect(false, "read the script fixture")
                return
            }
            ScriptFolders.paths = [folder.path, folder.path]
            defer { ScriptFolders.paths = [] }
            suite.expect(LauncherScriptCommandsProvider.scan(ScriptFolders.paths) == [command],
                         "overlapping folder entries list each script only once")
            var result: (String, Int32)?
            LauncherScriptRunner.run(command, arguments: ["two words"], timeout: 5) { result = ($0, $1) }
            let deadline = Date().addingTimeInterval(7)
            while result == nil && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
            suite.expect(result?.1 == 0 && result?.0.utf8.count == 512 * 1024 && result?.0.first == "A",
                         "script output respects the byte cap, working directory and argument boundaries")
            try ("# @raycast.needsConfirmation true\n" + contents).write(to: script, atomically: true, encoding: .utf8)
            suite.expect(!LauncherScriptCommandsProvider.isCurrent(command),
                         "stale metadata cannot run a script that now requires confirmation")
            try contents.write(to: script, atomically: true, encoding: .utf8)
            ScriptFolders.paths = []
            suite.expect(!LauncherScriptCommandsProvider.isCurrent(command), "removed script folders revoke old row actions")
        } catch {
            suite.expect(false, "create the script fixture: \(error)")
        }
    }
}
