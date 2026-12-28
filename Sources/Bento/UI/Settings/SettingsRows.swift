// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import SwiftUI

/// The small print under a control: what it does, or in orange or red what is
/// wrong with it.
struct Caption: View {
    let text: String
    var color: Color?

    init(_ text: String, _ color: Color? = nil) {
        self.text = text
        self.color = color
    }

    var body: some View {
        Text(text).captionStyle(color).fixedSize(horizontal: false, vertical: true)
    }
}

extension View {
    func captionStyle(_ color: Color? = nil) -> some View {
        font(.caption).foregroundStyle(color.map(AnyShapeStyle.init) ?? AnyShapeStyle(.secondary))
    }
}

/// The green line that says a feature is running right now.
struct ActiveNowLabel: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Label(text, systemImage: "checkmark.circle.fill").captionStyle(.green)
    }
}

/// A switch kept under one preference key, with its explanation. In a form
/// the two are rows of their own, or one row when `together`.
struct SettingsToggle: View {
    let title: String
    let caption: String?
    let together: Bool
    let needsAccessibility: Bool
    let changed: () -> Void
    @AppStorage private var isOn: Bool

    /// `needsAccessibility` asks macOS for the grant as the switch goes on.
    init(_ title: String, _ key: String, caption: String? = nil, together: Bool = false,
         needsAccessibility: Bool = false, changed: @escaping () -> Void = {}) {
        self.title = title
        self.caption = caption
        self.together = together
        self.needsAccessibility = needsAccessibility
        self.changed = changed
        _isOn = AppStorage(wrappedValue: false, key)
    }

    var body: some View {
        if together {
            VStack(alignment: .leading, spacing: 3) { rows }
        } else {
            rows
        }
    }

    @ViewBuilder
    private var rows: some View {
        Toggle(title, isOn: $isOn)
            .onChange(of: isOn) { _, on in
                changed()
                if needsAccessibility, on { Permissions.shared.requestAccessibility() }
            }
        if let caption { Caption(caption) }
    }
}

/// The same switch as a row of a card: icon, title, caption, and the switch at
/// the trailing edge.
struct SettingsSwitch: View {
    let symbol: String?
    let title: String
    let badge: String?
    let caption: String?
    let needsAccessibility: Bool
    let changed: () -> Void
    @AppStorage private var isOn: Bool

    init(symbol: String?, title: String, badge: String? = nil, caption: String? = nil, key: String,
         needsAccessibility: Bool = false, changed: @escaping () -> Void = {}) {
        self.symbol = symbol
        self.title = title
        self.badge = badge
        self.caption = caption
        self.needsAccessibility = needsAccessibility
        self.changed = changed
        _isOn = AppStorage(wrappedValue: false, key)
    }

    var body: some View {
        SettingsRow(symbol: symbol, title: title, badge: badge, caption: caption) {
            Toggle(title, isOn: $isOn).labelsHidden().toggleStyle(.switch)
        }
        .onChange(of: isOn) { _, on in
            changed()
            if needsAccessibility, on { Permissions.shared.requestAccessibility() }
        }
    }
}

/// A picker over a short list of named values.
struct ChoicePicker<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let choices: [(label: String, value: Value)]

    init(_ title: String, _ selection: Binding<Value>, _ choices: [(label: String, value: Value)]) {
        self.title = title
        _selection = selection
        self.choices = choices
    }

    var body: some View {
        Picker(title, selection: $selection) {
            ForEach(choices, id: \.value) { Text($0.label).tag($0.value) }
        }
    }
}

extension Binding {
    /// Reads and writes only what the feature accepts.
    func sanitized(_ sanitize: @escaping (Value) -> Value) -> Binding<Value> {
        Binding(get: { sanitize(wrappedValue) }, set: { wrappedValue = sanitize($0) })
    }
}

/// A whole number typed into a small field that refuses anything out of range.
struct NumberField: View {
    @Binding var value: Int
    let formatter: NumberFormatter
    let width: CGFloat

    init(_ value: Binding<Int>, in range: ClosedRange<Int>, width: CGFloat) {
        _value = value
        self.width = width
        formatter = NumberFormatter()
        formatter.numberStyle = .none
        formatter.minimum = NSNumber(value: range.lowerBound)
        formatter.maximum = NSNumber(value: range.upperBound)
        formatter.usesGroupingSeparator = false
    }

    var body: some View {
        TextField("", value: $value, formatter: formatter)
            .textFieldStyle(.roundedBorder)
            .frame(width: width)
    }
}

extension View {
    /// Keeps a stored value inside what the feature accepts, whoever wrote it.
    func sanitizing<Value: Equatable>(_ value: Binding<Value>, _ sanitized: @escaping (Value) -> Value,
                                      changed: @escaping () -> Void = {}) -> some View {
        onAppear { value.wrappedValue = sanitized(value.wrappedValue) }
            .onChange(of: value.wrappedValue) { _, new in
                if sanitized(new) != new { value.wrappedValue = sanitized(new) }
                changed()
            }
    }
}

/// A shortcut that can be switched off: the switch, the recorder, and a line
/// when macOS would not register the combination.
struct ShortcutToggle: View {
    let title: String
    let role: GlobalShortcutRole
    var label: String?
    var caption: String?
    /// Whether the feature the shortcut opens is on.
    var available = true
    let failed: Bool
    let sync: () -> Void
    private let key: String
    @AppStorage private var isOn: Bool

    init(_ title: String, _ key: String, role: GlobalShortcutRole, label: String? = nil, caption: String? = nil,
         available: Bool = true, failed: Bool, sync: @escaping () -> Void) {
        self.title = title
        self.key = key
        self.role = role
        self.label = label
        self.caption = caption
        self.available = available
        self.failed = failed
        self.sync = sync
        _isOn = AppStorage(wrappedValue: false, key)
    }

    var body: some View {
        SettingsToggle(title, key, caption: caption, changed: sync)
        ShortcutPreferenceRow(role: role, isEnabled: available && isOn, label: label, onChange: sync)
        if available, isOn, failed { ShortcutUnavailable() }
    }
}

struct ShortcutUnavailable: View {
    var body: some View { Caption(L10n.shared.s.shortcutUnavailable, .orange) }
}

/// Asks for a permission the page's feature is on without. Shows nothing once
/// macOS has granted it, or while nothing needs it.
struct NeededPermission<Extra: View>: View {
    enum Place {
        case row, card, titledCard, section
    }

    let kind: PermissionKind
    let isNeeded: Bool
    let place: Place
    let extra: Extra
    @ObservedObject private var permissions = Permissions.shared

    init(_ kind: PermissionKind, when isNeeded: Bool = true, in place: Place = .section,
         @ViewBuilder extra: () -> Extra) {
        self.kind = kind
        self.isNeeded = isNeeded
        self.place = place
        self.extra = extra()
    }

    var body: some View {
        if isNeeded, !permissions.has(kind) {
            let title = L10n.shared.s.permissionRequired
            switch place {
            case .row: PermissionRow(kind: kind)
            case .card: SettingsCard { PermissionRow(kind: kind) }
            case .titledCard: SettingsCard(title: title) { PermissionRow(kind: kind) }
            case .section:
                Section(title) {
                    PermissionRow(kind: kind)
                    extra
                }
            }
        }
    }
}

extension NeededPermission where Extra == EmptyView {
    init(_ kind: PermissionKind, when isNeeded: Bool = true, in place: Place = .section) {
        self.init(kind, when: isNeeded, in: place) { EmptyView() }
    }
}

extension Permissions {
    /// The prompt and the pane that grants it, for a feature just switched on.
    func guideToAccessibility() {
        guard !accessibility else { return }
        requestAccessibility()
        openAccessibilitySettings()
    }

    func has(_ kind: PermissionKind) -> Bool {
        switch kind {
        case .accessibility: return accessibility
        case .screenRecording: return screenRecording
        case .microphone: return microphone == .granted
        }
    }
}

/// A numbered or symbol bullet in a "how it works" list.
struct HowToRow: View {
    let symbol: String
    let text: String

    init(_ symbol: String, _ text: String) {
        self.symbol = symbol
        self.text = text
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            if symbol.count == 1 {
                Text(symbol)
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(width: 18, height: 18)
                    .background(Circle().fill(Color.accentColor))
            } else {
                Image(systemName: symbol).font(.system(size: 12)).foregroundStyle(.tint).frame(width: 18)
            }
            Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A page's name and one line about it.
struct PageHeader: View {
    let title: String
    let caption: String

    init(_ title: String, _ caption: String) {
        self.title = title
        self.caption = caption
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.title2.bold())
            Text(caption).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A scrolling page of cards kept to a readable width.
struct SettingsPageScroll<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20, content: content)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
                .padding(22)
        }
    }
}
