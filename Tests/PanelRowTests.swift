// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

/// The menu panel's lists of rows: Utilities, Controls and Quick toggles.
enum PanelRowTests {
    static func run(_ suite: TestSuite) {
        sectionGates(suite)
        list(UtilityPanelItem.self, suite)
        list(ControlPanelItem.self, suite)
        list(QuickToggleAction.self, suite)
        switches(suite)
        captions(suite)
        watch(suite)
    }

    /// A tab leaves the panel and the Dynamic Island once none of its gate features is installed, so a row
    /// whose feature the gate leaves out is unreachable when that feature is the only one installed.
    private static func sectionGates(_ suite: TestSuite) {
        func expectGate(_ section: PanelSectionID, keeps features: [AppFeature], _ rows: String) {
            let missing = features.filter { !section.featureGate.contains($0) }.map(\.rawValue)
            suite.expect(missing.isEmpty,
                         "every \(rows) row keeps the \(section.rawValue) tab available, missing \(missing)")
        }
        expectGate(.controls, keeps: ControlPanelItem.allCases.map(\.feature), "control")
        expectGate(.utilities, keeps: UtilityPanelItem.allCases.map(\.feature), "utility")
        expectGate(.toggles, keeps: QuickToggleAction.allCases.map(\.feature), "quick toggle")
        expectGate(.system, keeps: [.connectedDevices], "connected devices")
        expectGate(.focus, keeps: [.focus], "focus")
        suite.expect(ControlPanelItem.smoothScroll.feature == .smoothScroll
                     && ControlPanelItem.smoothScroll.category == .inputDevices,
                     "smooth scrolling has a control, in Mouse & keyboard")
    }

    private static func list<Item: PanelRowItem>(_ type: Item.Type, _ suite: TestSuite) {
        let defaults = UserDefaults.standard, all = Array(Item.allCases)
        let keys = Item.settingKeys + all.map(\.feature.availabilityKey)
        let saved = keys.map { ($0, defaults.object(forKey: $0)) }
        defer { for (key, value) in saved { defaults.set(value, forKey: key) } }
        all.forEach { defaults.set(true, forKey: $0.feature.availabilityKey) }
        Item.resetPanelDefaults()

        suite.expect(Set(all.map(\.visibleKey)).count == all.count
                     && all.allSatisfy { Defaults.registeredDefaults[$0.visibleKey] as? Bool == true },
                     "each row of \(type) is hidden by a setting of its own, which starts out showing it")
        suite.expect(Item.rows(editing: false) == all, "\(type) starts with every row in the usual order")
        PanelLayout.setItemOrder([all[2]], key: Item.orderKey)
        all[0].visibility.wrappedValue = false
        suite.expect(Item.rows(editing: false).first == all[2] && !Item.rows(editing: false).contains(all[0]),
                     "\(type) follows the saved order and leaves hidden rows out")
        suite.expect(Item.rows(editing: true).count == all.count, "\(type) shows hidden rows while it is edited")
        defaults.set(false, forKey: all[1].feature.availabilityKey)
        suite.expect(!Item.rows(editing: true).contains(all[1]), "\(type) never shows a row of an uninstalled feature")
        defaults.set(true, forKey: all[1].feature.availabilityKey)
        all.forEach { $0.visibility.wrappedValue = false }
        Item.resetPanelDefaults()
        suite.expect(Item.rows(editing: false) == all, "resetting \(type) brings back every row and the usual order")
    }

    private static func switches(_ suite: TestSuite) {
        let defaults = UserDefaults.standard
        let keys = Set(ControlPanelItem.allCases.flatMap(\.feature.enabledKeys))
        let saved = keys.map { ($0, defaults.object(forKey: $0)) }
        defer { for (key, value) in saved { defaults.set(value, forKey: key) } }
        func changed(by item: ControlPanelItem) -> Set<String> {
            keys.forEach { defaults.set(false, forKey: $0) }
            item.isOn.wrappedValue = true
            return keys.filter(defaults.bool)
        }
        for item in ControlPanelItem.allCases {
            let on = changed(by: item)
            suite.expect(!on.isEmpty && on.isSubset(of: item.feature.enabledKeys) && item.isEngaged,
                         "the \(item) switch turns its own feature on")
            suite.expect(ControlPanelItem.allCases.filter(\.isEngaged) == [item],
                         "the \(item) switch leaves the other rows off")
            item.isOn.wrappedValue = false
            suite.expect(!keys.contains(where: defaults.bool), "and off again")
        }
        suite.expect(changed(by: .mouseScroll) == [DefaultsKey.scrollInverterEnabled,
                                                   DefaultsKey.scrollInverterHorizontalEnabled],
                     "inverting from the panel covers both directions")
        suite.expect(changed(by: .dockClick) == [DefaultsKey.dockClickMinimize]
                     && changed(by: .cutPaste) == [DefaultsKey.finderCutPasteEnabled]
                     && changed(by: .textSnippets) == [DefaultsKey.textSnippetsEnabled],
                     "a switch leaves the rest of its feature alone")
        defaults.set(false, forKey: DefaultsKey.scrollInverterEnabled)
        defaults.set(true, forKey: DefaultsKey.scrollInverterHorizontalEnabled)
        suite.expect(ControlPanelItem.mouseScroll.isOn.wrappedValue, "one inverted direction shows as on")
        defaults.set(true, forKey: DefaultsKey.mouseSpacesGestureEnabled)
        suite.expect(ControlPanelItem.mouseButtonShortcuts.isEngaged
                     && !ControlPanelItem.mouseButtonShortcuts.isOn.wrappedValue,
                     "the Spaces gesture counts for the buttons row without turning its switch on")
    }

    /// A row's description waits in its tooltip unless something needs fixing or the list is being edited.
    private static func captions(_ suite: TestSuite) {
        let need = PanelNeed(name: "Accessibility") {}
        func toggle(need: PanelNeed? = nil, attention: Bool = false, editing: Bool = false) -> PanelToggleRow {
            PanelToggleRow(title: "Row", caption: "What it does", systemImage: "star", isOn: .constant(true),
                           visibility: editing ? .constant(true) : nil, need: need, needsAttention: attention)
        }
        func action(need: PanelNeed? = nil, stays: Bool = false, editing: Bool = false) -> UtilityActionButton {
            UtilityActionButton(title: "Row", caption: "What it does", systemImage: "star",
                                visibility: editing ? .constant(true) : nil, need: need,
                                captionStaysVisible: stays) {}
        }
        suite.expect(!toggle().showsCaption && !action().showsCaption, "a row's caption is a tooltip")
        suite.expect(toggle(attention: true).showsCaption && toggle(editing: true).showsCaption
                     && action(stays: true).showsCaption && action(editing: true).showsCaption,
                     "news, a problem and edit mode print it on the row")
        suite.expect(toggle(need: need).showsCaption && action(need: need).showsCaption
                     && toggle(need: need).shownCaption == "\(Strings.enUS.permissionRequired): Accessibility"
                     && action(need: need).shownCaption == toggle(need: need).shownCaption
                     && toggle(attention: true).shownCaption == "What it does",
                     "a missing permission is named in place of the caption")
    }

    private static func watch(_ suite: TestSuite) {
        let defaults = UserDefaults.standard, key = "panelRowTests.watched"
        defer { defaults.removeObject(forKey: key) }
        var changes = 0
        var watch: SettingsWatch? = SettingsWatch([key])
        let listening = watch?.objectWillChange.sink { changes += 1 }
        defaults.set(true, forKey: key)
        defaults.set(true, forKey: key)
        defaults.set(1, forKey: "panelRowTests.other")
        defaults.removeObject(forKey: "panelRowTests.other")
        suite.expect(changes == 1, "a view is redrawn at once when a watched setting changes, and only then")
        weak let gone = watch
        listening?.cancel()
        watch = nil
        suite.expect(gone == nil, "a view that is gone leaves nothing watching")
    }
}
