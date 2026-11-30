// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import UniformTypeIdentifiers

struct RadialAppTriggerControls: View {
    @Binding var applicationID: String?
    @Binding var swipe: RadialTrackpadSwipe?
    @Binding var behavior: RadialMenuProfile.TriggerBehavior

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("Active app")
                Spacer()
                if let applicationID {
                    Text(appName(applicationID)).foregroundStyle(.secondary)
                    Button("Clear", systemImage: "xmark.circle") { self.applicationID = nil }
                        .labelStyle(.iconOnly).buttonStyle(.borderless)
                        .help("Use this trigger in all apps")
                } else {
                    Text("All apps").foregroundStyle(.secondary)
                }
                Button("Choose App…") { chooseApp() }
            }
            Picker("Trackpad swipe", selection: $swipe) {
                Text("Off").tag(nil as RadialTrackpadSwipe?)
                ForEach(RadialTrackpadSwipe.allCases) { direction in
                    Text(direction.title).tag(Optional(direction))
                }
            }
            if swipe != nil {
                Text("A matching macOS trackpad gesture may also run.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Picker("On trigger", selection: $behavior) {
                ForEach(RadialMenuProfile.TriggerBehavior.allCases) { option in
                    Text(option.rawValue).tag(option)
                }
            }
            if behavior == .sequence {
                Text("Runs actions from left to right in the Actions list.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func appName(_ bundleID: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return bundleID }
        return url.deletingPathExtension().lastPathComponent
    }

    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK, let url = panel.url, let bundleID = Bundle(url: url)?.bundleIdentifier else { return }
        applicationID = bundleID
    }
}

struct RadialAppleScriptEditor: View {
    @Binding var source: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Script")
            TextEditor(text: $source)
                .font(.system(.body, design: .monospaced))
                .frame(minHeight: 110)
                .accessibilityLabel("AppleScript source")
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.quaternary))
            Text("Scripts that control other apps may ask for Automation permission.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
