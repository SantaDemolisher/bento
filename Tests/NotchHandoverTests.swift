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
        func orderOut(_ sender: Any?) { isVisible = false }
        func makeKey() {}
        func animator() -> Panel { self }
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
    enum NotchSupport { static func routesClipboardWindow() -> Bool { true } }
    enum AppFeature {
        case shelf, clipboardHistory
        var isAvailable: Bool { true }
    }
    enum UserDefaults {
        static let standard = Preferences()
        struct Preferences { func bool(forKey key: String) -> Bool { true } }
    }
    struct Monitors { func install(for panel: Panel, _ action: @escaping () -> Void) {} }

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

    enum QuickToolHUD {
        static var messages = 0
        static func show(icon: String, message: String) { messages += 1 }
    }
    struct Alert { func start(enabled: Bool) {}; func stop() {} }
    class TimerState {
        var session = NotchTimerSession()
        let alert = Alert()
        var runsWithoutIsland = true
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

        // The Timer page shows the end itself; anything over it leaves the message to say it.
        for (page, draws, messages) in [(NotchModule.timer, false, 0), (nil, false, 1), (nil, true, 0)] {
            let island = Island()
            island.page = page
            island.draws = draws
            NotchService.shared = island
            QuickToolHUD.messages = 0
            let timer = Timer()
            timer.session.start(mode: .timer, minutes: 1, now: 0)
            timer.finishIfDue(at: 61)
            suite.expect(timer.session.completed && QuickToolHUD.messages == messages, "a command-bar timer announces its end once")
        }
    }
}
