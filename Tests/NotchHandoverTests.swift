// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit

/// What the floating windows and messages do when the island answers instead,
/// with the production bodies over inert windows. Run by NotchDestinationContract.
enum NotchHandoverTests {
    final class Panel {
        var isVisible = false
        var alphaValue: CGFloat = 1
        func orderFrontRegardless() { isVisible = true }
        func makeKey() {}
        func fadeIn(_ duration: TimeInterval, asKey: Bool) { isVisible = true }
        func orderOut(_ sender: Any?) { isVisible = false }
    }
    final class Island {
        /// Whether the pointer is on the island's display.
        var answers = false
        var expanded = false, selected = NotchModule.controls
        var openings = 0, collapses = 0
        var draws = false, page: NotchModule?
        func collapse() { expanded = false; collapses += 1 }
        private func open(_ module: NotchModule) -> Bool {
            guard answers else { return false }
            expanded = true; selected = module; openings += 1
            return true
        }
        func openShelf(toggle: Bool = false) -> Bool { open(.files) }
        func openQuickPanel(toggle: Bool = false) -> Bool { open(.tools) }
        func showClipboard(toggle: Bool = false) -> Bool { open(.clipboard) }
        func show(_ notice: NotchNotice) -> Bool { draws }
        func isShowing(_ module: NotchModule) -> Bool { page == module }
        func endMascotCountdown(retreating: Bool) {}
        func reactMascot(_ reaction: NotchMascotReaction) {}
    }
    enum NotchService { static var shared = Island() }
    enum NotchSupport {
        static func routesClipboardWindow() -> Bool { true }
        static func routes(_ event: NotchEvent) -> Bool { event == .timer && timerNotices }
        static var timerNotices = true
        static func isEnabled() -> Bool { true }
    }
    enum AppFeature {
        case shelf, clipboardHistory, commandBar
        var isAvailable: Bool { true }
    }
    enum UserDefaults {
        static let standard = Preferences()
        struct Preferences { func bool(forKey key: String) -> Bool { true } }
    }
    struct Monitors { func install(for panel: Panel, dismiss: @escaping (PanelDismissMonitors.Cause) -> Void) {} }

    class Window {
        var panel: Panel?
        var isVisible: Bool { panel?.isVisible == true }
        var isEditing = false, editingOptionsItem: Int?, activeUtility: Int?
        var quickWindowPresentationID = UUID(), quickQuery = ""
        let dismissMonitors = Monitors()
        func ensurePanel() -> Panel { if panel == nil { panel = Panel() }; return panel! }
        func position(_ panel: Panel) {}
        func hide() { panel?.orderOut(nil) }
        func hideHistoryWindow() { panel?.orderOut(nil) }
        func cancelAutoHide() {}
        func updatePointerInsidePanel() {}
        func scheduleAutoHideIfIdle() {}
        func scheduleDockedSync() {}
        func prepareForPresentation() {}
        func installMonitors(for panel: Panel) {}
        func removeMonitors() {}
        func rememberPasteTarget() {}
        func refreshQuickLayout() {}
        func clearQuickBatchSelection() {}
        func resetQuickSelection() {}
        func installKeyMonitor(for panel: Panel) {}
        func captureIfChanged() {}
    }

    enum WindowPreviewProvider {
        static var inView = true
        static func screenIsInView() -> Bool { inView }
    }
    enum QuickToolHUD {
        static var messages = 0
        static func show(icon: String, message: String) { messages += 1 }
    }
    enum Notifier {
        static var posts = 0
        static func post(title: String, body: String) { posts += 1 }
        static var requests = 0
        static func requestPermission() { requests += 1 }
    }
    enum NotchTimerSupport {
        static func isEnabled() -> Bool { true }
        static func isSoundEnabled() -> Bool { false }
    }
    struct Alert { func start(enabled: Bool, endedAgo: TimeInterval) {}; func stop() {} }
    class TimerState {
        var session = NotchTimerSession()
        let alert = Alert()
        let now: TimeInterval = 0
        var suspended = false, launchedFromCommandBar = false
        lazy var runsWithoutIsland = launchedFromCommandBar
        func scheduleCompletion() {}
        func cancel() { session.cancel() }
    }

    static func run(_ suite: TestSuite) {
        let shelf = Shelf(), quickPanel = QuickPanel(), clipboard = Clipboard()
        let presses: [(String, Window, () -> Void)] = [
            ("shelf", shelf, shelf.toggle), ("shelf", shelf, shelf.summon),
            ("quick panel", quickPanel, quickPanel.toggle), ("quick panel", quickPanel, quickPanel.show),
            ("Clipboard", clipboard, clipboard.toggleHistoryWindow), ("Clipboard", clipboard, { clipboard.showHistoryWindow() }),
        ]
        for (name, window, press) in presses {
            let island = Island()
            NotchService.shared = island
            press()
            suite.expect(window.isVisible && island.openings == 0, "the \(name) opens its own window on a display without the island")
            island.answers = true
            press()
            suite.expect(!window.isVisible && island.expanded && island.openings == 1 && island.collapses == 0,
                         "the \(name) opening in the island takes its floating copy away and leaves the island open")
        }
        quickPanel.hide()
        suite.expect(NotchService.shared.collapses == 0, "hiding the quick panel leaves another page of the island open")
        quickPanel.show()
        quickPanel.hide()
        suite.expect(NotchService.shared.collapses == 1, "dismissing the quick panel still closes it in the island")

        // Starting what may end unseen asks to notify; a stopwatch has no end,
        // and a block picked up at launch started before.
        let starts: [(String, Bool, Int, (Timer) -> Bool)] = [
            ("a countdown", true, 1, { $0.start(mode: .timer, minutes: 5) }),
            ("a Pomodoro", true, 1, { $0.start(mode: .pomodoro, minutes: 25) }),
            ("a stopwatch", true, 0, { $0.start(mode: .stopwatch, minutes: 0) }),
            ("Focus", true, 1, { $0.startFocus(pomodoro: false, minutes: 25) }),
            ("a resumed block", true, 0, { $0.startFocus(pomodoro: false, minutes: 1, lockedSeconds: 60, resuming: true) }),
            ("a countdown without timer notices", false, 0, { $0.start(mode: .timer, minutes: 5) }),
            ("a command-bar timer", false, 1, { $0.start(mode: .timer, minutes: 5, fromLauncher: true) }),
        ]
        NotchService.shared = Island()
        for (name, notices, requests, start) in starts {
            NotchSupport.timerNotices = notices
            Notifier.requests = 0
            let timer = Timer()
            suite.expect(start(timer) && !start(timer) && Notifier.requests == requests,
                         "\(name) asks to notify \(requests) times")
        }

        // The Timer page shows the end itself; anything over it, or no island, leaves the message to say it.
        for (page, draws, unseen) in [(NotchModule.timer, false, 0), (nil, false, 1), (nil, true, 0)] {
            for (fromCommandBar, notices, inView) in [(true, true, true), (true, false, true), (true, false, false),
                                                      (false, true, true), (false, true, false), (false, false, false)] {
                WindowPreviewProvider.inView = inView
                let island = Island()
                island.page = page
                island.draws = draws
                NotchService.shared = island
                NotchSupport.timerNotices = notices
                (QuickToolHUD.messages, Notifier.posts) = (0, 0)
                let timer = Timer()
                timer.runsWithoutIsland = fromCommandBar
                timer.session.start(mode: .timer, minutes: 1, now: 0)
                timer.finishIfDue(at: 61)
                suite.expect(timer.session.completed && QuickToolHUD.messages == (fromCommandBar && inView ? unseen : 0)
                                && Notifier.posts == ((fromCommandBar ? !inView : notices) ? unseen : 0),
                             "a timer announces its end once, and not where its page already shows it")
            }
        }
    }
}
