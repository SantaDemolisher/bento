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

    var allStatuses: [SetupChecklistSupport.Status] {
        (essentials + connections + personal + audio).map(\.status) + browsers.map(\.status)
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
                 status: permissions.accessibility ? .granted : .notAsked, canAsk: true),
            Item(id: "inputMonitoring", title: "Input Monitoring",
                 detail: "Global shortcuts that watch keys, the auto clicker and mouse hold routines.",
                 symbol: "keyboard", tint: .gray,
                 status: CGPreflightListenEventAccess() ? .granted : .notAsked, canAsk: true),
            Item(id: "screenRecording", title: "Screen Recording",
                 detail: "Screenshots, screen text capture (OCR), window previews and the recorder.",
                 symbol: "rectangle.dashed.badge.record", tint: .red,
                 status: permissions.screenRecording ? .granted : .notAsked, canAsk: true),
        ]
        let locationStatus: SetupChecklistSupport.Status
        switch location.authorizationStatus {
        case .authorizedAlways, .authorized: locationStatus = .granted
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
                 symbol: "dot.radiowaves.left.and.right", tint: .blue, status: bluetoothStatus,
                 canAsk: CBManager.authorization == .notDetermined),
            Item(id: "localNetwork", title: "Local Network",
                 detail: "Finding and controlling your Hue bridge. macOS asks the first time Bento looks.",
                 symbol: "network", tint: .indigo, status: .unknowable("Asked on first use"), canAsk: false),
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
                 symbol: "externaldrive.fill", tint: .gray,
                 status: permissions.fullDiskAccess ? .granted : .notAsked, canAsk: false),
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
        let ids = browsers.map { ($0.id, $0.isRunning) }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let results = ids.map { id, isRunning in
                (id, isRunning ? Self.automationStatus(id, ask: false) : .unknowable("Open it to check"))
            }
            DispatchQueue.main.async {
                guard let self else { return }
                for (id, status) in results {
                    if let index = self.browsers.firstIndex(where: { $0.id == id }),
                       self.browsers[index].status != status {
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
        guard browser.isRunning, browser.status == .notAsked else {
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

struct SetupChecklistSettings: View {
    @StateObject private var model = SetupChecklistModel()
    @ObservedObject private var power = PowerControlService.shared
    @State private var isDefaultBrowser = BrowserRoutingService.isDefault
    @State private var defaultBrowserFailed = false

    var body: some View {
        Form {
            Section {
                header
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
        .onAppear { model.start() }
        .onDisappear { model.stop() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refresh()
            power.refresh()
            isDefaultBrowser = BrowserRoutingService.isDefault
        }
    }

    // MARK: Header

    private var header: some View {
        let progress = SetupChecklistSupport.progress(model.allStatuses)
        return HStack(spacing: 16) {
            ZStack {
                Circle().stroke(Color.primary.opacity(0.1), lineWidth: 6)
                Circle()
                    .trim(from: 0, to: progress.total == 0 ? 0 : CGFloat(progress.done) / CGFloat(progress.total))
                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 38, height: 38)
            }
            .frame(width: 58, height: 58)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("Set Up Bento")
                    .font(.title2.bold())
                Text("Allow what you use. Nothing here asks macOS for anything until you click its button.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(SetupChecklistSupport.summary(model.allStatuses))
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(progress.done == progress.total ? Color.green : Color.accentColor)
                    .monospacedDigit()
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
    }

    // MARK: Rows

    private func rows(_ items: [SetupChecklistModel.Item]) -> some View {
        ForEach(items) { item in
            SettingsRow(symbol: item.symbol, title: item.title, caption: item.detail) {
                HStack(spacing: 10) {
                    StatusPill(status: item.status)
                    if let title = SetupChecklistSupport.buttonTitle(
                        for: SetupChecklistSupport.action(for: item.status, canAsk: item.canAsk)) {
                        Button(title) { model.perform(item) }
                            .controlSize(.small)
                            .frame(minWidth: 104, alignment: .trailing)
                    } else {
                        Color.clear.frame(width: 104, height: 1)
                    }
                }
            }
        }
    }

    private func browserRow(_ browser: SetupChecklistModel.Browser) -> some View {
        let canAsk = browser.isRunning && browser.status == .notAsked
        return SettingsRow(symbol: "safari", title: browser.name,
                           caption: "Reading tabs and the current page.") {
            HStack(spacing: 10) {
                StatusPill(status: browser.status)
                if browser.status != .granted {
                    Button(canAsk ? "Allow…" : "Open Settings…") { model.perform(browser) }
                        .controlSize(.small)
                        .frame(minWidth: 104, alignment: .trailing)
                } else {
                    Color.clear.frame(width: 104, height: 1)
                }
            }
        }
    }

    private var helperRow: some View {
        let state: (SetupChecklistSupport.Status, String?) = {
            switch power.access {
            case .ready: return (.granted, nil)
            case .setup: return (.notAsked, "Install…")
            case .approval: return (.unknowable("Waiting for approval"), "Approve…")
            case .update: return (.unknowable("Update available"), "Update…")
            }
        }()
        return SettingsRow(symbol: "lock.shield", title: "Bento helper",
                           caption: "Charging, fans and hard locks.") {
            HStack(spacing: 10) {
                StatusPill(status: state.0, attention: state.1 != nil)
                if let title = state.1 {
                    Button(title) { power.authorize() }
                        .controlSize(.small)
                        .frame(minWidth: 104, alignment: .trailing)
                } else {
                    Color.clear.frame(width: 104, height: 1)
                }
            }
        }
    }

    private var defaultBrowserRow: some View {
        SettingsRow(symbol: "link", title: "Open links with Bento",
                    caption: defaultBrowserFailed
                        ? "macOS didn't change the default browser. Try again or pick Bento in System Settings › Desktop & Dock."
                        : "Routes each link to the right browser by your rules, with a picker on ⌥-click.") {
            HStack(spacing: 10) {
                StatusPill(status: isDefaultBrowser ? .granted : .notAsked)
                if !isDefaultBrowser {
                    Button(AppFeature.browserRouting.isAvailable ? "Make Default…" : "Set Up…") {
                        guard AppFeature.browserRouting.isAvailable else {
                            SettingsRouter.shared.request(FeatureSettingsDestination(.browserRouting))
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
                    .controlSize(.small)
                    .frame(minWidth: 104, alignment: .trailing)
                } else {
                    Color.clear.frame(width: 104, height: 1)
                }
            }
        }
    }

    private var menuBarTips: some View {
        VStack(alignment: .leading, spacing: 10) {
            tip("eye.slash", "Hide Apple's Wi-Fi, Bluetooth, Sound, Battery and Focus items in System Settings › Control Center. Bento's panel has a tab for each.")
            tip("hand.point.up.left", "Hold ⌘ and drag icons to rearrange them. Anything left of Bento's divider hides until you click the chevron.")
            tip("clock", "Using the Bento clock? Set Apple's clock to analog so there is only one.")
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

    private func tip(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 18)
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
