// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI

/// The Scratchpad's own menu bar icon, off until someone asks for it. A click
/// drops the pad down under it with the caret ready, on the same notes the
/// floating pad and the Dynamic Island show; another click, a click elsewhere
/// or Esc puts it away and saves.
final class ScratchpadStatusController: NSObject {
    static let shared = ScratchpadStatusController()

    /// The editor in the dropdown, for the keys and the actions around it.
    final class Editor {
        weak var view: MarkdownTextView?

        /// The caret at the end of the note, ready to go on writing.
        func focus() {
            guard let view, let window = view.window else { return }
            window.makeFirstResponder(view)
            let end = NSRange(location: (view.string as NSString).length, length: 0)
            view.setSelectedRange(end)
            view.scrollRangeToVisible(end)
        }
    }

    private var item: NSStatusItem?
    private var observer: AnyCancellable?
    private let editor = Editor()
    private lazy var dropdown: BentoSurfacePresenter = {
        let size = ScratchpadView.dropdownSize
        let surface = BentoSurfacePresenter(id: "scratchpad", title: "Scratchpad", dropdownSize: size, windowSize: size)
        surface.providesOwnHeader = true
        surface.settingsDestination = AppFeature.scratchpad.settingsDestination
        surface.onKeyDown = { [weak self] in self?.handleKey($0) ?? .unhandled }
        return surface
    }()

    private override init() { super.init() }

    private var isEnabled: Bool {
        AppFeature.scratchpad.isAvailable && UserDefaults.standard.bool(forKey: DefaultsKey.scratchpadMenuBarIcon)
    }

    func syncWithPreferences() {
        observer = observer ?? NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .debounce(for: .milliseconds(200), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.syncWithPreferences() }
        if isEnabled {
            install()
        } else if let item {
            close()
            NSStatusBar.system.removeStatusItem(item)
            self.item = nil
        }
    }

    private func install() {
        guard item == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.autosaveName = MenuBarInventory.scratchpadName
        // Removed from its menu, the panel or Settings, never dragged off, so
        // the saved choice and the bar can't disagree.
        item.behavior = []
        if let button = item.button {
            let image = NSImage(systemSymbolName: AppFeature.scratchpad.symbolName, accessibilityDescription: "Scratchpad")?
                .withSymbolConfiguration(.init(pointSize: 14, weight: .regular))
            image?.isTemplate = true
            button.image = image
            button.toolTip = "Scratchpad"
            button.setAccessibilityLabel("Scratchpad")
            button.target = self
            button.action = #selector(clicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        self.item = item
    }

    @objc private func clicked(_ sender: NSStatusBarButton) {
        if NSApp.currentEvent?.type == .rightMouseUp { return showMenu(from: sender) }
        toggleDropdown()
    }

    func toggleDropdown() {
        if dropdown.isVisible { close() } else { open() }
    }

    private func open() {
        guard let button = item?.button, ScratchpadService.shared.openForDropdown() else { return }
        dropdown.show(anchor: button, onClose: { ScratchpadService.shared.commitEdits() }) { [editor] in
            ScratchpadView(host: .dropdown, dropdownEditor: editor)
        }
    }

    /// Closing saves; so does the floating pad taking the note over.
    func close() { if item != nil { dropdown.close() } }

    // MARK: Keys

    /// The keys the floating pad and the island answer, on this editor.
    private func handleKey(_ event: NSEvent) -> BentoSurfacePresenter.KeyHandling {
        let pad = ScratchpadService.shared
        if event.keyCode == UInt16(kVK_Escape) {
            // An input method's composition, or the find bar, ends before the pad.
            let isBusy = editor.view?.hasMarkedText() == true || PlainTextEditor.findBarHasKeyboard(in: event.window)
            return isBusy ? .leftToView : .unhandled
        }
        let isCommand = event.modifierFlags.intersection([.command, .option, .control]) == .command
        guard let action = ScratchpadFocusedShortcut.action(charactersIgnoringModifiers: event.charactersIgnoringModifiers,
                                                            commandOnly: isCommand, shift: event.modifierFlags.contains(.shift),
                                                            canCreatePad: pad.canCreatePad, canClosePad: pad.canClosePad)
        else { return .unhandled }
        switch action {
        case .createPad: pad.createPad(defaultName: FeatureStrings.scratchpad(L10n.shared.language).pageTitle)
        case .closeSelectedPad: pad.requestCloseOfSelectedPad()
        case .hidePad: close()
        case .find: pad.performFind(.showFindInterface, in: editor.view)
        case .findNext: pad.performFind(.nextMatch, in: editor.view)
        case .findPrevious: pad.performFind(.previousMatch, in: editor.view)
        }
        return .handled
    }

    // MARK: Menu

    private func showMenu(from button: NSStatusBarButton) {
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector) {
            menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
        }
        add("New Note", #selector(newNote))
        add("Open as Floating Pad", #selector(openFloating))
        add("Scratchpad Settings…", #selector(openSettings))
        menu.addItem(.separator())
        add("Remove from Menu Bar", #selector(remove))
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
    }

    @objc private func newNote() {
        if !dropdown.isVisible { open() }
        ScratchpadService.shared.createPad(defaultName: FeatureStrings.scratchpad(L10n.shared.language).pageTitle)
    }

    @objc func openFloating() {
        close()
        ScratchpadService.shared.show(allowsIsland: false)
    }

    @objc private func openSettings() {
        SettingsRouter.shared.request(AppFeature.scratchpad.settingsDestination)
        appDelegate()?.openSettingsWindow()
    }

    @objc private func remove() { MenuBarPins.shared.set(.scratchpad, pinned: false) }
}
