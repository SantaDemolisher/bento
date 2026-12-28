// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import Combine

/// "remind me to …" as one row, and My Reminders as a page.
enum ReminderCommands {
    /// Under the launcher's Calendar source, so its switch covers these too.
    static let rowPrefix = "event.reminder."
    static let addRowID = rowPrefix + "add"

    private static var service: ReminderService { .shared }
    private static var text: ReminderStrings { .current }
    /// Why the last Return on this text did not save it.
    private static var failure: (typed: String, message: String)?
    private static var adding = false

    static func register() {
        LauncherCommands.register(id: "reminders") { entries() }
    }

    /// Built each time the bar opens, which is also when access and lists are read.
    private static func entries() -> [CommandBarEntry] {
        guard service.isOn() else { return [] }
        service.prepare { LauncherRegistry.shared.providerDidChange() }
        var page = CommandBarEntry(id: "action.launcher.reminders", title: text.title, subtitle: text.commandSubtitle,
                                   keywords: "todo due tasks overdue deadlines list", icon: .symbol("checklist"),
                                   keepsBarOpen: true) { _ in openPage() }
        page.launcher = LauncherRowDetail(primaryActionTitle: FeatureStrings.launcher(L10n.shared.language).primaryOpen)
        return [page]
    }

    // MARK: Adding

    static func addEntry(for typed: String) -> CommandBarEntry? {
        guard ReminderSupport.request(in: typed) != nil, service.isOn() else { return nil }
        return addEntry(for: typed, access: service.access, lists: service.lists, usual: service.usualList, now: Date())
    }

    static func addEntry(for typed: String, access: ReminderAccess, lists: [ReminderList], usual: ReminderList?,
                         now: Date, calendar: Calendar = .current) -> CommandBarEntry? {
        guard ReminderSupport.request(in: typed) != nil else { return nil }
        // Someone without access who types "todo list" is only searching.
        guard access == .granted || typed.lowercased().hasPrefix("remind me"),
              let draft = ReminderSupport.draft(typed, now: now, calendar: calendar, monthFirst: TodayView.monthFirst,
                                                twelveHour: TodayView.twelveHour, lists: lists) else { return nil }
        // "remind me in 5 minutes" stays a timer, and so does any length the reminder would get wrong.
        if let seconds = LauncherTimerQuery.seconds(in: typed) {
            guard access == .granted, draft.hasTime, let due = draft.due,
                  abs(due.timeIntervalSince(now) - Double(seconds)) <= 1 else { return nil }
        }
        let granted = access == .granted
        let problem = failure.flatMap { $0.typed == typed ? $0.message : nil }
        let details = [text.kind, ReminderSupport.when(draft, now: now, calendar: calendar),
                       (draft.list ?? usual)?.title ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
        var row = CommandBarEntry(id: addRowID, title: draft.title,
                                  subtitle: !granted ? text.needsAccess : problem ?? details,
                                  icon: .symbol(problem == nil ? "checklist" : "exclamationmark.triangle"),
                                  countsUsage: false, keepsBarOpen: true) { _ in
            granted ? add(draft, typed: typed) : service.requestAccess { LauncherRegistry.shared.providerDidChange() }
        }
        row.launcher = LauncherRowDetail(primaryActionTitle: granted ? text.add
            : access == .denied ? text.openPrivacy : text.allow)
        return row
    }

    /// The bar stays, with the text, until the reminder is saved.
    private static func add(_ draft: ReminderDraft, typed: String) {
        guard !adding else { return }
        adding = true
        service.add(draft) { problem in
            adding = false
            failure = problem.map { (typed, $0) }
            guard problem == nil else { return LauncherRegistry.shared.providerDidChange() }
            // Saving can take a moment; by then the bar may be used for something else.
            if CommandBarService.shared.query.trimmingCharacters(in: .whitespaces) == typed { CommandBarService.shared.hide() }
            QuickToolHUD.show(icon: "checklist", message: text.added(draft.title))
        }
    }

    // MARK: My Reminders

    private static let viewer = UUID()
    private static var page: AnyCancellable?

    private static func openPage() {
        let navigator = LauncherNavigator.shared
        guard service.access == .granted else {
            let denied = service.access == .denied
            let model = LauncherDetailModel(body: denied ? text.deniedHelp : text.allowHelp, icon: .symbol("checklist"),
                                            actions: [.init(id: "allow", title: denied ? text.openPrivacy : text.allow,
                                                            symbolName: denied ? "gearshape" : "checkmark.circle") {
                if denied { CommandBarService.shared.hide() }
                service.requestAccess {
                    guard service.access == .granted, navigator.top?.title == text.title else { return }
                    navigator.pop()
                    openPage()
                }
            }])
            return navigator.push(.detail(text.title, icon: .symbol("checklist"), model: model))
        }
        let model = LauncherListModel(rows: [], primaryActionTitle: text.tick)
        let opened = LauncherPage.list(text.title, icon: .symbol("checklist"), model: model)
        navigator.push(opened)
        service.setVisible(true, viewer: viewer)
        let rows = service.$items.combineLatest(service.$loaded).sink { items, loaded in
            model.emptyMessage = loaded ? text.pageEmpty : FeatureStrings.launcher(L10n.shared.language).pageLoading
            model.replaceRows(items.map { row(for: $0, now: Date()) })
        }
        let closed = navigator.$stack.sink { stack in
            guard !stack.contains(where: { $0 === opened }) else { return }
            service.setVisible(false, viewer: viewer)
            page = nil
        }
        page = AnyCancellable { rows.cancel(); closed.cancel() }
    }

    static func row(for item: ReminderItem, now: Date) -> CommandBarEntry {
        let overdue = item.isOverdue(at: now)
        let when = ReminderSupport.when(item.due, hasTime: item.hasTime, now: now)
        let parts = item.isDone ? [text.done, item.repeats ? "" : text.undoHint] : [overdue ? text.overdue : "", when, item.list]
        var row = CommandBarEntry(id: rowPrefix + item.id, title: item.title,
                                  subtitle: parts.filter { !$0.isEmpty }.joined(separator: " · "), keywords: item.list,
                                  icon: .symbol(item.isDone ? "checkmark.circle.fill" : "circle"),
                                  countsUsage: false, keepsBarOpen: true) { _ in service.toggle(item, then: report) }
        row.launcher = LauncherRowDetail(primaryActionTitle: item.isDone ? text.untick : text.tick)
        return row
    }

    static func actions(for id: String) -> [CommandBarService.RowAction] {
        service.items.first { rowPrefix + $0.id == id }.map(actions) ?? []
    }

    static func actions(for item: ReminderItem) -> [CommandBarService.RowAction] {
        var actions: [CommandBarService.RowAction] = [
            .init(id: "tick", title: item.isDone ? text.untick : text.tick, symbolName: "checkmark.circle") {
                service.toggle(item, then: report)
            }]
        if item.canMove {
            actions.append(.init(id: "hour", title: text.inAnHour, symbolName: "clock") {
                service.move(item, to: Date().addingTimeInterval(3600), then: report)
            })
            actions.append(.init(id: "tomorrow", title: text.tomorrowMorning, symbolName: "sunrise") {
                service.move(item, to: ReminderSupport.tomorrowMorning(after: Date()), then: report)
            })
        }
        actions.append(.init(id: "openApp", title: text.openApp, symbolName: "arrow.up.forward.app") {
            CommandBarService.shared.hide()
            ReminderService.openApp()
        })
        return actions
    }

    private static func report(_ problem: String?) {
        if let problem { QuickToolHUD.show(icon: "exclamationmark.circle", message: problem, showsFullMessage: true) }
    }
}
