// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import SwiftUI

/// The names a person added to the link cleaner or switched off, as the three
/// strings they are stored in.
struct URLCleanerNames: Equatable {
    /// Added for every site.
    var global = ""
    /// Added for one site each.
    var site = ""
    /// Switched off, built-in ones included.
    var disabled = ""

    /// A name switched off earlier and then typed back in is the same request
    /// as switching it on again.
    mutating func add(_ name: String, to site: String) {
        switchName(name, on: true, for: site)
        editAdded(site) { $0.insert(name) }
    }

    /// A deleted name takes its switched off record with it, so adding it
    /// again later brings it back on, as typing it back in already does.
    mutating func remove(_ name: String, from site: String) {
        switchName(name, on: true, for: site)
        editAdded(site) { $0.remove(name) }
    }

    mutating func switchName(_ name: String, on: Bool, for site: String) {
        editDisabled(site) { if on { $0.remove(name) } else { $0.insert(name) } }
    }

    /// Off switches off every name the row lists, the user's own included,
    /// so on can clear the row's record and turn every name it lists on
    /// again, one switched off by hand before included.
    mutating func switchSite(_ group: URLCleaning.RuleGroup, on: Bool) {
        editDisabled(group.site) { $0 = on ? [] : Set(group.entries.map(\.name)) }
    }

    private mutating func editAdded(_ key: String, _ edit: (inout Set<String>) -> Void) {
        if key == URLCleaning.allSites {
            var names = URLCleaning.customParameters(from: global)
            edit(&names)
            global = URLCleaning.storageValue(forNames: names)
        } else {
            var names = URLCleaning.tokens(from: site)
            edit(&names[key, default: []])
            site = URLCleaning.storageValue(forTokens: names)
        }
    }

    private mutating func editDisabled(_ key: String, _ edit: (inout Set<String>) -> Void) {
        var names = URLCleaning.tokens(from: disabled)
        edit(&names[key, default: []])
        disabled = URLCleaning.storageValue(forTokens: names)
    }
}

/// The two fields that add a site. A site arrives with its first name: an
/// empty site is not a rule, so there is nothing to store until one is typed.
struct URLCleanerSiteDraft: Equatable {
    var site = ""
    var name = ""

    var rule: (site: String, name: String)? {
        guard let site = URLCleaning.siteKey(from: site),
              let name = URLCleaning.parameterName(from: name) else { return nil }
        return (site, name)
    }

    /// Stores the rule and empties both fields, or leaves them to be corrected.
    mutating func add(to names: inout URLCleanerNames) {
        guard let rule else { return }
        names.add(rule.name, to: rule.site)
        self = URLCleanerSiteDraft()
    }
}

struct URLCleanerSettings: View {
    @ObservedObject private var cleaner = URLCleanerService.shared
    @AppStorage(DefaultsKey.urlCleanerEnabled) private var enabled = false
    @AppStorage(DefaultsKey.urlCleanerCustomParameters) private var globalNames = ""
    @AppStorage(DefaultsKey.urlCleanerSiteParameters) private var siteNames = ""
    @AppStorage(DefaultsKey.urlCleanerDisabledParameters) private var disabledNames = ""
    @State private var parameterDrafts: [String: String] = [:]
    @State private var siteDraft = URLCleanerSiteDraft()
    @State private var input = ""
    @State private var copied: String?
    @State private var showingAddSite = false
    private let s = L10n.shared.s

    /// Worked out from the field on every render, so Copy always takes the
    /// link that is in the field now under the rules in force now.
    private var result: URLCleaning.Result? {
        cleaner.clean(input)
    }
    private var rules: URLCleaning.Rules {
        URLCleaning.rules(globalNames: globalNames, siteNames: siteNames, disabledNames: disabledNames)
    }

    private func edit(_ change: (inout URLCleanerNames) -> Void) {
        var names = URLCleanerNames(global: globalNames, site: siteNames, disabled: disabledNames)
        change(&names)
        (globalNames, siteNames, disabledNames) = (names.global, names.site, names.disabled)
    }

    var body: some View {
        Form {
            Section {
                SettingsToggle(s.urlCleanerEnable, DefaultsKey.urlCleanerEnabled, caption: s.urlCleanerEnableCaption,
                               changed: cleaner.syncWithPreferences)
                Text(s.urlCleanerLocalNote).font(.caption2).foregroundStyle(.tertiary)
                if enabled, cleaner.isRunning {
                    ActiveNowLabel(s.urlCleanerActiveNow)
                    // The automatic rewrite is silent by design. Naming what it
                    // took out is the only place someone can see that the
                    // rules did anything to a link they copied.
                    if !cleaner.lastRemoved.isEmpty { Caption(removedSummary(cleaner.lastRemoved)) }
                }
            }
            Section(s.urlCleanerRulesTitle) {
                ForEach(URLCleaning.ruleGroups(rules: rules), content: ruleGroup)
                DisclosureHeaderRow(isExpanded: $showingAddSite) {
                    Text(s.urlCleanerRulesAddSite)
                    Spacer()
                }
                if showingAddSite { addSiteRow.disclosureIndent() }
                Caption(s.urlCleanerRulesCaption)
                // Why the list is as long as it is. Without this the length
                // reads as "we delete a lot from your links", when a real link
                // only ever carries a handful of these.
                Caption(s.urlCleanerRulesCoverageCaption)
            }
            Section(s.urlCleanerManualTitle) { manualRows }
        }
        .formStyle(.grouped)
    }

    private func ruleGroup(_ group: URLCleaning.RuleGroup) -> some View {
        DisclosureGroup {
            parameterGrid(for: group)
            addParameterRow(site: group.site)
        } label: {
            HStack {
                Text(group.site == URLCleaning.allSites ? s.urlCleanerRulesAllSites : group.site)
                Spacer()
                Text(group.enabledCount == 1 ? s.urlCleanerRulesCountSingular
                     : String(format: s.urlCleanerRulesCountPluralFormat, group.enabledCount))
                    .foregroundStyle(.secondary)
                siteSwitch(for: group)
            }
        }
    }

    /// Two dozen names for one site is a lot of clicking to say "not this
    /// site", or to take it back.
    private func siteSwitch(for group: URLCleaning.RuleGroup) -> some View {
        let isOff = group.enabledCount == 0
        let label = isOff ? s.urlCleanerRulesRestoreSiteButton : s.urlCleanerRulesRemoveSiteButton
        return Button { edit { $0.switchSite(group, on: isOff) } } label: {
            Image(systemName: isOff ? "plus.circle" : "minus.circle").frame(width: 20, height: 20)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .help(label)
        .accessibilityLabel(label)
    }

    /// Two columns keep a long site list (Bilibili has two dozen names) inside
    /// a row someone can still scroll past.
    private func parameterGrid(for group: URLCleaning.RuleGroup) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: 2),
                  alignment: .leading, spacing: 4) {
            ForEach(group.entries) { entry in
                HStack(spacing: 4) {
                    Toggle(entry.name, isOn: Binding(get: { entry.isEnabled }, set: { isOn in
                        edit { $0.switchName(entry.name, on: isOn, for: group.site) }
                    }))
                    .toggleStyle(.checkbox)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    if !entry.isBuiltIn {
                        Button { edit { $0.remove(entry.name, from: group.site) } } label: {
                            Image(systemName: "minus.circle").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help(s.urlCleanerRulesRemoveButton)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }

    /// The caption belongs beside the field rather than in the section's own,
    /// which is where someone is when they need to know what a rule matches:
    /// a name, not a position, and one parameter at a time.
    private func addParameterRow(site: String) -> some View {
        let name = URLCleaning.parameterName(from: parameterDrafts[site] ?? "")
        func add() {
            guard let name else { return }
            parameterDrafts[site] = ""
            edit { $0.add(name, to: site) }
        }
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                field(s.urlCleanerRulesParameterPlaceholder,
                      Binding { parameterDrafts[site] ?? "" } set: { parameterDrafts[site] = $0 }, submit: add)
                Button(s.urlCleanerRulesAddButton, action: add).disabled(name == nil)
            }
            Text(s.urlCleanerRulesMatchCaption).font(.caption2).foregroundStyle(.tertiary)
        }
    }

    private var addSiteRow: some View {
        func add() { edit { siteDraft.add(to: &$0) } }
        return HStack(spacing: 8) {
            field(s.urlCleanerRulesAddSite, prompt: "example.com", $siteDraft.site, submit: add)
            field(s.urlCleanerRulesParameterPlaceholder, $siteDraft.name, submit: add)
            Button(s.urlCleanerRulesAddButton, action: add).disabled(siteDraft.rule == nil)
        }
    }

    /// A field in a grouped form lays its title out as a leading label unless
    /// it is hidden, which leaves the field itself squeezed at the trailing edge.
    private func field(_ label: String, prompt: String? = nil, _ value: Binding<String>,
                       submit: @escaping () -> Void = {}) -> some View {
        TextField("", text: value, prompt: Text(prompt ?? label))
            .textFieldStyle(.roundedBorder)
            .labelsHidden()
            .accessibilityLabel(label)
            .onSubmit(submit)
    }

    @ViewBuilder
    private var manualRows: some View {
        HStack(spacing: 8) {
            field(s.urlCleanerInputPlaceholder, $input)
            Button {
                input = ""
                copied = nil
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(Color.secondary.opacity(input.isEmpty ? 0.35 : 1))
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.plain)
            .help(s.urlCleanerClearButton)
            .disabled(input.isEmpty)
        }
        HStack {
            Button(s.urlCleanerPasteButton, action: paste)
            Spacer()
            Button(s.urlCleanerCopyButton, action: copy).buttonStyle(.borderedProminent).disabled(result == nil)
        }
        if let output = result?.url {
            Text(output)
                .font(.system(.caption, design: .monospaced))
                .lineLimit(3)
                .truncationMode(.middle)
                .textSelection(.enabled)
            Text(message).captionStyle()
        } else {
            Text(input.isEmpty ? s.urlCleanerOutputPlaceholder : message).captionStyle(.tertiary)
        }
    }

    private var message: String {
        if let copied, copied == result?.url { return s.urlCleanerCopied }
        switch URLCleaning.outcome(for: result, input: input) {
        case .notAURL: return s.urlCleanerNoURL
        case .unchanged: return s.urlCleanerNoChange
        case .rewritten: return s.urlCleanerCleaned
        case .removed(let names): return removedSummary(names)
        }
    }

    private func removedSummary(_ names: [String]) -> String {
        String(format: s.urlCleanerRemovedFormat, names.joined(separator: ", "))
    }

    /// Through the shared lane: a direct read here would both race the
    /// clipboard services on AppKit's pasteboard cache and hang the button
    /// (and with it the app) on a promised flavour nobody renders any more.
    private func paste() {
        GeneralPasteboardAccess.shared.async({ NSPasteboard.general.string(forType: .string) ?? "" },
                                             then: { input = $0 })
    }

    private func copy() {
        guard let url = result?.url else { return }
        cleaner.copy(url)
        copied = url
    }
}
