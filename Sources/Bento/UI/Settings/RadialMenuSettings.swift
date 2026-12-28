// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Settings > Radial menu: profiles, colors, shortcuts, the master switch,
/// opening behavior, placement and list of actions per profile.
struct RadialMenuSettings: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var permissions = Permissions.shared
    @ObservedObject private var service = RadialMenuService.shared
    @AppStorage(DefaultsKey.radialMenuEnabled) private var enabled = false
    @AppStorage(DefaultsKey.radialMenuAtPointer) private var atPointer = true
    @AppStorage(DefaultsKey.radialMenuActivationMode) private var activationModeRaw =
        RadialMenuActivationMode.pressOrHold.rawValue
    @AppStorage(DefaultsKey.middleClickEnabled) private var middleClickEnabled = false
    @AppStorage(DefaultsKey.middleClickTapFingers) private var middleClickTapFingers = 0

    @State private var profiles: [RadialMenuProfile] = RadialMenuSupport.decodeProfiles(
        UserDefaults.standard.data(forKey: DefaultsKey.radialMenuProfiles))
    @State private var selectedProfileID: UUID?
    /// The submenu being edited; empty means the root wheel.
    @State private var openSubmenuID: UUID?
    @State private var editing: RadialMenuItem?
    @State private var dragging: RadialMenuItem?
    @State private var showList = false
    @State private var confirmingDeletion: RadialMenuProfile?
    @Environment(\.colorScheme) private var colorScheme

    private var text: RadialMenuFeatureStrings { FeatureStrings.radialMenu(l10n.language) }

    private var selectedProfileIndex: Int { profiles.firstIndex { $0.id == selectedProfileID } ?? 0 }

    private var selectedProfile: RadialMenuProfile {
        profiles.indices.contains(selectedProfileIndex)
            ? profiles[selectedProfileIndex] : RadialMenuProfilePreset.general.createProfile()
    }

    /// Falls back to the root when the drilled submenu no longer exists (a
    /// restored backup can pull it away), so the list never strands empty.
    private var level: [RadialMenuItem] { openSubmenu?.children ?? selectedProfile.items }

    private var openSubmenu: RadialMenuItem? {
        openSubmenuID.flatMap { id in selectedProfile.items.first { $0.id == id } }
    }

    var body: some View {
        Form {
            Section {
                Toggle(text.enableLabel, isOn: $enabled)
                Caption(text.hubDescription)
                if service.registrationFailed {
                    Caption(l10n.s.shortcutInvalid, .orange)
                }
                ChoicePicker(text.activationModeLabel, $activationModeRaw, [
                    (text.activationModePressOrHold, RadialMenuActivationMode.pressOrHold.rawValue),
                    (text.activationModePress, RadialMenuActivationMode.press.rawValue),
                    (text.activationModeHold, RadialMenuActivationMode.hold.rawValue),
                ])
                .disabled(!enabled)
                Caption(text.activationModeCaption)
                ChoicePicker(text.positionLabel, $atPointer,
                             [(text.positionPointer, true), (text.positionCenter, false)])
                .pickerStyle(.segmented)
                Button(text.tryButton) {
                    RadialMenuService.shared.presentPreview(for: selectedProfile)
                }
            } header: {
                Text(text.pageTitle)
            }

            if RadialMenuSupport.needsAccessibility(profiles), !permissions.accessibility {
                Section {
                    PermissionRow(kind: .accessibility)
                    Caption(RadialMenuSupport.usesWindowLayout(selectedProfile.items)
                            ? FeatureStrings.windowLayout(l10n.language).missingPermission
                            : text.permissionCaption)
                }
            }

            Section {
                profileManagementRow
                if enabled, !RadialMenuSupport.hasTrigger(selectedProfile) {
                    Caption(text.profileNoTrigger)
                }
                profileConfigurationRows
            } header: {
                Text(text.profilesHeader)
            }

            Section {
                RadialMenuVisualCanvas(
                    items: level,
                    profileColor: selectedProfile.color.color(for: colorScheme),
                    text: text,
                    openSubmenu: openSubmenu,
                    onSelect: { item in editing = item },
                    onReorder: { moved, target in swap(moved, with: target) },
                    onRemove: { item in remove(id: item.id) },
                    onOpenSubmenu: { item in openSubmenuID = item.id },
                    onBack: showRoot,
                    onAdd: { editing = RadialMenuItem(kind: .app) },
                    onReset: canResetProfile ? { resetToPresetDefaults() } : nil
                )
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))

                Caption(text.canvasHint)

                if level.count < RadialMenuSupport.maxItemsPerWheel {
                    Button(text.addButton, systemImage: "plus") { editing = RadialMenuItem(kind: .app) }
                }

                DisclosureGroup(showList ? text.hideListButton : text.showListButton, isExpanded: $showList) {
                    if let openSubmenu {
                        Button(action: showRoot) {
                            Label("\(text.backButton)  \(openSubmenu.displayName(text))",
                                  systemImage: "chevron.backward")
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Color.accentColor)
                    }
                    if level.isEmpty {
                        Caption(text.emptyCaption)
                    }
                    ForEach(level) { item in
                        RadialItemRow(item: item,
                                      text: text,
                                      dragging: $dragging,
                                      edit: { editing = item },
                                      remove: { remove(id: item.id) },
                                      openChildren: item.kind == .submenu ? { openSubmenuID = item.id } : nil,
                                      moveHandler: { moved, target in move(moved, before: target) })
                    }
                }
            } header: {
                Text(text.actionsHeader)
            } footer: {
                Caption(level.count >= RadialMenuSupport.maxItemsPerWheel ? text.limitCaption : text.hubDescription)
            }
        }
        .formStyle(.grouped)
        .onAppear {
            if selectedProfileID == nil || !profiles.contains(where: { $0.id == selectedProfileID }) {
                selectedProfileID = profiles.first?.id
            }
        }
        .onDrop(of: [UTType.text], delegate: RadialDragCleanupDelegate(dragging: $dragging))
        .sheet(item: $editing) { item in
            let isNew = !level.contains { $0.id == item.id }
            RadialItemEditor(text: text,
                             item: item,
                             isNew: isNew,
                             allowsSubmenu: openSubmenuID == nil,
                             openChildren: item.kind == .submenu ? { openSubmenuID = item.id } : nil,
                             save: { saved in
                                 upsert(saved)
                                 if isNew, saved.kind == .submenu {
                                     openSubmenuID = saved.id
                                 }
                             },
                             delete: isNew ? nil : { remove(id: item.id) })
        }
        .onChange(of: enabled) { _, on in
            RadialMenuService.shared.syncWithPreferences()
            requestAccessibilityIfNeeded(on)
        }
    }

    // MARK: - Profile Rows

    private var profileManagementRow: some View {
        HStack(spacing: 8) {
            Picker(text.profilePickerLabel, selection: Binding(get: { selectedProfile.id }, set: show)) {
                ForEach(profiles) { Text($0.displayName(text)).tag($0.id) }
            }
            .disabled(!enabled)

            Menu {
                ForEach(RadialMenuProfilePreset.allCases) { preset in
                    Button(preset.title(text)) { addProfile(preset: preset) }
                }
            } label: {
                Image(systemName: "plus")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help(text.addProfileButton)
            .disabled(!enabled)

            Button {
                add(selectedProfile.duplicate(named: "\(selectedProfile.displayName(text)) 2"))
            } label: {
                Image(systemName: "plus.square.on.square")
            }
            .buttonStyle(.borderless)
            .help(text.duplicateProfileButton)
            .disabled(!enabled)

            Button { confirmingDeletion = selectedProfile } label: { Image(systemName: "trash") }
            .buttonStyle(.borderless)
            .help(text.deleteProfileButton)
            .disabled(!enabled || profiles.count <= 1)
            .confirmationDialog(
                String(format: text.deleteProfileConfirmFormat, confirmingDeletion?.displayName(text) ?? ""),
                isPresented: $confirmingDeletion.isPresent(),
                titleVisibility: .visible,
                presenting: confirmingDeletion
            ) { profile in
                Button(text.deleteProfileButton, role: .destructive) {
                    deleteProfile(id: profile.id)
                }
                Button(l10n.s.uninstallerCancel, role: .cancel) {}
            } message: { _ in
                Text(text.deleteProfileConfirmMessage)
            }
        }
    }

    @ViewBuilder
    private var profileConfigurationRows: some View {
        let profile = selectedProfile

        TextField(text.profileNameLabel, text: binding(\.name), prompt: Text(text.presetGeneral))
            .disabled(!enabled)

        HStack {
            Text(text.profileColorLabel)
            Spacer()
            RadialMenuColorPicker(selection: binding(\.color), strings: text)
        }
        .disabled(!enabled)

        RadialAppTriggerControls(
            applicationID: binding(\.applicationID),
            swipe: binding(\.swipe, needsAccessibility: { $0 != nil }) { index, direction in
                for other in profiles.indices where direction != nil && other != index
                    && profiles[other].applicationID == profiles[index].applicationID
                    && profiles[other].swipe == direction {
                    profiles[other].swipe = nil
                }
            },
            behavior: binding(\.triggerBehavior)
        )
        .disabled(!enabled)

        ProfileShortcutRow(shortcutValue: binding(\.shortcut), isEnabled: enabled, text: text, l10n: l10n) {
            shortcutConflictTitle($0, excluding: profile.id)
        }

        // One wheel owns each button: claiming it here releases the others.
        Picker(text.profileMouseTriggerLabel, selection: binding(
            \.mouseButton, needsAccessibility: { RadialMenuMouseTrigger.sanitized($0) != .off }) { index, trigger in
                profiles = RadialMenuSupport.assigning(mouseButton: trigger, to: profiles[index].id, in: profiles)
            }) {
            Text(text.mouseTriggerOff).tag(RadialMenuMouseTrigger.off.rawValue)
            ForEach(Array(MouseButtonShortcutSupport.buttonRange), id: \.self) { button in
                Text(mouseTriggerName(for: button))
                    .tag(RadialMenuMouseTrigger.button(button).rawValue)
            }
        }
        .disabled(!enabled)

        Caption(text.mouseTriggerRequirement)

        if RadialMenuMouseTrigger.sanitized(profile.mouseButton) != .off {
            if let button = RadialMenuMouseTrigger.sanitized(profile.mouseButton).buttonNumber,
               button == MouseButtonShortcutSupport.backButtonNumber
                || button == MouseButtonShortcutSupport.forwardButtonNumber {
                Caption(text.mouseTriggerWarning)
            }
            buttonTestRow(for: profile.mouseButton)
        }

        Toggle(text.trackpadTapLabel, isOn: binding(\.trackpadTap, needsAccessibility: { $0 }) { index, on in
            for other in profiles.indices where profiles[other].applicationID == profiles[index].applicationID {
                profiles[other].trackpadTap = on && other == index
            }
        })
        .disabled(!enabled)

        if profile.trackpadTap, MiddleClickSupport.radialMenuTapFingers(
            radialMenuWantsTap: true,
            middleClickTapFingers: AppFeature.middleClick.isAvailable && middleClickEnabled
                ? middleClickTapFingers : 0) == 0 {
            Caption(text.trackpadTapConflict, .orange)
        }
    }

    // MARK: - Mutations (every change lands in defaults right away)

    /// One property of the selected wheel. `claimed` settles what the new
    /// value means for the other wheels.
    private func binding<Value>(_ property: WritableKeyPath<RadialMenuProfile, Value>,
                                needsAccessibility: @escaping (Value) -> Bool = { _ in false },
                                claimed: @escaping (_ index: Int, Value) -> Void = { _, _ in }) -> Binding<Value> {
        let index = selectedProfileIndex
        return Binding(get: { selectedProfile[keyPath: property] }, set: { value in
            guard profiles.indices.contains(index) else { return }
            profiles[index][keyPath: property] = value
            claimed(index, value)
            persist()
            if needsAccessibility(value), !permissions.accessibility { permissions.requestAccessibility() }
        })
    }

    private func showRoot() {
        openSubmenuID = nil
        dragging = nil
    }

    private func show(_ id: UUID) {
        selectedProfileID = id
        showRoot()
    }

    private func addProfile(preset: RadialMenuProfilePreset) {
        add(preset.createProfile(name: preset == .general ? "\(text.presetGeneral) \(profiles.count + 1)"
                                 : preset.title(text)))
    }

    private func add(_ profile: RadialMenuProfile) {
        profiles.append(profile)
        show(profile.id)
        persist()
    }

    /// Deletes the profile the user confirmed, which the selection may no
    /// longer point at by the time the dialog closes.
    private func deleteProfile(id: UUID) {
        guard profiles.count > 1, let index = profiles.firstIndex(where: { $0.id == id }) else { return }
        profiles.remove(at: index)
        let nextIndex = min(index, profiles.count - 1)
        selectedProfileID = profiles[nextIndex].id
        openSubmenuID = nil
        dragging = nil
        persist()
    }

    /// The starter set the selected wheel came from. Wheels created since the
    /// profiles arrived carry it; an older one is matched by its name, which
    /// only answers while that name is still the preset's own in the language
    /// it was created in. Nothing else is a safe guess: falling back to one
    /// particular starter set replaced a renamed wheel's actions with another
    /// wheel's.
    private var resolvedPreset: RadialMenuProfilePreset? {
        let current = selectedProfile
        if let stored = current.preset, let preset = RadialMenuProfilePreset(rawValue: stored) {
            return preset
        }
        return RadialMenuProfilePreset.allCases.first { preset in
            preset.title(text).caseInsensitiveCompare(current.name) == .orderedSame
                || preset.id.caseInsensitiveCompare(current.name) == .orderedSame
        }
    }

    /// Restoring the actions is offered on the wheel itself, and only when the
    /// set to restore is known. A submenu is the person's own list, so there is
    /// nothing to put back into it.
    private var canResetProfile: Bool { openSubmenuID == nil && resolvedPreset != nil }

    private func resetToPresetDefaults() {
        guard profiles.indices.contains(selectedProfileIndex),
              let preset = resolvedPreset else { return }
        profiles[selectedProfileIndex].items = preset.makeItems()
        showRoot()
        persist()
    }

    private func setLevel(_ new: [RadialMenuItem]) {
        guard profiles.indices.contains(selectedProfileIndex) else { return }
        if let openSubmenuID, let index = profiles[selectedProfileIndex].items.firstIndex(where: { $0.id == openSubmenuID }) {
            profiles[selectedProfileIndex].items[index].children = new
        } else {
            profiles[selectedProfileIndex].items = new
        }
        persist()
    }

    private func upsert(_ item: RadialMenuItem) {
        RadialMenuIconStore.invalidate(item.payload)
        var new = level
        if let index = new.firstIndex(where: { $0.id == item.id }) { new[index] = item } else { new.append(item) }
        setLevel(new)
    }

    private func remove(id: UUID) {
        setLevel(level.filter { $0.id != id })
    }

    private func move(_ moved: RadialMenuItem, before target: RadialMenuItem) {
        rearrange(moved, target) { $0.move(fromOffsets: IndexSet(integer: $1), toOffset: $2 > $1 ? $2 + 1 : $2) }
    }

    private func swap(_ first: RadialMenuItem, with second: RadialMenuItem) {
        rearrange(first, second) { $0.swapAt($1, $2) }
    }

    private func rearrange(_ first: RadialMenuItem, _ second: RadialMenuItem,
                           _ change: (inout [RadialMenuItem], _ from: Int, _ to: Int) -> Void) {
        var new = level
        guard let from = new.firstIndex(where: { $0.id == first.id }),
              let to = new.firstIndex(where: { $0.id == second.id }), from != to else { return }
        change(&new, from, to)
        setLevel(new)
    }

    private func persist() {
        UserDefaults.standard.set(RadialMenuSupport.encodeProfiles(profiles), forKey: DefaultsKey.radialMenuProfiles)
        RadialMenuService.shared.syncWithPreferences()
    }

    /// Who already answers to a combination, named the way the other shortcut
    /// rows name it. The other wheels come from this page's own list, and
    /// everything else from the same checks those rows run.
    private func shortcutConflictTitle(_ shortcut: GlobalShortcut, excluding profileID: UUID) -> String? {
        if let other = RadialMenuSupport.profile(using: shortcut, in: profiles, excluding: profileID) {
            return other.displayName(text)
        }
        return GlobalShortcutRole.claimant(for: shortcut, excluding: .role(.radialMenu))?.title
    }

    private func requestAccessibilityIfNeeded(_ on: Bool) {
        guard on, RadialMenuSupport.needsAccessibility(profiles), !permissions.accessibility else { return }
        permissions.requestAccessibility()
    }

    private func mouseTriggerName(for button: Int64) -> String {
        switch button {
        case MouseButtonShortcutSupport.backButtonNumber: return text.mouseTriggerBack
        case MouseButtonShortcutSupport.forwardButtonNumber: return text.mouseTriggerForward
        default:
            return MouseButtonShortcutSupport.buttonName(
                for: button, strings: FeatureStrings.mouseButtons(l10n.language))
        }
    }

    private func buttonTestRow(for triggerRaw: String) -> some View {
        let seen = service.lastMouseButtonSeen
        let expected = RadialMenuMouseTrigger.sanitized(triggerRaw).buttonNumber
        let state: (icon: String, tint: Color, message: String) = {
            if !service.isWatchingMouseButton {
                return ("exclamationmark.circle.fill", .orange, text.buttonTestBlind)
            }
            guard let seen else {
                return ("circle.dashed", .secondary, text.buttonTestWaiting)
            }
            if let expected, Int64(seen) == expected {
                return ("checkmark.circle.fill", .green, text.buttonTestSeen)
            }
            return ("exclamationmark.circle.fill", .orange, text.buttonTestOther)
        }()
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: state.icon)
                    .foregroundStyle(state.tint)
                Text(text.buttonTestLabel)
                Spacer()
                Text(state.message)
                    .foregroundStyle(.secondary)
            }
            Caption(text.buttonTestHint)
        }
        .onAppear { RadialMenuService.shared.setReportingMouseButtons(true) }
        .onDisappear { RadialMenuService.shared.setReportingMouseButtons(false) }
    }
}

// MARK: - Color Picker

private struct RadialMenuColorPicker: View {
    @Binding var selection: RadialMenuColor
    let strings: RadialMenuFeatureStrings
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 6) {
            ForEach(RadialMenuColor.allCases) { color in
                Button {
                    selection = color
                } label: {
                    ZStack {
                        Circle()
                            .fill(color.color(for: colorScheme))
                            .frame(width: 16, height: 16)
                        if selection == color {
                            Circle()
                                .strokeBorder(Color.white.opacity(colorScheme == .light ? 0.9 : 0.8), lineWidth: 2)
                                .frame(width: 12, height: 12)
                            Circle()
                                .strokeBorder(color.color(for: colorScheme), lineWidth: 1.5)
                                .frame(width: 20, height: 20)
                        }
                    }
                    .frame(width: 22, height: 22)
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(color.title(strings))
                .accessibilityLabel(color.title(strings))
            }
        }
    }
}

// MARK: - Profile Shortcut Row

private struct ProfileShortcutRow: View {
    @Binding var shortcutValue: String
    let isEnabled: Bool
    let text: RadialMenuFeatureStrings
    let l10n: L10n
    /// Names whoever already answers to a combination, or nil when it is free.
    let conflictTitle: (GlobalShortcut) -> String?

    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(text.profileShortcutLabel)
                Spacer()
                ShortcutRecorderButton(
                    shortcut: GlobalShortcut(storageValue: shortcutValue) ?? .radialMenuDefault,
                    isEnabled: isEnabled,
                    waitingTitle: l10n.s.shortcutPressKeys,
                    emptyTitle: shortcutValue.isEmpty ? l10n.s.shortcutNone : nil,
                    clearAction: {
                        shortcutValue = ""
                        message = nil
                    },
                    notCapturedAction: { message = l10n.s.shortcutNotCaptured },
                    recordingChanged: { if $0 { message = nil } },
                    invalidAction: { message = l10n.s.shortcutInvalid },
                    captureAction: { newShortcut in
                        message = conflictTitle(newShortcut).map { String(format: l10n.s.shortcutConflictFormat, $0) }
                        if message == nil { shortcutValue = newShortcut.storageValue }
                    }
                )
                .frame(width: 130)
            }
            if let message {
                Caption(message, .orange)
            }
        }
    }
}

// MARK: - Row

private extension RadialMenuItem.Kind {
    func title(_ text: RadialMenuFeatureStrings) -> String {
        switch self {
        case .app: return text.kindApp
        case .file: return text.kindFile
        case .url: return text.kindURL
        case .shortcut: return text.kindShortcut
        case .appleScript: return "AppleScript"
        case .delay: return "Delay"
        case .tool: return text.kindTool
        case .quickToggle: return FeatureStrings.quickToggles(L10n.shared.language).pageTitle
        case .windowLayout: return FeatureStrings.windowLayout(L10n.shared.language).title
        case .media: return text.kindMedia
        case .submenu: return text.kindSubmenu
        }
    }
}

private struct RadialItemRow: View {
    let item: RadialMenuItem
    let text: RadialMenuFeatureStrings
    @Binding var dragging: RadialMenuItem?
    let edit: () -> Void
    let remove: () -> Void
    let openChildren: (() -> Void)?
    let moveHandler: (RadialMenuItem, RadialMenuItem) -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(.tertiary)
            Button(action: edit) {
                HStack(spacing: 10) {
                    badge
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.displayName(text))
                        Caption(item.kind.title(text))
                    }
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if let openChildren {
                Button(action: openChildren) {
                    HStack(spacing: 5) {
                        Text(text.editActionsButton)
                        Image(systemName: "chevron.forward")
                    }
                }
                .buttonStyle(.borderless)
                .help(text.editActionsButton)
            }
        }
        .opacity(dragging == item ? 0.45 : 1)
        .contentShape(Rectangle())
        .onDrag {
            dragging = item
            return NSItemProvider(object: item.id.uuidString as NSString)
        }
        .onDrop(of: [UTType.text], delegate: RadialItemDropDelegate(target: item,
                                                                    dragging: $dragging,
                                                                    moveHandler: moveHandler))
        .contextMenu {
            Button(text.deleteButton, role: .destructive) {
                dragging = nil
                remove()
            }
        }
    }

    @ViewBuilder
    private var badge: some View {
        if item.usesFileIcon {
            Image(nsImage: RadialMenuIconStore.fileIcon(for: item.payload))
                .resizable()
                .interpolation(.high)
                .frame(width: 26, height: 26)
                .frame(width: 30, height: 30)
        } else {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Theme.spaceGradient)
                .frame(width: 30, height: 30)
                .overlay(
                    Image(systemName: item.effectiveSymbolName)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                )
        }
    }
}

private struct RadialDragCleanupDelegate: DropDelegate {
    @Binding var dragging: RadialMenuItem?

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        dragging = nil
        return true
    }
}

private struct RadialItemDropDelegate: DropDelegate {
    let target: RadialMenuItem
    @Binding var dragging: RadialMenuItem?
    let moveHandler: (RadialMenuItem, RadialMenuItem) -> Void

    func dropEntered(info: DropInfo) {
        guard let dragging, dragging != target else { return }
        withAnimation(.easeInOut(duration: 0.12)) {
            moveHandler(dragging, target)
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        dragging = nil
        return true
    }
}

// MARK: - Editor sheet

private struct RadialItemEditor: View {
    let text: RadialMenuFeatureStrings
    @State var item: RadialMenuItem
    let isNew: Bool
    let allowsSubmenu: Bool
    var openChildren: (() -> Void)? = nil
    let save: (RadialMenuItem) -> Void
    let delete: (() -> Void)?

    @ObservedObject private var l10n = L10n.shared
    @Environment(\.dismiss) private var dismiss
    /// What the line under the form is saying about the shortcut field: the
    /// calm hint while it listens, or the reason a press did not stick.
    @State private var shortcutMessage: (text: String, isProblem: Bool)?
    @State private var isFetchingFavicon = false
    /// Whether the last fetch brought an icon back.
    @State private var faviconFetched: Bool?

    private var availableTools: [RadialMenuTool] {
        RadialMenuTool.allCases.filter { $0.isRunnable() }
    }

    private var availableQuickToggles: [RadialMenuQuickToggle] {
        RadialMenuQuickToggle.allCases.filter { $0.feature.isAvailable }
    }

    private var offeredKinds: [RadialMenuItem.Kind] {
        let missing: [(RadialMenuItem.Kind, Bool)] = [
            (.tool, availableTools.isEmpty), (.quickToggle, availableQuickToggles.isEmpty),
            (.windowLayout, !AppFeature.windowLayout.isAvailable), (.submenu, !allowsSubmenu)]
        return [.app, .file, .url, .shortcut, .appleScript, .delay, .tool, .quickToggle, .windowLayout, .media,
                .submenu]
            .filter { kind in !missing.contains { $0 == (kind, true) } }
    }

    private var urlIsInvalid: Bool {
        item.kind == .url && RadialMenuSupport.normalizedURL(item.payload) == nil
    }

    // The same rule sanitized() applies, so the editor can never save an item
    // the wheel would silently drop.
    private var saveDisabled: Bool {
        !RadialMenuSupport.isValidPayload(item)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(isNew ? text.addButton : item.displayName(text))
                .font(.headline)

            Form {
                Picker(text.actionLabel, selection: kindBinding) {
                    ForEach(offeredKinds, id: \.self) { Text($0.title(text)).tag($0) }
                }

                payloadEditor

                TextField(text.nameLabel, text: $item.name, prompt: Text(text.automaticLabel))

                RadialSymbolPicker(text: text, item: $item)
            }
            .formStyle(.columns)

            if urlIsInvalid, !item.payload.isEmpty {
                Caption(text.urlInvalid, .orange)
            }
            if item.kind == .shortcut, let shortcutMessage {
                Caption(shortcutMessage.text, shortcutMessage.isProblem ? Color.orange : .secondary)
            }
            if item.kind == .submenu {
                Caption(text.submenuCaption)
                if let openChildren {
                    Button {
                        dismiss()
                        openChildren()
                    } label: {
                        HStack(spacing: 4) {
                            Text(text.editActionsButton)
                            Image(systemName: "chevron.forward")
                        }
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.accentColor)
                }
            }

            HStack {
                if let delete {
                    Button(text.deleteButton, role: .destructive) {
                        delete()
                        dismiss()
                    }
                }
                Spacer()
                Button(l10n.s.uninstallerCancel) { dismiss() }
                Button(text.saveButton) {
                    var saved = item
                    saved.name = item.name.trimmingCharacters(in: .whitespaces)
                    save(saved)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(saveDisabled)
            }
        }
        .padding(18)
        .frame(width: 440)
    }

    /// Changing the action type clears targets that no longer make sense but
    /// keeps the custom name and icon.
    private var kindBinding: Binding<RadialMenuItem.Kind> {
        Binding(get: { item.kind }, set: { kind in
            guard kind != item.kind else { return }
            item.kind = kind
            shortcutMessage = nil
            faviconFetched = nil
            if kind != .url { item.customIconData = nil }
            switch kind {
            case .tool: item.payload = availableTools.first?.rawValue ?? ""
            case .quickToggle: item.payload = availableQuickToggles.first?.rawValue ?? ""
            case .windowLayout: item.payload = WindowLayoutAction.leftHalf.rawValue
            case .media: item.payload = RadialMenuMediaKey.playPause.rawValue
            default: item.payload = ""
            }
            if kind != .submenu { item.children = [] }
        })
    }

    @ViewBuilder
    private var payloadEditor: some View {
        switch item.kind {
        case .app:
            LabeledContent(text.kindApp) {
                Button(chooseTitle) { choose(applications: true) }
            }
        case .file:
            LabeledContent(text.kindFile) {
                Button(chooseTitle) { choose(applications: false) }
            }
        case .url:
            VStack(alignment: .leading, spacing: 6) {
                TextField(text.kindURL, text: $item.payload, prompt: Text(text.urlPlaceholder))
                    .onChange(of: item.payload) { _, _ in faviconFetched = nil }

                HStack(spacing: 8) {
                    Button(action: fetchWebsiteFavicon) {
                        if isFetchingFavicon {
                            HStack(spacing: 4) {
                                ProgressView().controlSize(.small)
                                Text(text.fetchFaviconLoading)
                            }
                        } else {
                            Text(text.fetchFaviconButton)
                        }
                    }
                    .disabled(isFetchingFavicon || item.payload.trimmingCharacters(in: .whitespaces).isEmpty || urlIsInvalid)

                    if let faviconFetched {
                        HStack(spacing: 4) {
                            Image(systemName: faviconFetched ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(faviconFetched ? .green : .orange)
                            Caption(faviconFetched ? text.fetchFaviconSuccess : text.fetchFaviconError,
                                    faviconFetched ? Color.secondary : .orange)
                        }
                    }
                }

                Caption(text.fetchFaviconDisclaimer)
            }
        case .appleScript:
            RadialAppleScriptEditor(source: $item.payload)
        case .delay:
            TextField("Delay in seconds (0.05–30)", text: $item.payload)
                .textFieldStyle(.roundedBorder)
            Caption("Delay pauses a direct action sequence before its next action.")
        case .shortcut:
            LabeledContent(text.kindShortcut) {
                ShortcutRecorderButton(shortcut: GlobalShortcut(storageValue: item.payload) ?? .radialMenuDefault,
                                       isEnabled: true,
                                       waitingTitle: l10n.s.shortcutPressKeys,
                                       emptyTitle: item.payload.isEmpty ? l10n.s.shortcutNone : nil,
                                       clearAction: {
                                           item.payload = ""
                                           shortcutMessage = nil
                                       },
                                       notCapturedAction: { shortcutMessage = (l10n.s.shortcutNotCaptured, true) },
                                       recordingChanged: { recording in
                                           shortcutMessage = recording
                                               ? (ShortcutRecordingCaption.text(l10n.s, canClear: true), false) : nil
                                       },
                                       invalidAction: { shortcutMessage = (l10n.s.shortcutInvalid, true) },
                                       captureAction: {
                                           item.payload = $0.storageValue
                                           shortcutMessage = nil
                                       })
                    .frame(width: 108)
            }
        case .tool:
            Picker(text.toolLabel, selection: $item.payload) {
                ForEach(availableTools) { tool in
                    Text(tool.feature.hubTitle(l10n.s, hub: FeatureStrings.hub(l10n.language)))
                        .tag(tool.rawValue)
                }
            }
        case .quickToggle:
            let quickToggleText = FeatureStrings.quickToggles(l10n.language)
            Picker(quickToggleText.pageTitle, selection: $item.payload) {
                ForEach(availableQuickToggles) { action in
                    Label(action.radialTitle, systemImage: action.symbolName)
                        .tag(action.rawValue)
                }
            }
        case .windowLayout:
            let windowText = FeatureStrings.windowLayout(l10n.language)
            Picker(windowText.title, selection: $item.payload) {
                ForEach(WindowLayoutAction.allCases) { action in
                    Label(action.title(windowText), systemImage: action.symbolName)
                        .tag(action.rawValue)
                }
            }
        case .media:
            ChoicePicker(text.mediaLabel, $item.payload, [
                (text.mediaPlayPause, RadialMenuMediaKey.playPause.rawValue),
                (text.mediaPrevious, RadialMenuMediaKey.previousTrack.rawValue),
                (text.mediaNext, RadialMenuMediaKey.nextTrack.rawValue),
                (text.mediaNowPlaying, RadialMenuMediaKey.nowPlaying.rawValue),
            ])
        case .submenu:
            EmptyView()
        }
    }

    private var chooseTitle: String {
        if item.payload.isEmpty { return text.chooseButton }
        return RadialMenuIconStore.fileName(for: item.payload)
    }

    private func choose(applications: Bool) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseFiles = true
        panel.canChooseDirectories = !applications
        if applications {
            panel.allowedContentTypes = [.applicationBundle]
            panel.directoryURL = URL(fileURLWithPath: "/Applications")
        }
        NSApp.activate(ignoringOtherApps: true)
        // Run from this sheet as an app-wide modal, the panel was placed
        // where macOS last kept it, which can be off every screen: then each
        // click beeps, Quit is refused and the editor seems frozen. Attached
        // to the editor's own window it always opens over it.
        guard let window = NSApp.keyWindow, window.isVisible else {
            guard panel.runModal() == .OK, let url = panel.url else { return }
            applyChosen(url)
            return
        }
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            applyChosen(url)
        }
    }

    private func applyChosen(_ url: URL) {
        RadialMenuIconStore.invalidate(item.payload)
        item.payload = url.path
    }

    private func fetchWebsiteFavicon() {
        guard !item.payload.isEmpty, !urlIsInvalid else { return }
        isFetchingFavicon = true
        faviconFetched = nil

        RadialMenuFaviconFetcher.fetchFavicon(for: item.payload) { result in
            isFetchingFavicon = false
            switch result {
            case .success(let data):
                item.customIconData = data
                item.symbolName = ""
                RadialMenuIconStore.invalidate(item: item)
                faviconFetched = true
            case .failure:
                faviconFetched = false
            }
        }
    }
}

// MARK: - Icon picker

/// "Automatic" plus a small curated grid; automatic means the real app or
/// file icon when the target has one, or the action's own symbol.
private struct RadialSymbolPicker: View {
    let text: RadialMenuFeatureStrings
    @Binding var item: RadialMenuItem

    private static let symbols = RadialMenuSupport.symbolNames.filter {
        NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil
    }

    private let columns = [GridItem(.adaptive(minimum: 34), spacing: 6)]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(text.iconLabel)
            LazyVGrid(columns: columns, alignment: .leading, spacing: 6) {
                iconButton(symbol: nil)
                ForEach(Self.symbols, id: \.self) { symbol in
                    iconButton(symbol: symbol)
                }
            }
        }
    }

    @ViewBuilder
    private func iconButton(symbol: String?) -> some View {
        let selected = symbol == nil ? item.symbolName.isEmpty : item.symbolName == symbol
        Button {
            item.symbolName = symbol ?? ""
        } label: {
            Group {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 14, weight: .semibold))
                } else if item.kind == .app || item.kind == .file, !item.payload.isEmpty {
                    picture(RadialMenuIconStore.fileIcon(for: item.payload))
                } else if let customImage = RadialMenuIconStore.customIcon(for: item) {
                    picture(customImage)
                } else {
                    Image(systemName: item.defaultSymbolName)
                        .font(.system(size: 14, weight: .semibold))
                }
            }
            .frame(width: 34, height: 30)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(selected ? Color.accentColor.opacity(0.14) : Color.secondary.opacity(0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor.opacity(0.75) : Color.secondary.opacity(0.13),
                                  lineWidth: selected ? 1.2 : 1)
            )
        }
        .buttonStyle(.plain)
        .help(symbol ?? text.automaticLabel)
    }

    private func picture(_ image: NSImage) -> some View {
        Image(nsImage: image).resizable().interpolation(.high).frame(width: 20, height: 20)
    }
}
