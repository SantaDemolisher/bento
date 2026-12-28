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
    struct Browser: Identifiable, Equatable {
        let id: String
        let name: String
        var status: SetupChecklistSupport.Status
        var isRunning: Bool
    }

    @Published private(set) var essentials: [SetupStep] = []
    @Published private(set) var connections: [SetupStep] = []
    @Published private(set) var personal: [SetupStep] = []
    @Published private(set) var audio: [SetupStep] = []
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
        let contacts = CNContactStore.authorizationStatus(for: .contacts)
        essentials = [
            step("accessibility", "Accessibility", symbol: "accessibility", tint: .blue,
                 "Window snapping, the launcher's menu search, mouse buttons, text selection actions.",
                 AXIsProcessTrusted() ? .granted : .notAsked,
                 ask: permissions.requestAccessibility, open: permissions.openAccessibilitySettings),
            step("inputMonitoring", "Input Monitoring", symbol: "keyboard", tint: .purple,
                 "Global shortcuts that watch keys, the auto clicker and mouse hold routines.",
                 CGPreflightListenEventAccess() ? .granted : .notAsked,
                 ask: { if !CGRequestListenEventAccess() { Self.openPrivacy("Privacy_ListenEvent") } },
                 open: { Self.openPrivacy("Privacy_ListenEvent") }),
            step("screenRecording", "Screen Recording", symbol: "rectangle.dashed.badge.record", tint: .red,
                 "Screenshots, screen text capture (OCR), window previews and the recorder.",
                 CGPreflightScreenCaptureAccess() ? .granted : .notAsked,
                 ask: permissions.requestScreenRecording, open: permissions.openScreenRecordingSettings),
        ]
        connections = [
            step("location", "Location", symbol: "location.fill", tint: .blue,
                 "Wi-Fi network names in the Wi-Fi tab and local weather in Today.",
                 // 4 is `authorizedWhenInUse`, which macOS returns without naming it.
                 location.authorizationStatus.rawValue == 4 ? .granted
                     : Self.status(location.authorizationStatus, granted: [.authorizedAlways],
                                   denied: [.denied, .restricted]),
                 ask: { [weak self] in self?.location.requestWhenInUseAuthorization() },
                 open: { Self.openPrivacy("Privacy_LocationServices") }),
            step("bluetooth", "Bluetooth", symbol: "dot.radiowaves.left.and.right", tint: .indigo,
                 "Paired devices, their batteries and one-click connect in the Bluetooth tab.",
                 Self.status(CBManager.authorization, granted: [.allowedAlways], denied: [.denied, .restricted]),
                 ask: { [weak self] in
                     self?.bluetoothAsker = CBCentralManager(delegate: nil, queue: nil,
                                                             options: [CBCentralManagerOptionShowPowerAlertKey: false])
                 }, open: { Self.openPrivacy("Privacy_Bluetooth") }),
            step("localNetwork", "Local Network", symbol: "network", tint: .cyan,
                 "Finding and controlling your Hue bridge. macOS asks the first time Bento looks.",
                 .unknowable("Asked on first use"), open: { Self.openPrivacy("Privacy_LocalNetwork") }),
        ]
        personal = [
            step("calendar", "Calendar", symbol: "calendar", tint: .red,
                 "Your agenda in Today and Focus, join-meeting buttons and quick event creation.",
                 Self.status(EKEventStore.authorizationStatus(for: .event), granted: [.fullAccess],
                             denied: [.denied, .restricted, .writeOnly]),
                 ask: permissions.requestCalendar, open: permissions.openCalendarSettings),
            step("contacts", "Contacts", symbol: "person.crop.circle", tint: .brown,
                 "Searching people from the launcher.",
                 // 4 is `limited`, which macOS returns without naming it.
                 contacts.rawValue == 4 ? .granted
                     : Self.status(contacts, granted: [.authorized], denied: [.denied, .restricted]),
                 ask: { [weak self] in
                     CNContactStore().requestAccess(for: .contacts) { _, _ in DispatchQueue.main.async { self?.refresh() } }
                 }, open: { Self.openPrivacy("Privacy_Contacts") }),
            step("fullDiskAccess", "Full Disk Access", symbol: "externaldrive.fill", tint: PanelPalette.slate,
                 "Browser history and bookmarks in the launcher, the cleaner and the uninstaller.",
                 permissions.fullDiskAccess ? .granted
                     : permissions.checkedFullDiskAccess ? .notAsked : .unknowable("Checking…"),
                 open: { permissions.requestFullDiskAccess() }),
        ]
        audio = [
            step("microphone", "Microphone", symbol: "mic.fill", tint: .orange,
                 "The input level meter, mic mute and recording your voice with the screen.",
                 Self.status(AVCaptureDevice.authorizationStatus(for: .audio), granted: [.authorized],
                             denied: [.denied, .restricted]),
                 ask: { [weak self] in permissions.requestMicrophone { _ in self?.refresh() } },
                 open: permissions.openMicrophoneSettings),
            step("systemAudio", "System Audio Recording", symbol: "waveform", tint: .pink,
                 "Per-app volume, the equalizer and the island's live music bars.",
                 .unknowable("Asked on first use"), open: permissions.openAudioCaptureSettings),
        ]
        refreshBrowsers()
    }

    var steps: [SetupStep] { essentials + connections + personal + audio }

    private static func status<Raw: Equatable>(_ value: Raw, granted: [Raw],
                                               denied: [Raw]) -> SetupChecklistSupport.Status {
        granted.contains(value) ? .granted : denied.contains(value) ? .denied : .notAsked
    }

    /// `ask` brings up macOS's own prompt while it still can; after that, and
    /// for what never prompts, the button opens the list in System Settings.
    private func step(_ id: String, _ title: String, symbol: String, tint: Color, _ detail: String,
                      _ status: SetupChecklistSupport.Status, ask: (() -> Void)? = nil,
                      open: @escaping () -> Void) -> SetupStep {
        let action = SetupChecklistSupport.action(for: status, canAsk: ask != nil)
        return SetupStep(id: id, title: title, detail: detail, symbol: symbol, tint: tint, status: status,
                         button: SetupChecklistSupport.buttonTitle(for: action)) { [weak self] in
            if action == .ask { ask?() } else { open() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self?.refresh() }
        }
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
    let status: SetupChecklistSupport.Status
    let button: String?
    let perform: () -> Void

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
                    Caption("Each button opens the right place in System Settings or asks macOS directly. Turn Bento on there and come back: the step ticks itself.")
                }
            }
            Section {
                rows(model.essentials)
            } header: {
                Text("Essentials")
            } footer: {
                Caption("Most of Bento works with these three. Each opens its list in System Settings; turn Bento on there.")
            }
            Section("Connections") { rows(model.connections) }
            Section("Calendar, contacts and files") { rows(model.personal) }
            Section("Sound") { rows(model.audio) }
            if !model.browsers.isEmpty {
                Section {
                    ForEach(model.browsers) { row(browserStep($0), "Reading tabs and the current page.") }
                } header: {
                    Text("Browsers")
                } footer: {
                    Caption("Open tabs and the current page for the launcher, Focus blocking and the browser picker. macOS can only ask while the browser is open.")
                }
            }
            Section {
                row(helperStep, "Charging, fans and hard locks.", attention: helperStep.button != nil)
            } header: {
                Text("Privileged helper")
            } footer: {
                Caption("One helper runs charge limits, fan curves and hard Focus locks. Installing it asks for your administrator password once.")
            }
            Section("Links") {
                row(defaultBrowserStep, defaultBrowserFailed
                    ? "macOS didn't change the default browser. Try again or pick Bento in System Settings › Desktop & Dock."
                    : "Routes each link to the right browser by your rules, with a picker on ⌥-click.")
            }
            Section {
                Self.menuBarTips(visible: settingsWindow.isVisible)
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
        var steps = model.steps
        steps.insert(helperStep, at: min(3, steps.count))
        steps += model.browsers.filter(\.isRunning).map { browserStep($0) }
        steps.append(defaultBrowserStep)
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
                    Caption("New permissions show up here when a feature needs one.")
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
                Caption("macOS ties these permissions to how the app is signed. If Bento already looks switched on in System Settings, turn it off and on again (or remove it with − and add it back). The helper also needs Bento turned on in Login Items & Extensions.")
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
                Caption(step.isDone ? "Done" : step.detail)
            }
            Spacer(minLength: 10)
            if step.isDone {
                StatusPill(status: .granted)
            } else if let title = step.button {
                Button(action: step.perform) { Text(title).frame(minWidth: 104) }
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

    // MARK: Rows

    private func rows(_ steps: [SetupStep]) -> some View {
        ForEach(steps) { row($0, $0.detail) }
    }

    /// A list row with the area's tinted chip instead of a plain glyph.
    private func row(_ step: SetupStep, _ caption: String, attention: Bool = false) -> some View {
        HStack(spacing: 12) {
            PanelIconChip(symbol: step.symbol, tint: step.tint, size: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(step.title)
                Caption(caption)
            }
            Spacer(minLength: 12)
            HStack(spacing: 10) {
                StatusPill(status: step.status, attention: attention)
                if let title = step.button {
                    Button(action: step.perform) { Text(title).frame(minWidth: 92) }.controlSize(.small)
                } else {
                    Color.clear.frame(width: 112, height: 1)
                }
            }
        }
    }

    private func browserStep(_ browser: SetupChecklistModel.Browser) -> SetupStep {
        SetupStep(id: "browser." + browser.id, title: browser.name,
                  detail: "Reading its tabs and the current page for the launcher and Focus.",
                  symbol: "safari.fill", tint: .blue, status: browser.status,
                  button: SetupChecklistSupport.browserButtonTitle(isRunning: browser.isRunning,
                                                                   status: browser.status)) {
            model.perform(browser)
        }
    }

    private var helperStep: SetupStep {
        let (status, button): (SetupChecklistSupport.Status, String?) = switch power.access {
        case .ready: (.granted, nil)
        case .setup: (.notAsked, "Install…")
        case .approval: (.unknowable("Waiting for approval"), "Approve…")
        case .update: (.unknowable("Update available"), "Update…")
        }
        return SetupStep(id: "helper", title: "Bento helper",
                         detail: power.access == .approval
                             ? "Turn Bento on in System Settings › General › Login Items & Extensions, under Allow in the Background."
                             : "Charge limits, fan curves and hard Focus locks. Asks for your password once.",
                         symbol: "lock.shield.fill", tint: .green, status: status, button: button) { power.authorize() }
    }

    private var defaultBrowserStep: SetupStep {
        let button = SetupChecklistSupport.defaultBrowserButton(isDefault: isDefaultBrowser,
                                                                routingAvailable: AppFeature.browserRouting.isAvailable)
        return SetupStep(id: "defaultBrowser", title: "Open links with Bento",
                         detail: "Each link goes to the right browser by your rules.", symbol: "link", tint: .teal,
                         status: button == nil ? .granted : .notAsked, button: button, perform: makeDefaultBrowser)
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

    static func menuBarTips(visible: Bool = true, fixture: DuplicateMenuBarReview? = nil,
                            fallback: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            DuplicateMenuBarReviewCard(visible: visible, fixture: fixture, fallbackFixture: fallback)
            tip("hand.point.up.left", .purple, "Hold ⌘ and drag icons to rearrange them.")
            tip("clock", .orange, "Using the Bento clock? Set Apple's clock to analog so there is only one.")
            HStack {
                Spacer()
                Button("Arrange Menu Bar…") {
                    let route = SetupChecklistSupport.arrangeMenuBarRoute(
                        managerAvailable: AppFeature.menuBarManager.isAvailable)
                    SettingsRouter.shared.request(route.destination, targetFeature: route.targetFeature)
                }
                .controlSize(.small)
            }
        }
        .padding(.vertical, 2)
    }

    private static func tip(_ symbol: String, _ tint: Color, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            PanelIconChip(symbol: symbol, tint: tint, size: 22)
            Text(text)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// "Allowed" in green, "Not set up" in orange, unknowable states in grey.
struct StatusPill: View {
    @Environment(\.colorScheme) private var colorScheme
    let status: SetupChecklistSupport.Status
    var attention = false
    var label: String?

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .bold))
            Text(label ?? status.title)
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
