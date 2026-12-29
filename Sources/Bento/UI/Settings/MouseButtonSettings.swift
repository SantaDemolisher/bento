// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

/// Settings > Mouse > Mouse button shortcuts: the switch, one row per mapped
/// button with its recorded combination, and a capture flow that asks for a
/// real press instead of making the user guess button numbers. The Spaces and
/// Mission Control drag (issue #1012) lives at the bottom of the same card,
/// because it hands a button a job the same way and borrows the same capture.
struct MouseButtonShortcutsSection: View {
    /// What the next button pressed is for.
    private enum Capture {
        case shortcut, spaces
    }

    @ObservedObject private var service = MouseButtonShortcutService.shared
    @AppStorage(DefaultsKey.mouseButtonShortcutsEnabled) private var enabled = false
    @AppStorage(DefaultsKey.mouseSpacesGestureEnabled) private var spacesEnabled = false
    @AppStorage(DefaultsKey.mouseSpacesGestureButton) private var spacesButton = 0
    @AppStorage(DefaultsKey.mouseSpacesGestureFollowsDrag) private var spacesFollowsDrag = false
    @State private var mappings = MouseButtonShortcutSupport.decode(
        UserDefaults.standard.dictionary(forKey: DefaultsKey.mouseButtonShortcuts) as? [String: String])
    /// A button that was just captured and is waiting for its first key
    /// combination. Nothing persists until the combination lands, so backing
    /// out leaves no half-made row behind.
    @State private var pendingButton: Int64?
    @State private var capture: Capture?
    @State private var captureFeedback: String?
    @State private var recordingButton: Int64?
    /// The recorder's complaint and the row it belongs to; it stays visible
    /// until that row records again, the same way the shortcut rows behave.
    @State private var recordError: (button: Int64, message: String)?
    private let s = L10n.s
    private let text = FeatureStrings.mouseButtons

    var body: some View {
        SettingsCard(title: text.pageTitle) {
            SettingsSwitch(symbol: "computermouse.fill", title: text.enableLabel, caption: text.enableCaption,
                           key: DefaultsKey.mouseButtonShortcutsEnabled, needsAccessibility: true,
                           changed: {
                               if !enabled { stopCapture(.shortcut) }
                               service.syncWithPreferences()
                           }) {
                VStack(alignment: .leading, spacing: 10) {
                    if mappings.isEmpty, pendingButton == nil { Text(text.emptyCaption).captionStyle() }
                    ForEach(MouseButtonShortcutSupport.sortedButtons(mappings), id: \.self) { button in
                        mappingRow(button, shortcut: mappings[button])
                    }
                    if let pendingButton { mappingRow(pendingButton, shortcut: nil) }
                    if capture == .shortcut {
                        captureRow("Now press an extra button or move the side wheel.", hint: text.captureHint)
                    } else {
                        captureButton(text.addButton, for: .shortcut)
                    }
                }
                .underRowText()
            }
            Divider()
            SettingsSwitch(symbol: "rectangle.3.group", title: text.spacesEnableLabel,
                           caption: text.spacesEnableCaption, key: DefaultsKey.mouseSpacesGestureEnabled,
                           needsAccessibility: true, changed: spacesSwitched) {
                VStack(alignment: .leading, spacing: 10) {
                    spacesRow
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(text.spacesFollowsDragLabel)
                            Caption(text.spacesFollowsDragCaption)
                        }
                        Spacer(minLength: 12)
                        Toggle(text.spacesFollowsDragLabel, isOn: $spacesFollowsDrag).labelsHidden()
                    }
                    if !spacesCommandsAreReachable { Caption(text.spacesShortcutsOffNote, .orange) }
                }
                .underRowText()
            }
            // One exception list for one tap: the service checks these apps
            // before both the shortcut and the drag branch, so the list must
            // be reachable while either switch keeps that check deciding.
            if enabled || spacesEnabled { MouseExceptionsList(scope: .buttonShortcuts) }
        }
        .settingsSectionAnchor(.mouseButtonShortcuts, cornerRadius: 16)
        .onDisappear { stopCapture() }
    }

    // MARK: - Rows

    private func mappingRow(_ button: Int64, shortcut: GlobalShortcut?) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text(MouseButtonShortcutSupport.buttonName(for: button, strings: text))
                Spacer()
                ShortcutRecorderButton(shortcut: shortcut ?? .keepAwakeDefault,
                                       isEnabled: true,
                                       waitingTitle: s.shortcutPressKeys,
                                       emptyTitle: shortcut == nil ? "Set shortcut" : nil,
                                       notCapturedAction: { recordError = (button, s.shortcutNotCaptured) },
                                       recordingChanged: { recording in
                                           recordingButton = recording ? button : nil
                                           if recording { recordError = nil }
                                       },
                                       invalidAction: { recordError = (button, s.shortcutInvalid) },
                                       captureAction: { save(button: button, shortcut: $0) })
                    .frame(width: 108)
                removeButton { remove(button) }
            }
            if let recordError, recordError.button == button {
                Text(recordError.message).captionStyle(.orange)
            } else if recordingButton == button {
                Text(ShortcutRecordingCaption.text(s, canClear: false)).captionStyle()
            }
            if shortcut != nil, RadialMenuSupport.claimsMouseButton(button) {
                Text("This button opens the radial menu now, so the shortcut waits.").captionStyle(.orange)
            }
        }
    }

    private func removeButton(_ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary).frame(width: 22, height: 22)
        }
        .buttonStyle(.plain)
        .help(text.removeButton)
        .accessibilityLabel(text.removeButton)
    }

    private func captureRow(_ waiting: String, hint: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                if service.isRunning {
                    Image(systemName: "circle.dashed").foregroundStyle(.secondary)
                    Text(waiting)
                } else {
                    Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
                    Text("Bento cannot watch the mouse right now.")
                }
                Spacer()
                Button("Cancel") { stopCapture() }
            }
            if let captureFeedback { Text(captureFeedback).captionStyle(.orange) }
            if let hint { Text(hint).captionStyle() }
        }
        .onReceive(service.$lastInputSeen) { if let seen = $0 { buttonSeen(seen) } }
    }

    private func captureButton(_ title: String, for purpose: Capture) -> some View {
        Button { startCapture(purpose) } label: { Label(title, systemImage: "plus") }
    }

    /// The bound button, the capture in progress, or the invitation to pick
    /// one. The same capture the shortcut rows use, so the button is named by
    /// pressing it rather than by counting.
    @ViewBuilder
    private var spacesRow: some View {
        if capture == .spaces {
            captureRow("Now press the middle button or an extra button.")
        } else if spacesButton != 0 {
            HStack(spacing: 8) {
                Text(MouseButtonShortcutSupport.buttonName(for: Int64(spacesButton), strings: text))
                Spacer()
                removeButton {
                    spacesButton = 0
                    service.syncWithPreferences()
                }
            }
        } else {
            captureButton("Choose a button", for: .spaces)
        }
    }

    private func spacesSwitched() {
        if !spacesEnabled {
            stopCapture(.spaces)
            // The row is gone while this switch is off, so a kept binding
            // could only act invisibly: it would refuse the button to shortcut
            // capture, then come back dead under a shortcut recorded meanwhile.
            spacesButton = 0
        }
        service.syncWithPreferences()
    }

    /// Whether the system still has a combination registered for any of the
    /// four commands the drag asks for. With all four switched off there is
    /// nothing left to press, which is worth saying out loud.
    private var spacesCommandsAreReachable: Bool {
        SpaceWindowBridge.spaceShortcut(.left) != nil
            || SpaceWindowBridge.spaceShortcut(.right) != nil
            || SpaceWindowBridge.spaceShortcut(.missionControl) != nil
            || SpaceWindowBridge.spaceShortcut(.appExpose) != nil
    }

    // MARK: - Capture

    private func startCapture(_ purpose: Capture) {
        stopCapture()
        capture = purpose
        service.setCapturing(true, forSpacesGesture: purpose == .spaces)
        if !Permissions.shared.accessibility { Permissions.shared.requestAccessibility() }
    }

    /// Ends the capture, or only the one for `purpose`.
    private func stopCapture(_ purpose: Capture? = nil) {
        guard let capture, purpose == nil || purpose == capture else { return }
        self.capture = nil
        captureFeedback = nil
        service.setCapturing(false)
    }

    /// The drag needs a button that can be held and moved, and one no other
    /// mouse feature is already answering for. A refusal explains itself
    /// instead of leaving the press looking ignored.
    private func buttonSeen(_ button: Int64) {
        let mapped = mappings[button] != nil || pendingButton == button
        switch capture {
        case .shortcut:
            if !MouseButtonShortcutSupport.canMap(button) {
                captureFeedback = "That input cannot take a shortcut. Use an extra button or a side-wheel direction."
            } else if RadialMenuSupport.claimsMouseButton(button) {
                captureFeedback = text.captureWheel
            } else if mapped || (spacesEnabled && Int64(spacesButton) == button) {
                captureFeedback = "That button or direction is already on the list below."
            } else {
                pendingButton = button
                recordError = nil
                stopCapture()
            }
        case .spaces:
            if !MouseSpacesGestureSupport.canBind(button) {
                captureFeedback = "That input cannot be held for a drag. Use the middle button or an extra button."
            } else if RadialMenuSupport.claimsMouseButton(button) {
                captureFeedback = text.captureWheel
            } else if mapped {
                captureFeedback = "That button already has a shortcut. Pick another one."
            } else {
                // Set before the capture ends, so the sync that ends it
                // already sees the new button.
                spacesButton = Int(button)
                stopCapture()
            }
        case nil:
            break
        }
    }

    // MARK: - Persistence

    private func save(button: Int64, shortcut: GlobalShortcut) {
        mappings[button] = shortcut
        if pendingButton == button { pendingButton = nil }
        recordError = nil
        persist()
    }

    private func remove(_ button: Int64) {
        if recordError?.button == button { recordError = nil }
        guard pendingButton != button else {
            pendingButton = nil
            return
        }
        mappings.removeValue(forKey: button)
        persist()
    }

    private func persist() {
        UserDefaults.standard.set(MouseButtonShortcutSupport.encode(mappings),
                                  forKey: DefaultsKey.mouseButtonShortcuts)
        service.syncWithPreferences()
    }
}
