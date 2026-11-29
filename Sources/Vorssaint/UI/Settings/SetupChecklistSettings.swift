// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import AVFoundation
import Contacts
import CoreBluetooth
import CoreLocation
import EventKit
import SwiftUI

/// Every permission Bento can use, what it unlocks, its live state and one
/// button. Reading the states never shows a prompt; only the buttons do.
final class SetupChecklistModel: NSObject, ObservableObject, CLLocationManagerDelegate {
    struct Item: Identifiable, Equatable {
        let id: String
        let title: String
        let detail: String
        let symbol: String
        let tint: Color
        var status: SetupChecklistSupport.Status
        var canAsk: Bool
    }

    struct Browser: Identifiable, Equatable {
        let id: String
        let name: String
        var status: SetupChecklistSupport.Status
        var isRunning: Bool
    }

    @Published private(set) var essentials: [Item] = []
    @Published private(set) var connections: [Item] = []
    @Published private(set) var personal: [Item] = []
    @Published private(set) var audio: [Item] = []
    @Published private(set) var browsers: [Browser] = []

    private let location = CLLocationManager()
    private var bluetoothAsker: CBCentralManager?
    private var timer: Timer?
    private var checkingBrowsers = false

    /// Browsers Bento reads tabs and pages from through Apple Events.
    static let scriptableBrowsers: [String] = [
        "com.apple.Safari", "com.google.Chrome", "company.thebrowser.Browser", "com.microsoft.edgemac",
        "com.vivaldi.Vivaldi", "com.brave.Browser", "com.apple.SafariTechnologyPreview",
    ]

    override init() {
        super.init()
        location.delegate = self
        refresh()
    }

    func start() {
        Permissions.shared.refresh()
        refresh()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.refresh() }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func refresh() {
        let permissions = Permissions.shared
        essentials = [
            Item(id: "accessibility", title: "Accessibility",
                 detail: "Window snapping, the launcher's menu search, mouse buttons, text selection actions.",
                 symbol: "accessibility", tint: .blue,
                 status: AXIsProcessTrusted() ? .granted : .notAsked, canAsk: true),
            Item(id: "inputMonitoring", title: "Input Monitoring",
                 detail: "Global shortcuts that watch keys, the auto clicker and mouse hold routines.",
                 symbol: "keyboard", tint: .purple,
                 status: CGPreflightListenEventAccess() ? .granted : .notAsked, canAsk: true),
            Item(id: "screenRecording", title: "Screen Recording",
                 detail: "Screenshots, screen text capture (OCR), window previews and the recorder.",
                 symbol: "rectangle.dashed.badge.record", tint: .red,
                 status: CGPreflightScreenCaptureAccess() ? .granted : .notAsked, canAsk: true),
        ]
        let locationStatus: SetupChecklistSupport.Status
        switch location.authorizationStatus {
        case .authorizedAlways, .authorized: locationStatus = .granted
        case let status where status.rawValue == 4: locationStatus = .granted // Bento: final
        case .denied, .restricted: locationStatus = .denied
        default: locationStatus = .notAsked
        }
        let bluetoothStatus: SetupChecklistSupport.Status
        switch CBManager.authorization {
        case .allowedAlways: bluetoothStatus = .granted
        case .denied, .restricted: bluetoothStatus = .denied
        default: bluetoothStatus = .notAsked
        }
        connections = [
            Item(id: "location", title: "Location",
                 detail: "Wi-Fi network names in the Wi-Fi tab and local weather in Today.",
                 symbol: "location.fill", tint: .blue, status: locationStatus,
                 canAsk: location.authorizationStatus == .notDetermined),
            Item(id: "bluetooth", title: "Bluetooth",
                 detail: "Paired devices, their batteries and one-click connect in the Bluetooth tab.",
                 symbol: "dot.radiowaves.left.and.right", tint: .indigo, status: bluetoothStatus,
                 canAsk: CBManager.authorization == .notDetermined),
            Item(id: "localNetwork", title: "Local Network",
                 detail: "Finding and controlling your Hue bridge. macOS asks the first time Bento looks.",
                 symbol: "network", tint: .cyan, status: .unknowable("Asked on first use"), canAsk: false),
        ]
        let calendarStatus: SetupChecklistSupport.Status
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess, .authorized: calendarStatus = .granted
        case .denied, .restricted, .writeOnly: calendarStatus = .denied
        default: calendarStatus = .notAsked
        }
        let contactsStatus: SetupChecklistSupport.Status
        switch CNContactStore.authorizationStatus(for: .contacts) {
        case .authorized, .limited: contactsStatus = .granted
        case .denied, .restricted: contactsStatus = .denied
        default: contactsStatus = .notAsked
        }
        personal = [
            Item(id: "calendar", title: "Calendar",
                 detail: "Your agenda in Today and Focus, join-meeting buttons and quick event creation.",
                 symbol: "calendar", tint: .red, status: calendarStatus,
                 canAsk: EKEventStore.authorizationStatus(for: .event) == .notDetermined),
            Item(id: "contacts", title: "Contacts",
                 detail: "Searching people from the launcher.",
                 symbol: "person.crop.circle", tint: .brown, status: contactsStatus,
                 canAsk: CNContactStore.authorizationStatus(for: .contacts) == .notDetermined),
            Item(id: "fullDiskAccess", title: "Full Disk Access",
                 detail: "Browser history and bookmarks in the launcher, the cleaner and the uninstaller.",
                 symbol: "externaldrive.fill", tint: PanelPalette.slate,
                 status: permissions.fullDiskAccess ? .granted : (permissions.checkedFullDiskAccess ? .notAsked : .unknowable("Checking…")),
                 canAsk: false),
        ]
        let micStatus: SetupChecklistSupport.Status
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: micStatus = .granted
        case .denied, .restricted: micStatus = .denied
        default: micStatus = .notAsked
        }
        audio = [
            Item(id: "microphone", title: "Microphone",
                 detail: "The input level meter, mic mute and recording your voice with the screen.",
                 symbol: "mic.fill", tint: .orange, status: micStatus,
                 canAsk: AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined),
            Item(id: "systemAudio", title: "System Audio Recording",
                 detail: "Per-app volume, the equalizer and the island's live music bars.",
                 symbol: "waveform", tint: .pink, status: .unknowable("Asked on first use"), canAsk: false),
        ]
        refreshBrowsers()
    }

    private func refreshBrowsers() {
        let installed = BrowserRoutingService.installedBrowsers()
            .filter { Self.scriptableBrowsers.contains($0.id) }
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        let previous = Dictionary(uniqueKeysWithValues: browsers.map { ($0.id, $0.status) })
        browsers = installed.map { browser in
            Browser(id: browser.id, name: browser.name,
                    status: previous[browser.id] ?? .unknowable("Checking…"),
                    isRunning: running.contains(browser.id))
        }
        // Asking about Apple Events can wait on the browser, so it runs off
        // the main thread, and never with a prompt.
        guard !checkingBrowsers else { return }
        checkingBrowsers = true
        let ids = browsers.map { ($0.id, $0.isRunning) }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let results = ids.map { id, isRunning in
                (id, isRunning ? Self.automationStatus(id, ask: false) : .unknowable("Open it to check"))
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.checkingBrowsers = false
                for ((id, status), (_, wasRunning)) in zip(results, ids) {
                    if let index = self.browsers.firstIndex(where: { $0.id == id }),
                       self.browsers[index].isRunning == wasRunning, self.browsers[index].status != status {
                        self.browsers[index].status = status
                    }
                }
            }
        }
    }

    static func automationStatus(_ bundleID: String, ask: Bool) -> SetupChecklistSupport.Status {
        var descriptor = AEAddressDesc()
        let created = bundleID.withCString { pointer in
            AECreateDesc(typeApplicationBundleID, pointer, bundleID.utf8.count, &descriptor)
        }
        guard created == noErr else { return .unknowable("Open it to check") }
        defer { AEDisposeDesc(&descriptor) }
        switch AEDeterminePermissionToAutomateTarget(&descriptor, typeWildCard, typeWildCard, ask) {
        case noErr: return .granted
        case OSStatus(errAEEventNotPermitted): return .denied
        case OSStatus(errAEEventWouldRequireUserConsent): return .notAsked
        default: return .unknowable("Open it to check")
        }
    }

    // MARK: Buttons

    func perform(_ item: Item) {
        let action = SetupChecklistSupport.action(for: item.status, canAsk: item.canAsk)
        let permissions = Permissions.shared
        switch (item.id, action) {
        case (_, .none): return
        case ("accessibility", .ask): permissions.requestAccessibility()
        case ("accessibility", _): permissions.openAccessibilitySettings()
        case ("screenRecording", .ask): permissions.requestScreenRecording()
        case ("screenRecording", _): permissions.openScreenRecordingSettings()
        case ("inputMonitoring", .ask):
            if !CGRequestListenEventAccess() { Self.openPrivacy("Privacy_ListenEvent") }
        case ("inputMonitoring", _): Self.openPrivacy("Privacy_ListenEvent")
        case ("location", .ask): location.requestWhenInUseAuthorization()
        case ("location", _): Self.openPrivacy("Privacy_LocationServices")
        case ("bluetooth", .ask):
            bluetoothAsker = CBCentralManager(delegate: nil, queue: nil,
                                              options: [CBCentralManagerOptionShowPowerAlertKey: false])
        case ("bluetooth", _): Self.openPrivacy("Privacy_Bluetooth")
        case ("localNetwork", _): Self.openPrivacy("Privacy_LocalNetwork")
        case ("calendar", .ask): permissions.requestCalendar()
        case ("calendar", _): permissions.openCalendarSettings()
        case ("contacts", .ask):
            CNContactStore().requestAccess(for: .contacts) { [weak self] _, _ in
                DispatchQueue.main.async { self?.refresh() }
            }
        case ("contacts", _): Self.openPrivacy("Privacy_Contacts")
        case ("fullDiskAccess", _): permissions.requestFullDiskAccess()
        case ("microphone", .ask):
            permissions.requestMicrophone { [weak self] _ in self?.refresh() }
        case ("microphone", _): permissions.openMicrophoneSettings()
        case ("systemAudio", _): permissions.openAudioCaptureSettings()
        default: break
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.refresh() }
    }

    func perform(_ browser: Browser) {
        if !browser.isRunning {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: browser.id) {
                NSWorkspace.shared.openApplication(at: url, configuration: .init()) { [weak self] _, _ in
                    DispatchQueue.main.async { self?.refresh() }
                }
            }
            return
        }
        guard browser.status == .notAsked else {
            Permissions.shared.openAutomationSettings()
            return
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            _ = Self.automationStatus(browser.id, ask: true)
            DispatchQueue.main.async { self?.refresh() }
        }
    }

    static func openPrivacy(_ pane: String) {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") else { return }
        NSWorkspace.shared.open(url)
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        DispatchQueue.main.async { [weak self] in self?.refresh() }
    }
}

/// Bento: final — one step on the "What's left" list: why it matters, its
/// live state and the single button that moves it forward.
struct SetupStep: Identifiable, Equatable {
    let id: String
    let title: String
    let detail: String
    let symbol: String
    let tint: Color
    var status: SetupChecklistSupport.Status
    var button: String?

    var isDone: Bool { status == .granted }

    static func == (lhs: SetupStep, rhs: SetupStep) -> Bool {
        lhs.id == rhs.id && lhs.status == rhs.status && lhs.button == rhs.button && lhs.title == rhs.title
    }
}

struct SetupChecklistSettings: View {
    @StateObject private var model = SetupChecklistModel()
    @ObservedObject private var power = PowerControlService.shared
    @ObservedObject private var settingsWindow = SettingsWindowVisibility.shared
    @State private var isDefaultBrowser = BrowserRoutingService.isDefault
    @State private var defaultBrowserFailed = false
    /// The steps that were open when the page appeared (and any that open
    /// later) stay listed, ticking to ✓ as they are done, so progress shows.
    @State private var stepIDs: Set<String> = []
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Form {
            Section {
                header
            }
            Section {
                whatsLeft
            } header: {
                Text(allStepsDone ? "All set" : "What's left")
            } footer: {
                if !allStepsDone {
                    footnote("Each button opens the right place in System Settings or asks macOS directly. Turn Bento on there and come back: the step ticks itself.")
                }
            }
            Section {
                rows(model.essentials)
            } header: {
                Text("Essentials")
            } footer: {
                footnote("Most of Bento works with these three. Each opens its list in System Settings; turn Bento on there.")
            }
            Section("Connections") { rows(model.connections) }
            Section("Calendar, contacts and files") { rows(model.personal) }
            Section("Sound") { rows(model.audio) }
            if !model.browsers.isEmpty {
                Section {
                    ForEach(model.browsers) { browser in
                        browserRow(browser)
                    }
                } header: {
                    Text("Browsers")
                } footer: {
                    footnote("Open tabs and the current page for the launcher, Focus blocking and the browser picker. macOS can only ask while the browser is open.")
                }
            }
            Section {
                helperRow
            } header: {
                Text("Privileged helper")
            } footer: {
                footnote("One helper runs charge limits, fan curves and hard Focus locks. Installing it asks for your administrator password once.")
            }
            Section("Links") {
                defaultBrowserRow
            }
            Section {
                menuBarTips
            } header: {
                Text("Menu bar")
            }
        }
        .formStyle(.grouped)
        .onChange(of: settingsWindow.isVisible, initial: true) { _, visible in
            if visible { model.start() } else { model.stop() }
        }
        .onAppear {
            power.refreshHelperStatus()
            power.refresh()
            collectSteps()
        }
        .onDisappear { model.stop() }
        .onChange(of: allSteps) { _, _ in collectSteps() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            guard settingsWindow.isVisible else { return }
            model.refresh()
            power.refreshHelperStatus()
            power.refresh()
            isDefaultBrowser = BrowserRoutingService.isDefault
        }
    }

    // MARK: Header

    private var header: some View {
        let progress = overallProgress
        let fraction = progress.fraction
        let complete = progress.isComplete
        return HStack(spacing: 16) {
            ZStack {
                Circle().stroke(Color.primary.opacity(0.08), lineWidth: 6)
                Circle()
                    .trim(from: 0, to: fraction)
                    .stroke(AngularGradient(colors: complete ? [.green, .mint, .green] : [.blue, .purple, .pink, .orange, .blue],
                                            center: .center),
                            style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(PanelVibrance.levelAnimation, value: fraction)
                BrandBadge(size: 36)
            }
            .frame(width: 62, height: 62)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("Set Up Bento")
                    .font(.title2.bold())
                Text(complete
                     ? "All setup steps are complete. You can close this page."
                     : "Allow what you use. Nothing here asks macOS for anything until you click its button.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Text(progress.summary)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(complete ? Color.green : Color.accentColor)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .animation(.snappy, value: progress.done)
                    PanelLevelBar(fraction: fraction,
                                  colors: complete ? [.green, .mint] : [.blue, .purple, .pink],
                                  height: 5)
                        .frame(maxWidth: 160)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
    }

    // MARK: What's left

    /// Every step that can still want the owner, in the order that unlocks
    /// the most: essentials, the helper, connections, personal data, sound,
    /// browsers that are open, then links.
    private var allSteps: [SetupStep] {
        var steps: [SetupStep] = []
        for item in model.essentials + model.connections + model.personal + model.audio {
            let action = SetupChecklistSupport.action(for: item.status, canAsk: item.canAsk)
            steps.append(SetupStep(id: item.id, title: item.title, detail: item.detail, symbol: item.symbol,
                                   tint: item.tint, status: item.status,
                                   button: SetupChecklistSupport.buttonTitle(for: action)))
        }
        let helper = helperState
        steps.insert(SetupStep(id: "helper", title: "Bento helper",
                               detail: power.access == .approval
                                   ? "Turn Bento on in System Settings › General › Login Items & Extensions, under Allow in the Background."
                                   : "Charge limits, fan curves and hard Focus locks. Asks for your password once.",
                               symbol: "lock.shield.fill", tint: .green, status: helper.0, button: helper.1),
                     at: min(3, steps.count))
        for browser in model.browsers where browser.isRunning {
            steps.append(SetupStep(id: "browser." + browser.id, title: browser.name,
                                   detail: "Reading its tabs and the current page for the launcher and Focus.",
                                   symbol: "safari.fill", tint: .blue, status: browser.status,
                                   button: SetupChecklistSupport.browserButtonTitle(isRunning: true, status: browser.status)))
        }
        steps.append(SetupStep(id: "defaultBrowser", title: "Open links with Bento",
                               detail: "Each link goes to the right browser by your rules.",
                               symbol: "link", tint: .teal,
                               status: defaultBrowserButton == nil ? .granted : .notAsked,
                               button: defaultBrowserButton))
        return steps
    }

    /// The steps shown: ones open now, plus ones finished while the page is up.
    private var visibleSteps: [SetupStep] {
        SetupChecklistSupport.visibleSteps(allSteps, remembered: stepIDs, isOpen: Self.isOpen)
    }

    private static func isOpen(_ step: SetupStep) -> Bool {
        step.status.isOpen || (step.id == "helper" && step.button != nil)
    }

    private var checklistProgress: SetupChecklistSupport.Progress {
        .init(visibleSteps.map(\.isDone))
    }

    /// Bento: the header counts every step that can be checked ("9 of 11
    /// ready"), so the number means the same on every visit instead of
    /// "0 of 2" when only two steps were left when the page opened.
    private var overallProgress: SetupChecklistSupport.Progress {
        .init(allSteps.filter { $0.isDone || Self.isOpen($0) }.map(\.isDone))
    }

    private var allStepsDone: Bool { checklistProgress.isComplete }

    private func collectSteps() {
        stepIDs.formUnion(allSteps.lazy.filter(Self.isOpen).map(\.id))
    }

    @ViewBuilder
    private var whatsLeft: some View {
        let steps = visibleSteps
        if steps.isEmpty || allStepsDone {
            HStack(spacing: 12) {
                PanelIconChip(symbol: "checkmark", tint: .green, size: 32, filled: true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(steps.isEmpty ? "Nothing left to set up" : "Done — every step is ticked")
                        .font(.headline)
                    Text("New permissions show up here when a feature needs one.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 4)
        } else {
            if steps.contains(where: { !$0.isDone && Self.regrantIDs.contains($0.id) }) { regrantNote }
            ForEach(Array(steps.enumerated()), id: \.element.id) { index, step in
                stepRow(step, number: index + 1, isNext: steps.firstIndex { !$0.isDone } == index)
            }
        }
    }

    /// Permissions macOS keeps in a per-app list, tied to the app's signature.
    private static let regrantIDs: Set<String> = ["accessibility", "inputMonitoring", "screenRecording",
                                                  "fullDiskAccess", "helper"]

    /// Bento: final — after an update signed by a different certificate,
    /// System Settings can still show Bento switched on while macOS ignores
    /// it. Say so once, plainly, above the steps.
    private var regrantNote: some View {
        HStack(alignment: .top, spacing: 12) {
            PanelIconChip(symbol: "arrow.triangle.2.circlepath", tint: .orange, size: 28)
            VStack(alignment: .leading, spacing: 3) {
                Text("Just installed or updated Bento?")
                    .font(.system(size: 13, weight: .semibold))
                Text("macOS ties these permissions to how the app is signed. If Bento already looks switched on in System Settings, turn it off and on again (or remove it with − and add it back). The helper also needs Bento turned on in Login Items & Extensions.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(LinearGradient(colors: [Color.orange.opacity(0.14), Color.orange.opacity(0.04)],
                                 startPoint: .topLeading, endPoint: .bottomTrailing)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(Color.orange.opacity(0.25), lineWidth: 0.8))
    }

    private func stepRow(_ step: SetupStep, number: Int, isNext: Bool) -> some View {
        HStack(alignment: .center, spacing: 12) {
            ZStack {
                Circle()
                    .fill(step.isDone ? AnyShapeStyle(Color.green)
                          : isNext ? AnyShapeStyle(LinearGradient(colors: [step.tint.opacity(0.85), step.tint],
                                                                  startPoint: .top, endPoint: .bottom))
                          : AnyShapeStyle(Color.primary.opacity(0.08)))
                if step.isDone {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                        .transition(.scale.combined(with: .opacity))
                } else {
                    Text("\(number)")
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundStyle(isNext ? Color.white : Color.secondary)
                }
            }
            .frame(width: 26, height: 26)
            .animation(.spring(response: 0.35, dampingFraction: 0.7), value: step.isDone)
            .accessibilityHidden(true)
            PanelIconChip(symbol: step.symbol, tint: step.tint, size: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(step.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(step.isDone ? .secondary : .primary)
                Text(step.isDone ? "Done" : step.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 10)
            if step.isDone {
                StatusPill(status: .granted)
            } else if let title = step.button {
                Button { perform(step) } label: { Text(title).frame(minWidth: 104) }
                    .buttonStyle(.borderedProminent)
                    .tint(isNext ? step.tint : .accentColor)
                    .controlSize(.regular)
            } else {
                StatusPill(status: step.status, attention: true)
            }
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Step \(number): \(step.title), \(step.isDone ? "done" : step.status.title)")
    }

    private func perform(_ step: SetupStep) {
        switch step.id {
        case "helper": power.authorize()
        case "defaultBrowser": makeDefaultBrowser()
        default:
            if step.id.hasPrefix("browser."),
               let browser = model.browsers.first(where: { "browser." + $0.id == step.id }) {
                model.perform(browser)
            } else if let item = (model.essentials + model.connections + model.personal + model.audio)
                .first(where: { $0.id == step.id }) {
                model.perform(item)
            }
        }
    }

    // MARK: Rows

    private func rows(_ items: [SetupChecklistModel.Item]) -> some View {
        ForEach(items) { item in
            checklistRow(symbol: item.symbol, tint: item.tint, title: item.title, caption: item.detail) {
                HStack(spacing: 10) {
                    StatusPill(status: item.status)
                    if let title = SetupChecklistSupport.buttonTitle(
                        for: SetupChecklistSupport.action(for: item.status, canAsk: item.canAsk)) {
                        Button { model.perform(item) } label: { Text(title).frame(minWidth: 92) }
                            .controlSize(.small)
                    } else {
                        Color.clear.frame(width: 112, height: 1)
                    }
                }
            }
        }
    }

    /// A list row with the area's tinted chip instead of a plain glyph.
    private func checklistRow<Accessory: View>(symbol: String, tint: Color, title: String, caption: String,
                                               @ViewBuilder accessory: () -> Accessory) -> some View {
        HStack(spacing: 12) {
            PanelIconChip(symbol: symbol, tint: tint, size: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            accessory()
        }
    }

    private func browserRow(_ browser: SetupChecklistModel.Browser) -> some View {
        let actionTitle = SetupChecklistSupport.browserButtonTitle(isRunning: browser.isRunning, status: browser.status)
        return checklistRow(symbol: "safari.fill", tint: .blue, title: browser.name,
                            caption: "Reading tabs and the current page.") {
            HStack(spacing: 10) {
                StatusPill(status: browser.status)
                if let actionTitle {
                    Button { model.perform(browser) } label: {
                        Text(actionTitle).frame(minWidth: 92)
                    }
                    .controlSize(.small)
                } else {
                    Color.clear.frame(width: 112, height: 1)
                }
            }
        }
    }

    private var helperState: (SetupChecklistSupport.Status, String?) {
        switch power.access {
        case .ready: return (.granted, nil)
        case .setup: return (.notAsked, "Install…")
        case .approval: return (.unknowable("Waiting for approval"), "Approve…")
        case .update: return (.unknowable("Update available"), "Update…")
        }
    }

    private var helperRow: some View {
        let state = helperState
        return checklistRow(symbol: "lock.shield.fill", tint: .green, title: "Bento helper",
                            caption: "Charging, fans and hard locks.") {
            HStack(spacing: 10) {
                StatusPill(status: state.0, attention: state.1 != nil)
                if let title = state.1 {
                    Button { power.authorize() } label: { Text(title).frame(minWidth: 92) }
                        .controlSize(.small)
                } else {
                    Color.clear.frame(width: 112, height: 1)
                }
            }
        }
    }

    private var defaultBrowserButton: String? {
        SetupChecklistSupport.defaultBrowserButton(isDefault: isDefaultBrowser, routingAvailable: AppFeature.browserRouting.isAvailable)
    }

    private func makeDefaultBrowser() {
        guard AppFeature.browserRouting.isAvailable else {
            AppFeature.browserRouting.showInFeatures()
            return
        }
        Task { @MainActor in
            do {
                try await BrowserRoutingService.requestDefault()
                defaultBrowserFailed = false
            } catch {
                defaultBrowserFailed = true
            }
            isDefaultBrowser = BrowserRoutingService.isDefault
        }
    }

    private var defaultBrowserRow: some View {
        checklistRow(symbol: "link", tint: .teal, title: "Open links with Bento",
                     caption: defaultBrowserFailed
                        ? "macOS didn't change the default browser. Try again or pick Bento in System Settings › Desktop & Dock."
                        : "Routes each link to the right browser by your rules, with a picker on ⌥-click.") {
            HStack(spacing: 10) {
                StatusPill(status: defaultBrowserButton == nil ? .granted : .notAsked)
                if let defaultBrowserButton {
                    Button(action: makeDefaultBrowser) {
                        Text(defaultBrowserButton).frame(minWidth: 92)
                    }
                    .controlSize(.small)
                } else {
                    Color.clear.frame(width: 112, height: 1)
                }
            }
        }
    }

    private var menuBarTips: some View {
        VStack(alignment: .leading, spacing: 10) {
            tip("eye.slash", .blue, "Hide Apple's Wi-Fi, Bluetooth, Sound, Battery and Focus items in System Settings › Control Center. Bento's panel has a tab for each.")
            tip("hand.point.up.left", .purple, "Hold ⌘ and drag icons to rearrange them. Anything left of Bento's divider hides until you click the chevron.")
            tip("clock", .orange, "Using the Bento clock? Set Apple's clock to analog so there is only one.")
            HStack {
                Spacer()
                Button("Control Center Settings…") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.ControlCenter-Settings.extension") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .controlSize(.small)
                Button("Arrange Menu Bar…") {
                    SettingsRouter.shared.request(FeatureSettingsDestination(.menuBar))
                }
                .controlSize(.small)
            }
        }
        .padding(.vertical, 2)
    }

    private func tip(_ symbol: String, _ tint: Color, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            PanelIconChip(symbol: symbol, tint: tint, size: 22)
            Text(text)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func footnote(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// "Allowed" in green, "Not set up" in orange, unknowable states in grey.
private struct StatusPill: View {
    @Environment(\.colorScheme) private var colorScheme
    let status: SetupChecklistSupport.Status
    var attention = false

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .bold))
            Text(status.title)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 7)
        .padding(.vertical, 2.5)
        .background(Capsule().fill(color.opacity(0.12)))
        .fixedSize()
        .accessibilityElement(children: .combine)
    }

    private var symbol: String {
        switch status {
        case .granted: return "checkmark"
        case .notAsked: return "circle"
        case .denied: return "xmark"
        case .unknowable: return attention ? "exclamationmark" : "questionmark"
        }
    }

    private var color: Color {
        switch status {
        case .granted: return PanelMetricColor.green(for: colorScheme)
        case .notAsked: return PanelMetricColor.orange(for: colorScheme)
        case .denied: return PanelMetricColor.red(for: colorScheme)
        case .unknowable: return attention ? PanelMetricColor.orange(for: colorScheme) : .secondary
        }
    }
}
