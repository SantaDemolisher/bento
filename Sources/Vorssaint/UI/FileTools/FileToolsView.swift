// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI

struct FileToolsView: View {
    @ObservedObject var model: FileToolsWindow
    @State private var dropTarget = false

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            Group {
                switch model.tab {
                case .converter: converter
                case .archives: archives
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(dropTarget ? Color.accentColor.opacity(0.08) : Color.clear)
            .dropDestination(for: URL.self) { urls, _ in
                guard !model.busy, urls.contains(where: \.isFileURL) else { return false }
                model.add(urls)
                return true
            } isTargeted: {
                dropTarget = $0
            }
            Divider()
            footer
        }
        .frame(minWidth: 540, minHeight: 360)
    }

    private var toolbar: some View {
        HStack(spacing: 12) {
            Picker("Mode", selection: $model.tab) {
                ForEach(FileToolsWindow.Tab.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 185)
            .disabled(model.busy)
            Spacer()
            Button("Add Files…", systemImage: "plus", action: model.pickInputs)
                .keyboardShortcut("o", modifiers: .command)
                .disabled(model.busy)
        }
        .padding(16)
    }

    @ViewBuilder private var converter: some View {
        if model.rows.isEmpty {
            ContentUnavailableView {
                Label("Convert Files", systemImage: "arrow.triangle.swap")
            } description: {
                Text("Drop files here to choose an output for each item.")
            } actions: {
                Button("Choose Files…", action: model.pickInputs)
            }
        } else {
            List(model.rows) { row in
                HStack(alignment: .top, spacing: 12) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: row.input.path))
                        .resizable()
                        .frame(width: 30, height: 30)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(row.input.lastPathComponent).fontWeight(.medium).lineLimit(1)
                        if let error = row.error {
                            Text(error).font(.caption).foregroundStyle(.red).lineLimit(3).help(error)
                        } else if let output = row.output {
                            reveal(output).font(.caption)
                        } else if let category = row.inspection?.category {
                            Text(category).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if let formats = row.inspection?.formats, !formats.isEmpty {
                        Picker("Output", selection: Binding(get: { row.format }, set: { model.setFormat($0, for: row.input) })) {
                            ForEach(formats) { Text($0.label).tag($0.id) }
                        }
                        .labelsHidden()
                        .frame(width: 205)
                        .help(formats.first(where: { $0.id == row.format })?.note ?? "")
                        .disabled(model.busy)
                    }
                    Button("Remove", systemImage: "xmark", action: { model.remove(row.input) })
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .disabled(model.busy)
                }
                .padding(.vertical, 6)
            }
            .listStyle(.inset)
        }
    }

    @ViewBuilder private var archives: some View {
        if model.archiveInputs.isEmpty {
            ContentUnavailableView {
                Label("Archives", systemImage: "archivebox")
            } description: {
                Text("Drop an archive to preview or extract it. Drop files or folders to package them.")
            } actions: {
                Button("Choose Files…", action: model.pickInputs)
            }
        } else {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(model.archiveInputs.count == 1
                         ? model.archiveInputs[0].lastPathComponent
                         : "\(model.archiveInputs.count) selected items")
                        .font(.headline)
                        .lineLimit(1)
                    Spacer()
                    Button("Clear", action: model.clearArchives).disabled(model.busy)
                }
                .padding([.top, .horizontal], 16)
                if let error = model.archiveError {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                        .padding(.horizontal, 16)
                }
                if let output = model.archiveOutput { reveal(output).padding(.horizontal, 16) }
                if model.canExtract {
                    if model.archiveEntries.count == FileArchive.previewLimit {
                        Text("Showing the first \(FileArchive.previewLimit.formatted()) entries")
                            .font(.caption).foregroundStyle(.secondary)
                            .padding(.horizontal, 16)
                    }
                    List(model.archiveEntries) { entry in
                        HStack {
                            Label(entry.path, systemImage: entry.isDirectory ? "folder" : "doc")
                                .lineLimit(1)
                                .help(entry.path)
                            Spacer()
                            if !entry.isDirectory {
                                Text(entry.size.formatted(.byteCount(style: .file))).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .listStyle(.inset)
                } else {
                    List(model.archiveInputs, id: \.self) { url in
                        Label(url.lastPathComponent, systemImage: "doc")
                    }
                    .listStyle(.inset)
                }
            }
        }
    }

    private func reveal(_ url: URL) -> some View {
        Button(url.lastPathComponent, systemImage: "checkmark.circle") {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
        .buttonStyle(.link)
        .help("Show in Finder")
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Menu {
                Button("Beside Originals") { model.destination = nil }
                Button("Choose Folder…", action: model.pickDestination)
            } label: {
                Label(model.destination?.lastPathComponent ?? "Beside Originals", systemImage: "folder")
                    .lineLimit(1)
            }
            .fixedSize()
            .disabled(model.busy)
            Spacer()
            if model.busy {
                ProgressView().controlSize(.small)
                Button("Stop", action: model.stop)
            } else if model.tab == .converter {
                Picker("Quality", selection: $model.quality) {
                    ForEach(BentoFileConverter.Quality.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
                Button("Convert", action: model.convert)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!model.canConvert)
            } else if model.canExtract {
                Button("Extract", action: model.extract)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            } else {
                Picker("Archive Format", selection: $model.archiveFormat) {
                    ForEach(FileArchive.Format.allCases) { Text($0.name).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
                Button("Compress", action: model.compress)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.archiveInputs.isEmpty)
            }
        }
        .padding(16)
    }
}
