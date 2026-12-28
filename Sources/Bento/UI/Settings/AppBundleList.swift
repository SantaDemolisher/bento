// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

/// The words every "apps this feature treats differently" list needs.
protocol AppListStrings {
    var listTitle: String { get }
    var caption: String { get }
    var addButton: String { get }
    var removeButton: String { get }
}

extension ClipboardIgnoredAppsStrings: AppListStrings {}
extension SwitcherAppRulesStrings: AppListStrings {}
extension WindowLayoutIgnoredAppsStrings: AppListStrings {}
extension WindowMaximizerExclusionStrings: AppListStrings {}
extension WindowPreviewExclusionStrings: AppListStrings {}

/// The "apps this feature treats differently" block many Settings pages carry:
/// a disclosure row with a count, one line per app with its icon and a minus
/// button, an add button that opens the app picker, and a caption underneath.
///
/// It stays a single quiet row while nothing is listed and comes up open when
/// the feature already has entries, so a page with several of these never
/// turns into a wall of lists (issues #358, #423).
struct AppBundleList<Accessory: View>: View {
    let title: String
    let caption: String
    let addTitle: String
    let removeLabel: String
    /// The listed bundle identifiers in any order; rows are sorted by name.
    let bundleIDs: [String]
    let reachesEveryApp: Bool
    let acceptsExecutables: Bool
    let isLocked: (String) -> Bool
    let onAdd: (String) -> Void
    let onRemove: (String) -> Void
    let accessory: (String) -> Accessory
    @State private var isExpanded: Bool

    init(title: String, caption: String, addTitle: String, removeLabel: String, bundleIDs: [String],
         reachesEveryApp: Bool = false, acceptsExecutables: Bool = false,
         isLocked: @escaping (String) -> Bool = { _ in false },
         onAdd: @escaping (String) -> Void, onRemove: @escaping (String) -> Void,
         @ViewBuilder accessory: @escaping (String) -> Accessory = { _ in EmptyView() }) {
        self.title = title
        self.caption = caption
        self.addTitle = addTitle
        self.removeLabel = removeLabel
        self.bundleIDs = bundleIDs
        self.reachesEveryApp = reachesEveryApp
        self.acceptsExecutables = acceptsExecutables
        self.isLocked = isLocked
        self.onAdd = onAdd
        self.onRemove = onRemove
        self.accessory = accessory
        // Locked rows are always there; only apps the person added open it.
        _isExpanded = State(initialValue: !bundleIDs.allSatisfy(isLocked))
    }

    var body: some View {
        CountedDisclosure(title: title, count: bundleIDs.count, isExpanded: $isExpanded) {
            AppRows(bundleIDs: InstalledApps.sortedByName(bundleIDs), removeLabel: removeLabel,
                    isLocked: isLocked, onRemove: onRemove, accessory: accessory)
            AppAddButton(title: addTitle, listed: bundleIDs, reachesEveryApp: reachesEveryApp,
                         acceptsExecutables: acceptsExecutables, onAdd: onAdd)
                .controlSize(.small)
                // Rows inside a disclosure group center themselves; the button
                // belongs under the list it adds to.
                .frame(maxWidth: .infinity, alignment: .leading)
            Caption(caption).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

extension AppBundleList {
    init(_ text: some AppListStrings, bundleIDs: [String],
         reachesEveryApp: Bool = false, acceptsExecutables: Bool = false,
         onAdd: @escaping (String) -> Void, onRemove: @escaping (String) -> Void,
         @ViewBuilder accessory: @escaping (String) -> Accessory = { _ in EmptyView() }) {
        self.init(title: text.listTitle, caption: text.caption, addTitle: text.addButton,
                  removeLabel: text.removeButton, bundleIDs: bundleIDs, reachesEveryApp: reachesEveryApp,
                  acceptsExecutables: acceptsExecutables, onAdd: onAdd, onRemove: onRemove, accessory: accessory)
    }
}

extension InstalledApps {
    /// Equal display names — three runtimes all named "java" — fall back to
    /// the identity so the rows hold one order between renders.
    static func sortedByName(_ bundleIDs: [String]) -> [String] {
        bundleIDs.sorted {
            let byName = name(for: $0).localizedCaseInsensitiveCompare(name(for: $1))
            return byName == .orderedSame ? $0 < $1 : byName == .orderedAscending
        }
    }
}

/// A disclosure whose row says how many things it holds, while it holds any.
struct CountedDisclosure<Content: View>: View {
    let title: String
    let count: Int
    @Binding var isExpanded: Bool
    @ViewBuilder let content: () -> Content

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded, content: content) {
            HStack {
                Text(title)
                Spacer()
                if count > 0 {
                    Text("\(count)").foregroundStyle(.secondary).monospacedDigit()
                }
            }
        }
    }
}

/// One line per app: its icon and name, what the list adds, and a minus
/// button, or a lock on an app that has to stay.
struct AppRows<Accessory: View>: View {
    let bundleIDs: [String]
    var iconSize: CGFloat = 18
    let removeLabel: String
    var isLocked: (String) -> Bool = { _ in false }
    let onRemove: (String) -> Void
    @ViewBuilder var accessory: (String) -> Accessory

    var body: some View {
        ForEach(bundleIDs, id: \.self) { bundleID in
            HStack(spacing: 9) {
                Image(nsImage: InstalledApps.icon(for: bundleID))
                    .resizable()
                    .frame(width: iconSize, height: iconSize)
                name(bundleID)
                Spacer(minLength: 8)
                accessory(bundleID)
                if isLocked(bundleID) {
                    Image(systemName: "lock.fill").foregroundStyle(.tertiary)
                } else {
                    RemoveButton(label: removeLabel) { onRemove(bundleID) }
                }
            }
        }
    }

    @ViewBuilder
    private func name(_ bundleID: String) -> some View {
        if let location = InstalledApps.location(for: bundleID) {
            // Path identities all display the file's own name — every bundled
            // runtime is "java" (issue #1009) — so the directory is what tells
            // the rows apart. Sibling runtimes share a long common prefix and
            // differ in the middle or tail, so the head is what truncation
            // must drop: cutting the middle would hide exactly the component
            // that differs.
            VStack(alignment: .leading, spacing: 1) {
                Text(InstalledApps.name(for: bundleID)).lineLimit(1)
                Text(location)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
            .help(bundleID)
        } else {
            Text(InstalledApps.name(for: bundleID)).lineLimit(1)
        }
    }
}

extension AppRows where Accessory == EmptyView {
    init(bundleIDs: [String], iconSize: CGFloat = 18, removeLabel: String,
         isLocked: @escaping (String) -> Bool = { _ in false }, onRemove: @escaping (String) -> Void) {
        self.init(bundleIDs: bundleIDs, iconSize: iconSize, removeLabel: removeLabel,
                  isLocked: isLocked, onRemove: onRemove) { _ in EmptyView() }
    }
}

struct RemoveButton: View {
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// Opens the app picker and hands back what the chosen app is known by.
struct AppAddButton: View {
    let title: String
    /// Apps the picker leaves out, usually because they are listed already.
    let listed: [String]
    /// Whether the picker reaches every app instead of only the installed
    /// ones: it browses Applications and offers what is running as well.
    var reachesEveryApp = false
    /// Whether a program that is not packaged as an app may be added. Only the
    /// lists whose feature can recognize one at runtime pass this (issue #1009).
    var acceptsExecutables = false
    /// Explains a picker that comes up empty because `accepts` turned apps down.
    var emptyNote: String?
    var accepts: (URL) -> Bool = { _ in true }
    let onAdd: (String) -> Void
    @State private var showingPicker = false

    var body: some View {
        Button { showingPicker = true } label: {
            Label(title, systemImage: "plus")
        }
        .sheet(isPresented: $showingPicker) {
            AppPickerView(canBrowseApplications: reachesEveryApp, acceptsExecutables: acceptsExecutables,
                          emptyNote: emptyNote) {
                showingPicker = false
            } onSelect: { url in
                add(url, identity: nil)
            } onSelectApp: { app in
                add(app.url, identity: app.explicitIdentity)
            } loadApps: {
                InstalledApps.installedBundleApplications(excluding: Set(listed),
                                                          includeRunningApplications: reachesEveryApp,
                                                          acceptsExecutables: acceptsExecutables)
                    .filter { accepts($0.url) }
            }
        }
    }

    /// What the picked file will be reported as once it runs (#1009), which is
    /// a bundle identifier or a path depending on the file, never on which of
    /// the two the sheet was pointed at. A list that takes only apps drops a
    /// path rather than storing an entry its own matcher would ignore.
    private func add(_ url: URL, identity: String?) {
        // Closed first: a file with nothing to be named by is nothing to add,
        // but the sheet still did its job and has to go away.
        showingPicker = false
        guard accepts(url), let identity = identity ?? MouseAppExceptionSupport.pickedIdentity(for: url),
              acceptsExecutables || !MouseAppExceptionSupport.isExecutablePathIdentity(identity) else { return }
        onAdd(identity)
    }
}

/// An app list kept as a plain array of identifiers under one preference key.
struct StoredAppList: View {
    let text: any AppListStrings
    let key: String
    var acceptsExecutables = false
    @State private var apps: [String]

    init(_ text: some AppListStrings, key: String, acceptsExecutables: Bool = false) {
        self.text = text
        self.key = key
        self.acceptsExecutables = acceptsExecutables
        _apps = State(initialValue: Defaults.sanitizedBundleIdentifierList(
            UserDefaults.standard.stringArray(forKey: key) ?? []))
    }

    var body: some View {
        // Games often live outside the Applications folders, so the picker
        // offers running apps and browsing too.
        AppBundleList(title: text.listTitle, caption: text.caption, addTitle: text.addButton,
                      removeLabel: text.removeButton, bundleIDs: apps, reachesEveryApp: true,
                      acceptsExecutables: acceptsExecutables,
                      onAdd: { save(apps + [$0]) }, onRemove: { id in save(apps.filter { $0 != id }) })
    }

    private func save(_ bundleIDs: [String]) {
        apps = Defaults.sanitizedBundleIdentifierList(bundleIDs)
        UserDefaults.standard.set(apps, forKey: key)
    }
}

/// The "apps to leave alone" block that lives INSIDE a mouse feature's own
/// section in Settings (issue #358), right under the switch it holds back, so
/// the list is where the user is already looking. One list per feature: the
/// same view with a different scope.
struct MouseExceptionsList: View {
    let scope: MouseExceptionScope
    @ObservedObject private var exceptions = MouseAppExceptions.shared
    private let text = FeatureStrings.mouseExceptions(L10n.shared.language)

    var body: some View {
        AppBundleList(title: text.listTitle, caption: text.caption(for: scope), addTitle: text.addButton,
                      removeLabel: text.removeButton, bundleIDs: exceptions.list(scope),
                      reachesEveryApp: true, acceptsExecutables: true,
                      onAdd: { exceptions.add($0, to: scope) }, onRemove: { exceptions.remove($0, from: scope) })
    }
}

/// How the window switcher treats single apps.
struct SwitcherAppRulesList: View {
    private let text = FeatureStrings.switcherAppRules(L10n.shared.language)
    @State private var rules = SwitcherAppRule.rules(
        storedValue: UserDefaults.standard.dictionary(forKey: DefaultsKey.switcherAppRules))

    var body: some View {
        AppBundleList(text, bundleIDs: Array(rules.keys), reachesEveryApp: true,
                      onAdd: { set(.showWithoutWindows, for: $0) }, onRemove: { set(nil, for: $0) }) { bundleID in
            Picker(text.behaviorLabel, selection: Binding(get: { rules[bundleID] ?? .windowsOnly },
                                                          set: { set($0, for: bundleID) })) {
                Text(text.showWithoutWindows).tag(SwitcherAppRule.showWithoutWindows)
                Text(text.windowsOnly).tag(SwitcherAppRule.windowsOnly)
                Text(text.hidden).tag(SwitcherAppRule.hidden)
            }
            .labelsHidden()
            .pickerStyle(.menu)
        }
    }

    private func set(_ rule: SwitcherAppRule?, for bundleID: String) {
        var updated = rules
        updated[bundleID] = rule
        let stored = SwitcherAppRule.storedValue(updated)
        UserDefaults.standard.set(stored, forKey: DefaultsKey.switcherAppRules)
        rules = SwitcherAppRule.rules(storedValue: stored as [String: Any])
    }
}
