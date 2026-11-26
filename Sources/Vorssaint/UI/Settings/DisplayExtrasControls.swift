// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

struct DisplayBrightnessLinkToggle: View {
    @AppStorage(DefaultsKey.displayBrightnessLinked) private var linked = false
    @ObservedObject private var service = BrightnessService.shared

    var body: some View {
        Toggle("Match built-in brightness", isOn: $linked)
            .help("External displays follow changes to your MacBook display brightness.")
            .disabled(!linked && !service.displays.contains { $0.isBuiltIn && $0.isActive && $0.method == .system })
            .onChange(of: linked) { _, _ in service.syncWithPreferences() }
    }
}

struct DisplayExtrasControls: View {
    let display: BrightnessDisplay
    var example: Example?
    @ObservedObject private var modeService = DisplayModeService.shared
    @ObservedObject private var brightness = BrightnessService.shared
    @AppStorage(DefaultsKey.displayPresets) private var stored = Data()
    @State private var expanded = false
    @State private var modes: [DisplayModeChoice] = []
    @State private var current: DisplayModeChoice?
    @State private var naming = false
    @State private var presetName = ""
    @State private var saveResolution = true

    struct Example {
        let current: DisplayModeChoice
        let modes: [DisplayModeChoice]
        let presets: [DisplayPreset]
    }

    private var identity: String? { DisplayModeSupport.identity(display.id) }

    private var presets: [DisplayPreset] {
        if let example { return example.presets }
        guard let identity else { return [] }
        return DisplayPreset.decode(stored)[identity] ?? []
    }

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 10) {
                if let preview = modeService.preview, preview.display == display.id {
                    previewControls
                }
                HStack {
                    Text("Resolution")
                    Spacer()
                    modeMenu
                }
                if display.method == .software, CGDisplayIsInMirrorSet(display.id) == 0 || example != nil {
                    Toggle("Use software shade", isOn: Binding(
                        get: { brightness.prefersOverlayDimming(display) },
                        set: { brightness.setOverlayDimming($0, for: display) }))
                        .help("Use this if the standard software dimming slider has no visible effect.")
                    if brightness.overlayDimmingDisplays.contains(display.id) {
                        Text("This display is using a software shade.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                if display.method != nil, identity != nil || example != nil { presetControls }
                if let status = modeService.status {
                    Text(status).font(.caption).foregroundStyle(.red)
                }
            }
            .padding(.top, 9)
        } label: {
            HStack {
                Text("Resolution & Presets")
                if let current {
                    Text(current.title).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .onChange(of: expanded) { _, open in if open { refreshModes() } }
        .onAppear {
            if example != nil { expanded = true; refreshModes() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            if expanded { refreshModes() }
        }
        .onChange(of: modeService.preview?.id) { _, _ in if expanded { refreshModes() } }
    }

    private var previewControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Keep this resolution?", systemImage: "clock")
                .font(.headline)
            Text("The previous resolution returns after 15 seconds.")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack {
                Button("Revert") { modeService.revert() }
                Button("Keep") { modeService.keep() }
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
    }

    private var modeMenu: some View {
        Menu(current?.title ?? "Choose Resolution") {
            let high = modes.filter(\.isHiDPI)
            let standard = modes.filter { !$0.isHiDPI }
            if !high.isEmpty {
                Section("HiDPI") { modeButtons(high) }
            }
            if !standard.isEmpty {
                Section("Standard") { modeButtons(standard) }
            }
        }
        .fixedSize()
        .disabled(modes.count < 2 || modeService.preview != nil)
    }

    private func modeButtons(_ choices: [DisplayModeChoice]) -> some View {
        ForEach(choices) { choice in
            Button {
                modeService.apply(choice, to: display.id)
                refreshModes()
            } label: {
                if choice == current { Label(choice.title, systemImage: "checkmark") }
                else { Text(choice.title) }
            }
        }
    }

    private var presetControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Presets")
                Spacer()
                if !presets.isEmpty {
                    Menu("Apply Preset") {
                        ForEach(presets) { item in
                            Button(item.name) { apply(item) }
                        }
                        Divider()
                        Menu("Remove Preset") {
                            ForEach(presets) { item in
                                Button(item.name, role: .destructive) {
                                    save(presets.filter { $0.id != item.id })
                                }
                            }
                        }
                    }
                    .fixedSize()
                    .disabled(modeService.preview != nil)
                }
                Button(naming ? "Cancel" : "Save Current…") {
                    naming.toggle()
                    presetName = ""
                }
                .disabled(presets.count >= 20 || modeService.preview != nil)
            }
            if naming {
                HStack {
                    TextField("Preset name", text: $presetName).textFieldStyle(.roundedBorder)
                    Toggle("Save resolution", isOn: $saveResolution)
                        .toggleStyle(.checkbox)
                        .disabled(current == nil)
                    Button("Save") { saveCurrentPreset() }
                        .disabled(presetName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func refreshModes() {
        if let example {
            current = example.current
            modes = example.modes
        } else {
            current = CGDisplayCopyDisplayMode(display.id).map(DisplayModeSupport.choice)
            modes = DisplayModeSupport.modes(display.id)
        }
    }

    private func saveCurrentPreset() {
        let name = String(presetName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        guard !name.isEmpty, presets.count < 20 else { return }
        save(presets + [DisplayPreset(name: name, brightness: display.brightness,
                                        mode: saveResolution ? current : nil)])
        naming = false
    }

    private func save(_ items: [DisplayPreset]) {
        guard let identity else { return }
        var all = DisplayPreset.decode(stored)
        all[identity] = items
        if let data = try? JSONEncoder().encode(all) { stored = data }
    }

    private func apply(_ item: DisplayPreset) {
        guard let identity else { return }
        let applyBrightness = {
            guard DisplayModeSupport.identity(display.id) == identity,
                  brightness.displays.contains(where: { $0.id == display.id && $0.isActive && $0.method != nil })
            else { return }
            brightness.setBrightness(item.brightness, for: display.id, announces: false)
        }
        if let mode = item.mode {
            modeService.apply(mode, to: display.id, onKeep: applyBrightness)
            refreshModes()
        } else {
            applyBrightness()
        }
    }
}
