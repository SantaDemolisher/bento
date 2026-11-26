// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import ApplicationServices
import Carbon.HIToolbox
import SwiftUI

enum SelectionAction: String, CaseIterable, Identifiable {
    case copy, search, translate, rewrite, openLink, define, count

    var id: Self { self }

    static func hidden(in defaults: UserDefaults = .standard) -> Set<Self> {
        Set((defaults.string(forKey: DefaultsKey.selectionActionsHidden) ?? "")
            .split(separator: ",").compactMap { Self(rawValue: String($0)) })
    }

    var title: String {
        switch self {
        case .openLink: return "Open Link"
        case .rewrite: return "Rewrite with AI"
        case .count: return "Word Count"
        default: return rawValue.capitalized
        }
    }

    var symbol: String {
        switch self {
        case .copy: return "doc.on.doc"
        case .search: return "magnifyingglass"
        case .translate: return "translate"
        case .rewrite: return "sparkles"
        case .openLink: return "link"
        case .define: return "book"
        case .count: return "text.word.spacing"
        }
    }
}

final class SelectionActionsService {
    static let shared = SelectionActionsService()

    private var monitor: Any?
    private var activate: NSObjectProtocol?
    private var panel: NSPanel?
    private var press: CGPoint?
    private var reading = false
    private var pending: (pid: pid_t, anchor: CGPoint, prefersBounds: Bool, generation: Int)?
    private var generation = 0

    func syncWithPreferences() {
        guard AppFeature.selectionActions.isAvailable,
              UserDefaults.standard.bool(forKey: DefaultsKey.selectionActionsEnabled),
              AXIsProcessTrusted() else {
            stop()
            return
        }
        guard monitor == nil else { return }
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseUp, .rightMouseDown, .keyUp, .scrollWheel]
        monitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
            self?.observe(event)
        }
        activate = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                                                      object: nil, queue: .main) { [weak self] _ in
            self?.hide()
        }
    }

    func show(_ text: String) {
        guard AppFeature.selectionActions.isAvailable else { return }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            QuickToolHUD.show(icon: "text.cursor", message: "Select text in another app first.")
            return
        }
        show(text: text, anchor: NSEvent.mouseLocation)
    }

    func rewrite(_ text: String) {
        guard AppFeature.selectionActions.isAvailable else { return }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            QuickToolHUD.show(icon: "sparkles", message: "Select text in another app first.")
            return
        }
        run(.rewrite, text: text)
    }

    private func observe(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            press = NSEvent.mouseLocation
            hide()
        case .leftMouseUp:
            let cursor = NSEvent.mouseLocation
            defer { press = nil }
            guard event.clickCount >= 2 || press.map({ hypot($0.x - cursor.x, $0.y - cursor.y) > 4 }) == true else { return }
            requestSelection(anchor: cursor)
        case .keyUp:
            let keys: Set<UInt16> = [UInt16(kVK_LeftArrow), UInt16(kVK_RightArrow), UInt16(kVK_UpArrow),
                                     UInt16(kVK_DownArrow), UInt16(kVK_ANSI_A)]
            if keys.contains(event.keyCode),
               event.modifierFlags.contains(.shift) ||
                (event.keyCode == UInt16(kVK_ANSI_A) && event.modifierFlags.contains(.command)) {
                requestSelection(anchor: NSEvent.mouseLocation, prefersBounds: true)
            } else if event.keyCode != UInt16(kVK_Shift) && event.keyCode != UInt16(kVK_RightShift) {
                hide()
            }
        case .rightMouseDown, .scrollWheel:
            hide()
        default:
            break
        }
    }

    private func requestSelection(anchor: CGPoint, prefersBounds: Bool = false) {
        guard AXIsProcessTrusted(), let front = NSWorkspace.shared.frontmostApplication,
              front.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              !Self.excludedApps().contains(front.bundleIdentifier?.lowercased() ?? "") else { return }
        hide()
        pending = (front.processIdentifier, anchor, prefersBounds, generation)
        readPending()
    }

    private func readPending() {
        guard !reading, let pending else { return }
        self.pending = nil
        reading = true
        // The mouse-up reaches the target first so its accessibility
        // selection reflects the completed gesture.
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.08) { [weak self] in
            let selection = SelectedTextReader.read(processID: pending.pid, includeBounds: pending.prefersBounds)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.reading = false
                if pending.generation == self.generation,
                   NSWorkspace.shared.frontmostApplication?.processIdentifier == pending.pid,
                   let selection, !selection.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let anchor = Self.screenAnchor(selection.bounds) ?? pending.anchor
                    self.show(text: selection.text, anchor: anchor)
                }
                self.readPending()
            }
        }
    }

    private func show(text: String, anchor: CGPoint) {
        hide()
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(anchor) }) ?? NSScreen.main else { return }
        let actions = SelectionToolbar.availableActions(for: text, hidden: SelectionAction.hidden())
        guard !actions.isEmpty else { return }
        let host = NSHostingView(rootView: SelectionToolbar(actions: actions) { [weak self] act in
            self?.run(act, text: text)
        })
        let size = host.fittingSize
        let frame = screen.visibleFrame
        let x = min(max(frame.minX + 8, anchor.x - size.width / 2), frame.maxX - size.width - 8)
        let y = anchor.y + size.height + 14 <= frame.maxY ? anchor.y + 12 : anchor.y - size.height - 12
        let panel = NSPanel(contentRect: CGRect(x: x, y: max(frame.minY + 8, y), width: size.width, height: size.height),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.contentView = host
        panel.level = .floating
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.orderFrontRegardless()
        self.panel = panel
    }

    static func excludedApps(in defaults: UserDefaults = .standard) -> [String] {
        (defaults.string(forKey: DefaultsKey.selectionActionsExcludedApps) ?? "")
            .split(separator: ",").map { $0.lowercased() }
    }

    private static func screenAnchor(_ bounds: CGRect?) -> CGPoint? {
        guard let bounds, let primary = NSScreen.screens.first else { return nil }
        let point = CGPoint(x: bounds.midX, y: primary.frame.maxY - bounds.minY)
        return NSScreen.screens.contains { $0.frame.contains(point) } ? point : nil
    }

    private func hide() {
        generation += 1
        pending = nil
        panel?.close()
        panel = nil
    }

    private func stop() {
        hide()
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if let activate { NSWorkspace.shared.notificationCenter.removeObserver(activate) }
        activate = nil
        SelectionResultController.shared.close()
    }

    private func run(_ action: SelectionAction, text: String) {
        hide()
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch action {
        case .copy:
            Self.copy(text)
        case .search:
            var parts = URLComponents(string: "https://www.google.com/search")!
            parts.queryItems = [URLQueryItem(name: "q", value: String(trimmed.prefix(1_500)))]
            if let url = parts.url { NSWorkspace.shared.open(url) }
        case .openLink:
            if let url = BrowserRules.webURL(trimmed) { NSWorkspace.shared.open(url) }
        case .translate, .rewrite, .define, .count:
            SelectionResultController.shared.show(action, text: trimmed)
        }
    }

    static func copy(_ text: String) {
        GeneralPasteboardAccess.shared.async {
            let board = NSPasteboard.general
            board.clearContents()
            board.declareVorssaintSource()
            board.setString(text, forType: .string)
        }
    }
}
