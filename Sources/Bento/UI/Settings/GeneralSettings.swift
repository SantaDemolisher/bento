// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import ServiceManagement
import SwiftUI

/// The launch-at-login switch: what the system holds, and the change that is
/// still waiting for an answer.
final class LoginItemState: ObservableObject {
    typealias Registration = LaunchAtLoginSupport.Registration

    // Seeded from the stored choice so the switch does not flash off while
    // the status read is still on its way.
    @Published private(set) var registration: Registration =
        UserDefaults.standard.bool(forKey: DefaultsKey.launchAtLoginWanted) ? .enabled : .off
    @Published private(set) var error: String?
    @Published private(set) var isPending = false
    private var requestID = UUID()
    private let read: (@escaping (Registration) -> Void) -> Void
    private let write: (Bool, @escaping (Registration, Error?) -> Void) -> Void

    init(read: @escaping (@escaping (Registration) -> Void) -> Void = LaunchAtLogin.refresh,
         write: @escaping (Bool, @escaping (Registration, Error?) -> Void) -> Void = LaunchAtLogin.setEnabled) {
        self.read = read
        self.write = write
    }

    // Reads come with every visit and activation, so they update the switch
    // quietly; only a change makes it wait. A read that replaces a change's
    // answer runs after that change, so it frees the switch too.
    func refresh() {
        let id = UUID()
        requestID = id
        read { [weak self] in self?.answer(id, $0, error: nil) }
    }

    func setEnabled(_ enabled: Bool) {
        let id = UUID()
        requestID = id
        // Hold the switch where the user put it while the system answers,
        // instead of letting it spring back until the change lands.
        registration = enabled ? .enabled : .off
        error = nil
        isPending = true
        write(enabled) { [weak self] in self?.answer(id, $0, error: $1) }
    }

    private func answer(_ id: UUID, _ registration: Registration, error: Error?) {
        guard id == requestID else { return }
        self.registration = registration
        // Approval guidance follows current system status, including on a
        // fresh page, instead of retaining an error from a previous attempt.
        self.error = registration == .needsApproval ? nil : error?.localizedDescription
        isPending = false
    }
}

/// App-wide startup and appearance settings.
struct GeneralSettings: View {
    @ObservedObject private var appearance = AppAppearanceController.shared
    @ObservedObject private var hotkeys = HotkeyManager.shared
    @StateObject private var loginItem = LoginItemState()
    @AppStorage(DefaultsKey.hotkeyEnabled) private var hotkeyEnabled = true
    private let s = L10n.shared.s
    private let text = FeatureStrings.generalSettings(L10n.shared.language)
    private let appearanceText = FeatureStrings.appearance(L10n.shared.language)

    var body: some View {
        SettingsPageScroll {
            Text(s.tabGeneral).font(.title2.bold())
            basicsCard
            appearanceCard
            if AppFeature.keepAwake.isAvailable { shortcutCard }
            SettingsCard {
                let feedback = FeatureStrings.feedback(L10n.shared.language)
                SettingsRow(symbol: "bubble.left.and.text.bubble.right", title: feedback.sectionTitle,
                            caption: feedback.sectionCaption) {
                    Menu(feedback.openButton) { IssueFormMenuItems(strings: feedback) }.fixedSize()
                }
            }
        }
        .onAppear { loginItem.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: LaunchAtLoginSupport.settingsRefreshRequested)) { _ in
            loginItem.refresh()
        }
    }

    private var basicsCard: some View {
        SettingsCard {
            SettingsRow(symbol: "laptopcomputer", title: s.launchAtLogin, caption: text.launchAtLoginCaption) {
                HStack {
                    if loginItem.isPending { ProgressView().controlSize(.small) }
                    // Waiting on approval it is still registered, so it reads on and
                    // switching it off unregisters it, which also clears the note.
                    Toggle(s.launchAtLogin, isOn: Binding(get: { loginItem.registration != .off },
                                                          set: loginItem.setEnabled))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .disabled(loginItem.isPending)
                }
            }
            if loginItem.registration == .needsApproval {
                Caption(s.launchAtLoginNeedsApproval)
                Button(s.permissionOpenSettings) { SMAppService.openSystemSettingsLoginItems() }
            } else if let error = loginItem.error {
                Caption(error, .red)
            }
        }
    }

    private var appearanceCard: some View {
        SettingsCard(title: appearanceText.label) {
            HStack(spacing: 10) { ForEach(AppAppearance.allCases, content: appearanceChoice) }
            Caption(text.appearanceCaption)
            #if compiler(>=6.2)
            if #available(macOS 26.0, *) {
                let island = FeatureStrings.notch(L10n.shared.language).title
                Divider()
                SettingsRow(symbol: "sparkles", title: appearanceText.liquidGlass,
                            caption: text.liquidGlassCaption) { EmptyView() }
                VStack(alignment: .leading, spacing: 8) {
                    Toggle(text.liquidGlassOtherWindows, isOn: $appearance.liquidGlassEnabled)
                        .accessibilityLabel("\(appearanceText.liquidGlass), \(text.liquidGlassOtherWindows)")
                    Toggle(island, isOn: $appearance.notchLiquidGlassEnabled)
                        .accessibilityLabel("\(appearanceText.liquidGlass), \(island)")
                }
                .toggleStyle(TrailingSwitchToggleStyle())
                .underRowText()
            }
            #endif
        }
    }

    private var shortcutCard: some View {
        SettingsCard(title: s.globalHotkeySection) {
            SettingsSwitch(symbol: "keyboard", title: s.hotkeyToggle, caption: s.hotkeyCaption,
                           key: DefaultsKey.hotkeyEnabled, changed: { hotkeys.setEnabled(hotkeyEnabled) })
            ShortcutPreferenceRow(role: .keepAwake, isEnabled: hotkeyEnabled, onChange: hotkeys.syncWithPreferences)
                .underRowText()
            if hotkeyEnabled, hotkeys.registrationFailed { ShortcutUnavailable().underRowText() }
        }
    }

    /// Three little desktops with a window on each: the same picture System
    /// Settings uses, so the choice needs no reading.
    private func appearanceChoice(_ option: AppAppearance) -> some View {
        let selected = appearance.appearance == option
        let title = option.title(appearanceText)
        let card = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let frame = RoundedRectangle(cornerRadius: 9, style: .continuous)
        return Button { appearance.appearance = option } label: {
            VStack(spacing: 8) {
                ZStack {
                    DesktopThumbnail(dark: option == .dark)
                    if option == .system { DesktopThumbnail(dark: true).mask(DiagonalHalf()) }
                }
                .frame(height: 66)
                .clipShape(frame)
                .overlay {
                    frame.strokeBorder(selected ? Color.accentColor : .primary.opacity(0.12),
                                       lineWidth: selected ? 2 : 1)
                }
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(selected ? Color.accentColor : .primary)
            }
            .frame(maxWidth: .infinity)
            .padding(8)
            .background(selected ? Color.accentColor.opacity(0.08) : .clear, in: card)
            .contentShape(card)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A desktop gradient with a sidebar window on it, painted in the
/// appearance it stands for; the colors are the subject, so they stay fixed.
private struct DesktopThumbnail: View {
    let dark: Bool

    var body: some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: dark
                               ? [Color(red: 0.20, green: 0.22, blue: 0.34), Color(red: 0.07, green: 0.07, blue: 0.13)]
                               : [Color(red: 0.80, green: 0.88, blue: 1.00), Color(red: 0.58, green: 0.72, blue: 0.95)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            VStack(spacing: 0) {
                HStack(spacing: 3) {
                    Circle().fill(Color(red: 1.00, green: 0.37, blue: 0.34))
                    Circle().fill(Color(red: 1.00, green: 0.74, blue: 0.18))
                    Circle().fill(Color(red: 0.16, green: 0.78, blue: 0.25))
                    Spacer(minLength: 0)
                }
                .frame(height: 5)
                .padding(.horizontal, 6)
                .frame(height: 12)
                .background(Color(white: dark ? 0.22 : 0.93))
                HStack(spacing: 0) {
                    bars([18, 22, 14], spacing: 4)
                        .padding(6)
                        .frame(width: 34, alignment: .topLeading)
                        .background(Color(white: dark ? 0.16 : 0.90))
                    bars([46, 34, 40], spacing: 5)
                        .padding(8)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
            .background(Color(white: dark ? 0.19 : 0.99))
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            .padding(.top, 12)
            .padding(.leading, 14)
        }
    }

    private func bars(_ widths: [CGFloat], spacing: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: spacing) {
            ForEach(widths, id: \.self) { width in
                Capsule().fill(Color(white: dark ? 0.40 : 0.76)).frame(width: width, height: 3)
            }
        }
    }
}

/// The lower-right half of a rectangle, cut corner to corner.
private struct DiagonalHalf: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.addLines([CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.maxY),
                           CGPoint(x: rect.minX, y: rect.maxY)])
            path.closeSubpath()
        }
    }
}

/// The idle menu bar glyph, tinted white for dark surfaces.
struct MenuBarGlyph: View {
    /// Observed so the previews follow a newly chosen symbol right away.
    @AppStorage(DefaultsKey.menuBarIconSymbol) private var symbolName = ""

    var body: some View {
        MenuBarGlyph.image(symbolName: Defaults.sanitizedMenuBarIconSymbol(symbolName)).foregroundStyle(.white)
    }

    static func image(symbolName: String) -> some View {
        (BlackHoleGlyph.mark(symbolName: symbolName).map { Image(nsImage: $0).renderingMode(.template) }
            ?? Image(systemName: "circle.fill"))
            .resizable()
            .aspectRatio(contentMode: .fit)
    }
}
