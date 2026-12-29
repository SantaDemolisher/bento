// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import UniformTypeIdentifiers

struct BrowserRoutingSettings: View {
    var previewRules: [BrowserRule]?
    @AppStorage(DefaultsKey.browserRoutingRules) private var storedRules = ""
    @AppStorage(DefaultsKey.browserRoutingFallback) private var fallback = ""
    @AppStorage(DefaultsKey.browserRoutingModifier) private var modifier = BrowserRoutingService.Modifier.option.rawValue
    @AppStorage(DefaultsKey.browserRoutingCleanLinks) private var cleanLinks = true
    @State private var browsers = BrowserRoutingService.installedBrowsers()
    @State private var isDefault = BrowserRoutingService.isDefault
    @State private var requesting = false
    @State private var error: String?

    private var rules: [BrowserRule] { previewRules ?? BrowserRules.decode(storedRules) }

    var body: some View {
        Form {
            Section("Default Browser") {
                LabeledContent("System Status", value: isDefault ? "Bento handles web links" : "Bento is available for clipboard links")
                if !isDefault {
                    Button("Make Bento the Default Browser…") { setDefault() }
                        .disabled(requesting)
                    Text("macOS asks you to confirm before sending web links to Bento.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let error { Text(error).font(.caption).foregroundStyle(.red) }
            }
            Section("Opening Links") {
                Picker("Fallback Browser", selection: $fallback) {
                    Text("Automatic").tag("")
                    browserOptions
                    if !fallback.isEmpty, !browsers.contains(where: { $0.id == fallback }) {
                        Text(fallback + " (Unavailable)").tag(fallback)
                    }
                }
                Picker("Show Browser Picker While Holding", selection: $modifier) {
                    ForEach(BrowserRoutingService.Modifier.allCases) { Text($0.title).tag($0.rawValue) }
                }
                Toggle("Remove tracking parameters", isOn: $cleanLinks)
                Button("Choose Browser for Clipboard Link…") { BrowserRoutingService.shared.pickClipboardLink() }
            }
            Section("Rules") {
                Text("The first matching rule wins. Enter a domain to match it and its subdomains, or use *.example.com for subdomains only.")
                    .font(.caption).foregroundStyle(.secondary)
                ForEach(Array(rules.enumerated()), id: \.element.id) { index, rule in
                    ruleEditor(rule, at: index)
                }
                Button("Add Rule", systemImage: "plus") {
                    storedRules = BrowserRules.encode(rules + [BrowserRule(browser: browsers.first?.id ?? "")])
                }
            }
        }
        .formStyle(.grouped)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            browsers = BrowserRoutingService.installedBrowsers()
            isDefault = BrowserRoutingService.isDefault
        }
    }

    @ViewBuilder private var browserOptions: some View {
        ForEach(browsers) { browser in Text(browser.name).tag(browser.id) }
    }

    private func ruleEditor(_ rule: BrowserRule, at index: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Toggle("Rule \(index + 1)", isOn: field(\.enabled, rule: rule))
                    .toggleStyle(.checkbox)
                Spacer()
                Button("Move Up", systemImage: "chevron.up") { move(rule, by: -1) }
                    .labelStyle(.iconOnly).disabled(index == 0)
                Button("Move Down", systemImage: "chevron.down") { move(rule, by: 1) }
                    .labelStyle(.iconOnly).disabled(index == rules.count - 1)
                Button("Delete Rule", systemImage: "trash") {
                    storedRules = BrowserRules.encode(rules.filter { $0.id != rule.id })
                }
                .labelStyle(.iconOnly)
            }
            TextField("Domain", text: field(\.domain, rule: rule), prompt: Text(verbatim: "example.com"))
            HStack {
                TextField("Source Bundle ID", text: field(\.source, rule: rule), prompt: Text("Any app"))
                Button("Choose App…") { chooseSource(rule) }
            }
            Picker("Open In", selection: field(\.browser, rule: rule)) {
                Text("Choose Browser").tag("")
                browserOptions
                if !rule.browser.isEmpty, !browsers.contains(where: { $0.id == rule.browser }) {
                    Text(rule.browser + " (Unavailable)").tag(rule.browser)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func field<Value>(_ key: WritableKeyPath<BrowserRule, Value>, rule: BrowserRule) -> Binding<Value> {
        Binding {
            rules.first { $0.id == rule.id }?[keyPath: key] ?? rule[keyPath: key]
        } set: { value in
            var updated = rules
            guard let index = updated.firstIndex(where: { $0.id == rule.id }) else { return }
            updated[index][keyPath: key] = value
            storedRules = BrowserRules.encode(updated)
        }
    }

    private func chooseSource(_ rule: BrowserRule) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        if panel.runModal() == .OK, let url = panel.url, let identifier = Bundle(url: url)?.bundleIdentifier {
            field(\.source, rule: rule).wrappedValue = identifier
        }
    }

    private func move(_ rule: BrowserRule, by offset: Int) {
        var updated = rules
        guard let index = updated.firstIndex(where: { $0.id == rule.id }),
              updated.indices.contains(index + offset) else { return }
        updated.swapAt(index, index + offset)
        storedRules = BrowserRules.encode(updated)
    }

    private func setDefault() {
        requesting = true
        error = nil
        Task { @MainActor in
            defer { requesting = false; isDefault = BrowserRoutingService.isDefault }
            do {
                try await BrowserRoutingService.requestDefault()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
