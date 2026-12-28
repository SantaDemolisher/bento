// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import SwiftUI

/// The small print under a control: what it does, or in orange or red what is
/// wrong with it.
struct Caption: View {
    let text: String
    let style: AnyShapeStyle

    init(_ text: String) { self.init(text, Color.secondary) }

    init(_ text: String, _ style: some ShapeStyle) {
        self.text = text
        self.style = AnyShapeStyle(style)
    }

    var body: some View {
        Text(text).captionStyle(style).fixedSize(horizontal: false, vertical: true)
    }
}

extension View {
    func captionStyle() -> some View { captionStyle(Color.secondary) }

    func captionStyle(_ style: some ShapeStyle) -> some View { font(.caption).foregroundStyle(style) }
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
            VStack(alignment: .leading, spacing: 4) { rows }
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
/// the trailing edge. What it offers while it is on goes under it.
struct SettingsSwitch<Options: View>: View {
    let symbol: String?
    let title: String
    let badge: String?
    let caption: String?
    let needsAccessibility: Bool
    let changed: () -> Void
    let options: () -> Options
    @AppStorage private var isOn: Bool

    init(symbol: String?, title: String, badge: String? = nil, caption: String? = nil, key: String,
         needsAccessibility: Bool = false, changed: @escaping () -> Void = {},
         @ViewBuilder options: @escaping () -> Options) {
        self.symbol = symbol
        self.title = title
        self.badge = badge
        self.caption = caption
        self.needsAccessibility = needsAccessibility
        self.changed = changed
        self.options = options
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
        if isOn { options() }
    }
}

extension SettingsSwitch where Options == EmptyView {
    init(symbol: String?, title: String, badge: String? = nil, caption: String? = nil, key: String,
         needsAccessibility: Bool = false, changed: @escaping () -> Void = {}) {
        self.init(symbol: symbol, title: title, badge: badge, caption: caption, key: key,
                  needsAccessibility: needsAccessibility, changed: changed) { EmptyView() }
    }
}

/// What a page shows for one feature while that feature is installed. Search
/// and links land on it, wherever the feature says its settings are.
struct FeatureSection<Content: View>: View {
    let feature: AppFeature
    let inForm: Bool
    let content: () -> Content
    @ObservedObject private var features = FeatureRuntime.shared

    init(_ feature: AppFeature, inForm: Bool = false, @ViewBuilder content: @escaping () -> Content) {
        self.feature = feature
        self.inForm = inForm
        self.content = content
    }

    var body: some View {
        if feature.isAvailable {
            if let anchor = feature.settingsDestination.sectionAnchor {
                if inForm {
                    content().settingsFormSectionAnchor(anchor)
                } else {
                    content().settingsSectionAnchor(anchor, cornerRadius: 16)
                }
            } else {
                content()
            }
        }
    }
}

/// One of a few choices drawn side by side, tinted while it is the one picked.
struct ChoiceButton<Label: View>: View {
    enum Look {
        /// A line of text, or a picture over its name.
        case chip, card
        /// A symbol over its name.
        case tile

        var values: (radius: CGFloat, picked: Double, idle: Double, border: Double) {
            switch self {
            case .chip: return (8, 0.12, 0.06, 0.7)
            case .tile: return (12, 0.12, 0.06, 0.7)
            case .card: return (12, 0.10, 0.05, 0.55)
            }
        }
    }

    let isSelected: Bool
    var look = Look.chip
    let action: () -> Void
    @ViewBuilder let label: () -> Label

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: look.values.radius, style: .continuous)
        let tint = Color.accentColor
        Button(action: action) {
            label()
                .foregroundStyle(isSelected ? tint : .primary)
                .background(isSelected ? tint.opacity(look.values.picked)
                            : Color.secondary.opacity(look.values.idle), in: shape)
                .overlay {
                    shape.strokeBorder(isSelected ? tint.opacity(look.values.border) : .clear, lineWidth: 1)
                }
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// A named slider over whole numbers with its value at the end.
struct SliderRow: View {
    let title: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    var step = 1
    var unit = ""

    init(_ title: String, _ value: Binding<Int>, in range: ClosedRange<Int>, step: Int = 1, unit: String = "") {
        self.title = title
        _value = value
        self.range = range
        self.step = step
        self.unit = unit
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(title).frame(minWidth: 96, alignment: .leading)
            Slider(value: $value.double, in: Double(range.lowerBound)...Double(range.upperBound),
                   step: Double(step)) { Text(title) }
                .labelsHidden()
            Text(verbatim: "\(value)\(unit)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 60, alignment: .trailing)
        }
    }
}

extension Binding where Value == Int {
    /// For sliders, which only move over floating point numbers.
    var double: Binding<Double> {
        Binding<Double>(get: { Double(wrappedValue) }, set: { wrappedValue = Int($0.rounded()) })
    }
}

extension View {
    /// Lines follow-up controls up with the text of the row they belong to.
    func underRowText() -> some View { padding(.leading, settingsRowTextInset) }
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

extension Binding {
    /// Whether there is something to show a dialog or sheet for. Closing it clears the value.
    func isPresent<Wrapped>() -> Binding<Bool> where Value == Wrapped? {
        Binding<Bool>(get: { wrappedValue != nil }, set: { if !$0 { wrappedValue = nil } })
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
    let alignment: VerticalAlignment
    let failed: Bool
    let sync: () -> Void
    private let key: String
    @AppStorage private var isOn: Bool

    init(_ title: String, _ key: String, role: GlobalShortcutRole, label: String? = nil, caption: String? = nil,
         available: Bool = true, alignment: VerticalAlignment = .top, failed: Bool, sync: @escaping () -> Void) {
        self.title = title
        self.key = key
        self.role = role
        self.label = label
        self.caption = caption
        self.available = available
        self.alignment = alignment
        self.failed = failed
        self.sync = sync
        _isOn = AppStorage(wrappedValue: false, key)
    }

    var body: some View {
        SettingsToggle(title, key, caption: caption, changed: sync)
        ShortcutPreferenceRow(role: role, isEnabled: available && isOn, label: label, alignment: alignment, onChange: sync)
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

/// The tinted tile a row's symbol sits in.
struct RowIcon: View {
    let symbol: String
    let tint: Color
    let font: Font
    let fill: Double

    init(_ symbol: String, tint: Color = .accentColor, size: CGFloat = 12, weight: Font.Weight = .semibold,
         fill: Double = 0.12) {
        self.symbol = symbol
        self.tint = tint
        self.fill = fill
        font = .system(size: size, weight: weight)
    }

    var body: some View {
        Image(systemName: symbol)
            .font(font)
            .foregroundStyle(tint)
            .frame(width: 26, height: 26)
            .background(tint.opacity(fill), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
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

/// The round x that empties a field or a recorded shortcut.
struct ClearButton: View {
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
            .buttonStyle(.plain)
            .help(label)
            .accessibilityLabel(label)
    }
}

/// The heading over a few controls inside a card.
struct MinorHeading: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View { Text(text).font(.subheadline.weight(.medium)) }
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

extension Binding {
    /// Whether an opened row or picked choice is in the set, as a switch.
    func contains<Element: Hashable>(_ element: Element) -> Binding<Bool> where Value == Set<Element> {
        Binding<Bool>(get: { wrappedValue.contains(element) }, set: { isIn in
            if isIn { wrappedValue.insert(element) } else { wrappedValue.remove(element) }
        })
    }
}

extension NSOpenPanel {
    /// Asks for one folder. Nil when the person changes their mind.
    static func pickFolder(from start: URL? = nil, canCreate: Bool = true) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = canCreate
        if let start { panel.directoryURL = start }
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func pickApp() -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        NSApp.activate(ignoringOtherApps: true)
        return panel.runModal() == .OK ? panel.url : nil
    }
}

/// Where captures are saved: the Desktop until another folder is chosen, and
/// again once that folder is gone.
struct SaveFolderRow: View {
    let label: String
    let chooseTitle: String
    @AppStorage private var folder: String

    init(_ label: String, choose: String, key: String) {
        self.label = label
        chooseTitle = choose
        _folder = AppStorage(wrappedValue: "", key)
    }

    var body: some View {
        HStack {
            Text(label)
            Spacer()
            Text(folderName).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            if !folder.isEmpty {
                Button { folder = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                }
                .buttonStyle(.borderless)
                .screenshotSafeHelp(L10n.shared.s.shortcutReset)
            }
            Button(chooseTitle) { if let url = NSOpenPanel.pickFolder() { folder = url.path } }
        }
    }

    private var folderName: String {
        let manager = FileManager.default
        let chosen = (folder as NSString).expandingTildeInPath
        var isDirectory: ObjCBool = false
        if !folder.isEmpty, manager.fileExists(atPath: chosen, isDirectory: &isDirectory), isDirectory.boolValue {
            return manager.displayName(atPath: chosen)
        }
        let desktop = manager.urls(for: .desktopDirectory, in: .userDomainMask).first
        return desktop.map { manager.displayName(atPath: $0.path) } ?? "Desktop"
    }
}

extension Binding where Value == String {
    /// The order kept in a comma separated list. Items it does not name follow
    /// in their usual order.
    func order<Item: CaseIterable & Hashable & RawRepresentable>(of _: Item.Type = Item.self) -> Binding<[Item]>
    where Item.RawValue == String {
        Binding<[Item]>(get: {
            var seen = Set<Item>()
            return (wrappedValue.split(separator: ",").compactMap { Item(rawValue: String($0)) } + Item.allCases)
                .filter { seen.insert($0).inserted }
        }, set: { wrappedValue = $0.map(\.rawValue).joined(separator: ",") })
    }

    /// Whether an item is missing from a comma separated list of hidden ones, as a switch.
    func shows<Item: RawRepresentable>(_ item: Item) -> Binding<Bool> where Item.RawValue == String {
        Binding<Bool>(get: { !wrappedValue.split(separator: ",").contains(Substring(item.rawValue)) }, set: { shown in
            var hidden = Set(wrappedValue.split(separator: ",").map(String.init))
            if shown { hidden.remove(item.rawValue) } else { hidden.insert(item.rawValue) }
            wrappedValue = hidden.sorted().joined(separator: ",")
        })
    }
}

extension View {
    /// Runs when any of these preferences changes, whoever changed it.
    func onPreferenceChange(_ keys: [String], perform: @escaping () -> Void) -> some View {
        modifier(PreferenceWatch(keys: keys, changed: perform))
    }
}

private struct PreferenceWatch: ViewModifier {
    let keys: [String]
    let changed: () -> Void
    @State private var last: [NSObject?] = []

    func body(content: Content) -> some View {
        content
            .onAppear { last = values }
            .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
                .receive(on: DispatchQueue.main)) { _ in
                let now = values
                guard now != last else { return }
                last = now
                changed()
            }
    }

    private var values: [NSObject?] { keys.map { UserDefaults.standard.object(forKey: $0) as? NSObject } }
}
