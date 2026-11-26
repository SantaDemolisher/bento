// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI

struct RecallView: View {
    @ObservedObject var model: RecallWindow
    var loadFrames = true

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("Recall", selection: Binding(get: { model.tab }, set: { model.open($0) })) {
                    ForEach(RecallWindow.Tab.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 180)
                Spacer()
                if model.loading { ProgressView().controlSize(.small) }
                Label("Local Screen History", systemImage: "lock")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(16)
            Divider()
            if let error = model.error {
                HStack {
                    Label(error, systemImage: "exclamationmark.triangle")
                    Spacer()
                    Button("Retry", action: model.retry)
                }
                .font(.callout)
                .padding(12)
                .background(Color.orange.opacity(0.12))
            }
            switch model.tab {
            case .search: search
            case .timeline: timeline
            }
        }
        .frame(minWidth: 720, minHeight: 450)
    }

    private var search: some View {
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search text on screen", text: $model.query)
                    .onSubmit { model.search() }
                TextField("App (optional)", text: $model.app)
                    .frame(width: 125)
                    .onSubmit { model.search() }
                Picker("Time Range", selection: $model.range) {
                    ForEach(RecallWindow.Range.allCases) { Text($0.rawValue).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
                Button("Search") { model.search() }
                    .buttonStyle(.borderedProminent)
            }
            .padding(12)
            Divider()
            if model.moments.isEmpty {
                ContentUnavailableView {
                    Label(model.loading ? "Searching History…" : model.searched ? "No Matches" : "Search Screen History",
                          systemImage: "magnifyingglass")
                } description: {
                    Text(model.searched ? "Try another phrase or widen the time range."
                         : "Enter words from a window or select an app and time range.")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HSplitView {
                    VStack(spacing: 0) {
                        List(model.moments, selection: $model.selection) { moment in
                            VStack(alignment: .leading, spacing: 5) {
                                Text(moment.title).fontWeight(.medium).lineLimit(1)
                                Text(moment.app ?? moment.date.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                if !moment.text.isEmpty {
                                    Text(moment.text).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                }
                            }
                            .padding(.vertical, 4)
                            .tag(moment.id)
                        }
                        .listStyle(.inset)
                        HStack {
                            Button("Previous", systemImage: "chevron.left") { model.search(page: model.offset - RecallClient.pageSize) }
                                .labelStyle(.iconOnly).disabled(model.offset == 0 || model.loading)
                            Spacer()
                            Text("\(model.offset + 1)–\(model.offset + model.moments.count) of \(model.total.formatted())")
                                .font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Button("Next", systemImage: "chevron.right") { model.search(page: model.offset + RecallClient.pageSize) }
                                .labelStyle(.iconOnly).disabled(model.offset + RecallClient.pageSize >= model.total || model.loading)
                        }
                        .padding(9)
                    }
                    .frame(minWidth: 250, idealWidth: 310)
                    detail(showTimelineButton: true).frame(minWidth: 400)
                }
            }
        }
    }

    private var timeline: some View {
        VStack(spacing: 0) {
            HStack {
                Button("Previous Day", systemImage: "chevron.left") { model.moveDay(-1) }
                    .labelStyle(.iconOnly)
                    .keyboardShortcut("[", modifiers: [])
                DatePicker("Timeline Day", selection: Binding(get: { model.day }, set: model.selectDay),
                           in: ...Date(), displayedComponents: .date)
                    .labelsHidden().fixedSize()
                Button("Next Day", systemImage: "chevron.right") { model.moveDay(1) }
                    .labelStyle(.iconOnly)
                    .keyboardShortcut("]", modifiers: [])
                    .disabled(Calendar.current.isDateInToday(model.day))
                Spacer()
                Button("Refresh", systemImage: "arrow.clockwise", action: model.loadTimeline)
                    .labelStyle(.iconOnly).disabled(model.loading)
            }
            .padding(12)
            Divider()
            if model.frames.isEmpty {
                ContentUnavailableView {
                    Label(model.loading ? "Loading Timeline…" : "No Screen Captures", systemImage: "clock.arrow.circlepath")
                } description: {
                    Text("Choose another day to browse your recorded screen history.")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                detail(showTimelineButton: false)
                Divider()
                HStack(spacing: 10) {
                    Button("Previous Frame", systemImage: "backward.end") { model.moveFrame(-1) }
                        .labelStyle(.iconOnly).disabled(model.frameIndex == 0)
                        .keyboardShortcut(.leftArrow, modifiers: [])
                    Button(model.playing ? "Pause" : "Play", systemImage: model.playing ? "pause.fill" : "play.fill",
                           action: model.togglePlayback)
                        .labelStyle(.iconOnly).disabled(model.frames.count < 2)
                        .keyboardShortcut(.space, modifiers: [])
                    Button("Next Frame", systemImage: "forward.end") { model.moveFrame(1) }
                        .labelStyle(.iconOnly).disabled(model.frameIndex + 1 >= model.frames.count)
                        .keyboardShortcut(.rightArrow, modifiers: [])
                    Slider(value: Binding(get: { Double(model.frameIndex) }, set: { model.selectFrame(Int($0)) }),
                           in: 0...Double(max(1, model.frames.count - 1)), step: 1) {
                        Text("Timeline")
                    }
                    .labelsHidden().disabled(model.frames.count < 2)
                    VStack(alignment: .trailing, spacing: 3) {
                        Text(model.selectedMoment?.date.formatted(date: .omitted, time: .standard) ?? "")
                            .font(.callout)
                        Text("\(model.frameIndex + 1) of \(model.frames.count)")
                            .font(.caption2)
                    }
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                }
                .padding(12)
            }
        }
    }

    @ViewBuilder private func detail(showTimelineButton: Bool) -> some View {
        if let moment = model.selectedMoment {
            RecallMomentView(moment: moment, loadFrames: loadFrames,
                             showTimeline: showTimelineButton ? { model.openInTimeline(moment) } : nil)
                .id(moment.id)
        } else {
            ContentUnavailableView("Choose a Result", systemImage: "rectangle.on.rectangle")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

struct RecallMomentView: View {
    let moment: RecallMoment
    let loadFrames: Bool
    var showTimeline: (() -> Void)?
    @State private var image: NSImage?
    @State private var imageError: String?
    @State private var text = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(moment.title).font(.headline).lineLimit(2)
                        Text([moment.app, moment.date.formatted(date: .abbreviated, time: .shortened)]
                            .compactMap { $0 }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let showTimeline, moment.frameID != nil { Button("Timeline", action: showTimeline) }
                    let displayedText = text.isEmpty ? moment.text : text
                    if !displayedText.isEmpty {
                        Button("Copy Text", systemImage: "doc.on.doc") { SelectionActionsService.copy(displayedText) }
                            .labelStyle(.iconOnly)
                            .help("Copy recorded text")
                    }
                }
                if moment.frameID != nil {
                    Group {
                        if let image {
                            Image(nsImage: image).resizable().scaledToFit()
                                .accessibilityLabel("Recorded screenshot")
                        } else {
                            VStack(spacing: 8) {
                                Image(systemName: "rectangle.on.rectangle").font(.title)
                                Text(imageError ?? "Recorded Screenshot").font(.caption)
                                if loadFrames, imageError == nil { ProgressView().controlSize(.small) }
                            }
                            .foregroundStyle(.secondary)
                            .padding(16)
                            .frame(maxWidth: .infinity, minHeight: 150)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
                }
                if let website = moment.website {
                    Link(website.host ?? "Open Saved Link", destination: website)
                }
                if !text.isEmpty || !moment.text.isEmpty {
                    Text(text.isEmpty ? moment.text : text)
                        .font(.callout).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(16)
        }
        .task(id: moment.frameID) {
            guard loadFrames, let id = moment.frameID else { return }
            async let context = try? RecallClient.shared.context(id)
            do {
                let data = try await RecallClient.shared.image(id)
                try Task.checkCancellation()
                image = NSImage(data: data)
                if image == nil { imageError = "This screenshot couldn’t be decoded." }
            } catch {
                if !Task.isCancelled { imageError = error.localizedDescription }
            }
            if let result = await context, !Task.isCancelled { text = result.text ?? "" }
        }
    }
}

struct RecallSettings: View {
    var body: some View {
        Form {
            Section("Recall") {
                Label("Recorded by screenpipe", systemImage: "clock.arrow.circlepath")
                Text("Bento reads the local recorder when you open a search or timeline. Your screen history stays on this Mac.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Search Screen History…") { RecallWindow.shared.show() }
                Button("Open Timeline…") { RecallWindow.shared.show(tab: .timeline) }
                BentoSurfaceStylePicker(key: DefaultsKey.recallOpenAs) // Bento: aiusage
            }
        }
        .formStyle(.grouped)
    }
}
