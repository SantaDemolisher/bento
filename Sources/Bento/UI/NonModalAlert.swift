// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit

/// Shows an `NSAlert` in its own window, without a modal session, so
/// default-mode timers and main-queue work keep running while it is open.
/// The response arrives in `completion`.
final class NonModalAlert: NSObject {
    /// Open alerts own their presentation until they answer.
    private static var open: [NonModalAlert] = []

    let alert: NSAlert
    private let retained: [AnyObject]
    private var completion: ((NSApplication.ModalResponse) -> Void)?

    private init(alert: NSAlert, retained: [AnyObject],
                 completion: @escaping (NSApplication.ModalResponse) -> Void) {
        self.alert = alert
        self.retained = retained
        self.completion = completion
    }

    /// `retaining` keeps weakly referenced objects alive until the alert answers.
    @discardableResult
    static func present(_ alert: NSAlert,
                        retaining retained: [AnyObject] = [],
                        show: (NSWindow) -> Void = { window in
                            window.center()
                            window.makeKeyAndOrderFront(nil)
                        },
                        completion: @escaping (NSApplication.ModalResponse) -> Void) -> NonModalAlert {
        let presentation = NonModalAlert(alert: alert, retained: retained, completion: completion)
        // An alert without buttons shows an implicit OK; add it so it responds.
        if alert.buttons.isEmpty {
            alert.addButton(withTitle: Bundle(for: NSAlert.self)
                .localizedString(forKey: "OK", value: "OK", table: "Common"))
        }
        for button in alert.buttons {
            button.target = presentation
            button.action = #selector(respond(_:))
        }
        alert.layout()
        alert.window.level = .modalPanel
        alert.window.hidesOnDeactivate = false
        open.append(presentation)
        show(alert.window)
        return presentation
    }

    var isOpen: Bool { completion != nil }

    /// Closes the alert as if `response` had been chosen.
    func dismiss(with response: NSApplication.ModalResponse) {
        guard let completion else { return }
        self.completion = nil
        alert.window.orderOut(nil)
        Self.open.removeAll { $0 === self }
        completion(response)
    }

    @objc private func respond(_ sender: NSButton) {
        guard let index = alert.buttons.firstIndex(of: sender) else { return }
        dismiss(with: NSApplication.ModalResponse(
            rawValue: NSApplication.ModalResponse.alertFirstButtonReturn.rawValue + index))
    }
}
