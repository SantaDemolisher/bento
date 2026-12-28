// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// Ready to Check in the launcher: a page with the whole list, and a row for
/// each checkout already known to need a look.
enum ReviewQueueCommands {
    static let rowPrefix = "action.readyToCheck.folder."

    static func register() {
        ReviewQueue.shared.start()
        LauncherCommands.register(id: "ready-to-check") { entries() }
    }

    private static var text: ReviewQueueStrings { ReviewQueueStrings.language(L10n.shared.language) }

    static func entries() -> [CommandBarEntry] {
        guard ReviewQueue.isEnabled() else { return [] }
        return [CommandBarEntry(id: "action.readyToCheck", title: text.title, subtitle: text.commandSubtitle,
                                keywords: "review agents changes uncommitted unpushed commits git worktree claude codex",
                                icon: .symbol(NotchAgentCard.review.symbol), keepsBarOpen: true) { _ in openPage() }]
            + ReviewQueue.shared.rows().map(entry)
    }

    static func entry(_ row: ReviewRow) -> CommandBarEntry {
        var entry = CommandBarEntry(id: rowPrefix + row.root,
                                    title: [row.project, row.branch].compactMap { $0 }.joined(separator: " · "),
                                    subtitle: text.summary(row), keywords: "review \(row.root)",
                                    icon: .symbol(row.linked ? "square.stack.3d.up" : "folder"),
                                    countsUsage: false) { _ in
            ReviewQueue.shared.openEditor(row)
        }
        entry.launcher = LauncherRowDetail(primaryActionTitle: text.open, accessory: row.working ? text.working
            : row.changed.formatted(.relative(presentation: .numeric, unitsStyle: .abbreviated)))
        return entry
    }

    private static weak var page: LauncherListModel?

    private static func pageRows() -> [CommandBarEntry] {
        let queue = ReviewQueue.shared
        var rows = queue.rows().map(entry)
        if queue.olderCount > 0 {
            rows.append(CommandBarEntry(id: "action.readyToCheck.older", title: text.older(queue.olderCount), subtitle: "",
                                        keywords: "", icon: .symbol("clock.arrow.circlepath"), countsUsage: false,
                                        keepsBarOpen: true) { _ in
                if let page { fill(page, older: true) }
            })
        }
        return rows
    }

    private static func openPage() {
        ReviewQueue.shared.collapse()
        let model = LauncherListModel(rows: ReviewQueue.isEnabled() ? pageRows() : [], primaryActionTitle: text.open)
        page = model
        fill(model, older: false)
        LauncherNavigator.shared.push(.list(text.title, icon: .symbol(NotchAgentCard.review.symbol), model: model))
    }

    private static func fill(_ model: LauncherListModel, older: Bool) {
        model.loadRows { [weak model] in
            let checked = DispatchSemaphore(value: 0)
            DispatchQueue.main.async { ReviewQueue.shared.open(asked: true, older: older) { checked.signal() } }
            _ = checked.wait(timeout: .now() + 60)
            return DispatchQueue.main.sync {
                model?.emptyMessage = ReviewQueue.shared.needsGit ? text.needsGit : text.caughtUp
                return pageRows()
            }
        }
    }

    /// ⌘K on a checkout's row.
    static func actions(for id: String) -> [CommandBarService.RowAction] {
        guard id.hasPrefix(rowPrefix),
              let row = ReviewQueue.shared.rows().first(where: { rowPrefix + $0.root == id }) else { return [] }
        func action(_ id: String, _ title: String, _ symbol: String, _ run: @escaping () -> Void) -> CommandBarService.RowAction {
            .init(id: id, title: title, symbolName: symbol) {
                CommandBarService.shared.hide()
                run()
            }
        }
        var actions: [CommandBarService.RowAction] = []
        if let editor = ReviewApps.editor {
            actions.append(action("editor", text.openIn(editor.name), "chevron.left.forwardslash.chevron.right") {
                ReviewQueue.shared.openEditor(row)
            })
        }
        actions.append(action("terminal", text.openTerminal, "terminal") { ReviewQueue.shared.openTerminal(row) })
        if row.sessionID != nil {
            actions.append(action("session", text.session, "arrow.up.forward.app") { ReviewQueue.shared.openSession(row) })
        }
        actions.append(action("finder", text.finder, "folder") { ReviewQueue.shared.showInFinder(row) })
        actions.append(.init(id: "ignore", title: text.ignore, symbolName: "eye.slash") {
            ReviewQueue.shared.setIgnored(true, root: row.root)
            page?.replaceRows(pageRows())
        })
        return actions
    }
}
