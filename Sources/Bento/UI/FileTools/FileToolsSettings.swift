// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

struct FileToolsSettings: View {
    @ObservedObject private var automation = FileAutomation.shared
    @AppStorage(DefaultsKey.fileToolsWatchAirDrop) private var watchAirDrop = false
    @AppStorage(DefaultsKey.fileToolsOptimizeClipboard) private var optimizeClipboard = false
    @AppStorage(DefaultsKey.fileToolsOptimizeScreenshots) private var optimizeScreenshots = false

    var body: some View {
        Form {
            Section("File Tools") {
                Button("Open Converter…") { FileToolsWindow.shared.show() }
                Button("Open Archives…") { FileToolsWindow.shared.show(tab: .archives) }
                BentoSurfaceStylePicker(key: DefaultsKey.fileToolsOpenAs) // Bento: aiusage
                Text("Drop files on Bento’s menu bar icon or the Shelf’s Convert Files button, or open the converter from Finder’s Services menu or the Command Bar.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("AirDrop") {
                Toggle("Convert AirDrop media in Downloads", isOn: $watchAirDrop)
                    .onChange(of: watchAirDrop) { _, _ in automation.syncWithPreferences() }
                Text("Save JPG and MP4 copies next to newly received files. Bento waits for the existing AirDrop Converter to be retired before processing.")
                    .font(.caption).foregroundStyle(.secondary)
                if watchAirDrop, !automation.airDropStatus.isEmpty {
                    Label(automation.airDropStatus, systemImage: "arrow.down.to.line")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Optimization") {
                Toggle("Optimize copied images and videos", isOn: $optimizeClipboard)
                    .onChange(of: optimizeClipboard) { _, _ in automation.syncWithPreferences() }
                Text("Replace the current clipboard item only when the result is smaller. Optimized file copies stay in Bento’s cache for up to a week.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Use smaller files for screenshots", isOn: $optimizeScreenshots)
                Text("Save opaque screenshots as JPEG when that makes the file smaller. Screenshots with transparency stay PNG.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
