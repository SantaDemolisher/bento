// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

/// First-run experience, also reachable later through Settings › About.
/// The person chooses what they want first; only then does the app explain and
/// request the permissions that choice actually needs.
enum OnboardingMode {
    case full, firstRun

    func title(_ strings: Strings) -> String {
        strings.obStepWelcomeTitle
    }
}

enum OnboardingStep {
    case welcome, purpose, permissions, done
}

struct OnboardingView: View {
    var mode: OnboardingMode = .full
    var onFinish: () -> Void

    @ObservedObject private var l10n = L10n.shared
    /// Persisted so the flow resumes where it stopped — macOS relaunches the
    /// app when Screen Recording is granted mid-onboarding.
    @AppStorage(DefaultsKey.onboardingStep) private var index = 0
    @State private var selectedFeatures: Set<AppFeature>
    // Bento: onboarding — what Continue already applied, so going back and
    // forth, or replaying the tour from Settings, only changes what the
    // person changes here.
    @State private var appliedPoints: Set<OnboardingStartingPoint>
    @State private var launcherShortcut: OnboardingLauncherShortcut
    @State private var appliedLauncherShortcut: OnboardingLauncherShortcut
    private let customShortcutLabel: String
    private var previewStep: OnboardingStep?
    private var previewShowsExactList = false
    private var previewLauncherShortcut: String?
    private var reviewFixture: DuplicateMenuBarReview?
    private var height: CGFloat = 600

    /// The same rule as the hub's gate: installed, or this Mac can run it.
    static let isInstallable: (AppFeature) -> Bool = { $0.isAvailable || $0.isHardwareSupported }

    init(mode: OnboardingMode = .full, onFinish: @escaping () -> Void) {
        self.mode = mode
        self.onFinish = onFinish
        let defaults = UserDefaults.standard
        // Startup has already installed the first-run selection and any features
        // declared in the settings file. Show the selection Continue will save;
        // opened again later, it shows what is installed now.
        let features = Set(AppFeature.allCases.filter(\.isAvailable))
        _selectedFeatures = State(initialValue: features)
        _appliedPoints = State(initialValue: OnboardingStartingPoint.alreadyApplied(
            hasOnboarded: defaults.bool(forKey: DefaultsKey.hasOnboarded),
            onboardingStep: defaults.integer(forKey: DefaultsKey.onboardingStep),
            installed: features,
            isInstallable: Self.isInstallable))
        let shortcut = OnboardingLauncherShortcut.initial(
            savedStorageValue: defaults.string(forKey: DefaultsKey.commandBarShortcut),
            takenOver: SystemShortcutTakeover.isTakenOver(DefaultsKey.commandBarShortcut))
        _launcherShortcut = State(initialValue: shortcut)
        _appliedLauncherShortcut = State(initialValue: shortcut)
        customShortcutLabel = GlobalShortcut.saved(for: DefaultsKey.commandBarShortcut,
                                                   fallback: .commandBarDefault).displayString
    }

    private var setupPermissions: [AppPermission] {
        let permissions = Set(selectedFeatures.flatMap(\.onboardingPermissions))
        return [.accessibility, .screenRecording].filter { permissions.contains($0) }
    }
    private var steps: [OnboardingStep] {
        [.welcome, .purpose, .permissions, .done]
    }
    private var currentIndex: Int {
        previewStep.flatMap { steps.firstIndex(of: $0) } ?? index
    }
    private var current: OnboardingStep { steps[min(max(0, currentIndex), steps.count - 1)] }

    var body: some View {
        VStack(spacing: 0) {
            // Scrollable so a step taller than the window (the menu bar
            // metrics list outgrew it, issue #176) can never push the
            // navigation bar out of the fixed frame — without a scroll, the
            // footer was clipped away and the flow looked stuck.
            ScrollView {
                content
                    .frame(maxWidth: .infinity, alignment: .top)
            }

            Divider()
            navigationBar
        }
        .frame(width: 540, height: height)
        .onAppear {
            guard previewStep == nil else { return }
            if !steps.indices.contains(index) { index = 0 }
            // Onboarding narrates the permission trip itself; the floating
            // guide card would just double the voice.
            PermissionGuideOverlay.suppressed = true
        }
        .onDisappear {
            guard previewStep == nil else { return }
            PermissionGuideOverlay.suppressed = false
        }
    }

    @ViewBuilder
    private var content: some View {
        switch current {
        case .welcome: WelcomeStep()
        case .purpose: PurposeStep(selectedFeatures: $selectedFeatures,
                                   launcherShortcut: $launcherShortcut,
                                   offersKeepShortcut: appliedLauncherShortcut == .current,
                                   customShortcutLabel: customShortcutLabel,
                                   showsExactList: previewShowsExactList)
        case .permissions: SelectedPermissionsStep(features: selectedFeatures,
                                                   permissions: setupPermissions)
        case .done:
            // The startup mode is distinct from the tour replayed from About.
            DoneStep(previewLauncherShortcut: previewLauncherShortcut,
                     showsReview: DuplicateMenuBarReview.showInOnboarding(
                        firstRunMode: mode == .firstRun,
                        hasOnboarded: UserDefaults.standard.bool(forKey: DefaultsKey.hasOnboarded),
                        eligible: mode == .firstRun ? DuplicateMenuBarReview.Icon.eligibleIcons() : []),
                     reviewFixture: reviewFixture)
        }
    }

    private var navigationBar: some View {
        HStack {
            Button(l10n.s.obBack) {
                withAnimation(.easeInOut(duration: 0.2)) { index = max(0, index - 1) }
            }
            .disabled(currentIndex == 0)

            Spacer()

            HStack(spacing: 6) {
                ForEach(steps.indices, id: \.self) { i in
                    Capsule()
                        .fill(i == currentIndex ? Color.accentColor : Color.primary.opacity(0.15))
                        .frame(width: i == currentIndex ? 18 : 7, height: 7)
                        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: currentIndex)
                }
            }

            Spacer()

            Button(primaryButtonTitle) {
                if index >= steps.count - 1 {
                    index = 0
                    onFinish()
                } else {
                    if current == .purpose { applyPurpose() }
                    withAnimation(.easeInOut(duration: 0.2)) { index += 1 }
                }
            }
            .keyboardShortcut(.defaultAction)
            .controlSize(.large)
            .buttonStyle(.borderedProminent)
        }
        .padding(16)
    }

    /// Bento: onboarding — saves the purpose step. Availability goes through
    /// the hub's own gate; enable keys and the launcher shortcut are written
    /// only for what was picked or changed in this pass.
    private func applyPurpose() {
        if selectedFeatures.contains(.commandBar),
           let change = OnboardingLauncherShortcut.change(from: appliedLauncherShortcut,
                                                          to: launcherShortcut) {
            // The recorder's order: the key, then the opt-in, then the sync
            // that registers it (replaceAvailable runs the binding).
            UserDefaults.standard.set(change.storageValue, forKey: DefaultsKey.commandBarShortcut)
            SystemShortcutTakeover.setTakeOver(DefaultsKey.commandBarShortcut,
                                               change.takesOverSystemShortcut)
            appliedLauncherShortcut = launcherShortcut
        }
        let picked = OnboardingStartingPoint.selected(in: selectedFeatures,
                                                      isInstallable: Self.isInstallable)
        FeatureRuntime.shared.replaceAvailable(
            with: selectedFeatures,
            enabling: OnboardingStartingPoint.enableKeys(picked: picked, alreadyApplied: appliedPoints))
        appliedPoints = picked
    }

    private var primaryButtonTitle: String {
        if currentIndex >= steps.count - 1 { return l10n.s.obStart }
        return l10n.s.obContinue
    }
}

#if BENTO_DEVELOPMENT
extension OnboardingView {
    /// Bento: onboarding — a still of one step for the offscreen renderer.
    /// Reads and writes nothing; Continue and Back do nothing useful here.
    init(previewStep: OnboardingStep,
         features: Set<AppFeature> = OnboardingStartingPoint.defaultFeatures,
         shortcut: OnboardingLauncherShortcut = .optionSpace,
         showsExactList: Bool = false,
         height: CGFloat = 600,
         reviewFixture: DuplicateMenuBarReview? = nil) {
        self.reviewFixture = reviewFixture
        self.onFinish = {}
        _selectedFeatures = State(initialValue: features)
        _appliedPoints = State(initialValue: [])
        _launcherShortcut = State(initialValue: shortcut)
        _appliedLauncherShortcut = State(initialValue: .optionSpace)
        customShortcutLabel = GlobalShortcut.commandBarDefault.displayString
        self.previewStep = previewStep
        self.previewShowsExactList = showsExactList
        self.previewLauncherShortcut = shortcut.shortcut?.displayString
        self.height = height
    }
}
#endif

// MARK: - Step 1: welcome & language

private struct WelcomeStep: View {
    @ObservedObject private var l10n = L10n.shared
    private var text: OnboardingStrings { FeatureStrings.onboarding(l10n.language) }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Theme.spaceGradient
                VStack(spacing: 10) {
                    BrandMark(width: 130)
                    Text(AppInfo.name)
                        .font(.system(size: 26, weight: .bold))
                        .foregroundStyle(.white)
                    Text(text.welcomeBody)
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.85))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 40)
                }
                .padding(.top, 12)
            }
            .frame(height: 220)

            VStack(alignment: .leading, spacing: 16) {
                Picker(l10n.s.obLanguageLabel, selection: $l10n.language) {
                    ForEach(AppLanguage.allCases) { language in
                        Text(language.displayName).tag(language)
                    }
                }
                // A menu (not segmented): with nine languages a segmented control
                // would overflow, and several names are in their own script.
                .pickerStyle(.menu)

                // Bento: onboarding — what Bento is for.
                featureRow(icon: "command",
                           title: text.welcomeLauncherTitle,
                           text: text.welcomeLauncherBody)
                featureRow(icon: "menubar.rectangle",
                           title: text.welcomePanelTitle,
                           text: text.welcomePanelBody)
                featureRow(icon: "checklist",
                           title: text.welcomeChoiceTitle,
                           text: text.welcomeChoiceBody)
            }
            .padding(24)
        }
    }

    private func featureRow(icon: String, title: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            // Bento: final — each feature wears its own colour.
            PanelIconChip(symbol: icon, tint: PanelPalette.tint(forSymbol: icon), size: 30, filled: true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                Text(text)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Purpose step

/// Bento: onboarding — starting points first, as cards that combine freely;
/// the opt-in extras that rely on other software or downloads next, each
/// explaining itself once picked; the exact list last, for fine control.
/// Cards and rows edit one selection, so they always agree.
private struct PurposeStep: View {
    @ObservedObject private var l10n = L10n.shared
    @Binding var selectedFeatures: Set<AppFeature>
    @Binding var launcherShortcut: OnboardingLauncherShortcut
    let offersKeepShortcut: Bool
    let customShortcutLabel: String
    @State private var showsExactList: Bool

    init(selectedFeatures: Binding<Set<AppFeature>>,
         launcherShortcut: Binding<OnboardingLauncherShortcut>,
         offersKeepShortcut: Bool, customShortcutLabel: String, showsExactList: Bool) {
        _selectedFeatures = selectedFeatures
        _launcherShortcut = launcherShortcut
        self.offersKeepShortcut = offersKeepShortcut
        self.customShortcutLabel = customShortcutLabel
        _showsExactList = State(initialValue: showsExactList)
    }

    private var hub: FeatureHubStrings { FeatureStrings.hub(l10n.language) }
    private var text: OnboardingStrings { FeatureStrings.onboarding(l10n.language) }
    private static let gridRows: [[OnboardingStartingPoint]] = [
        [.menuBar, .batteryFans], [.aiUsage, .homeFocus], [.windows, .filesLinks],
    ]

    var body: some View {
        VStack(spacing: 18) {
            StepHeader(icon: "sparkles.rectangle.stack",
                       title: text.purposeTitle,
                       subtitle: text.purposeBody)

            VStack(spacing: 10) {
                launcherCard
                // Eager on purpose, like the list below: a lazy grid in this
                // scroll view re-estimates heights while scrolling.
                Grid(horizontalSpacing: 10, verticalSpacing: 10) {
                    ForEach(Self.gridRows, id: \.self) { row in
                        GridRow {
                            ForEach(row) { point in
                                pointCard(point)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 28)

            extras
                .padding(.horizontal, 28)

            // Eager, like the Features hub (#2311, #2642): a lazy stack nested
            // here re-estimated the cards below the fold on every scroll step
            // and re-anchored the viewport until the app hung.
            VStack(alignment: .leading, spacing: 14) {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { showsExactList.toggle() }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.secondary)
                            .rotationEffect(.degrees(showsExactList ? 90 : 0))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(text.exactTitle)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.primary)
                            Text(text.exactCaption)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(String(format: hub.activeCountFormat,
                                    selectedFeatures.count, FeatureRuntime.shared.installableCount))
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if showsExactList {
                    ForEach(FeatureGroup.allCases, id: \.self) { group in
                        VStack(alignment: .leading, spacing: 7) {
                            Text(groupTitle(group))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            ForEach(AppFeature.features(in: group), id: \.self) { feature in
                                featureCard(feature)
                            }
                        }
                    }
                }
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.primary.opacity(0.04))
            )
            .padding(.horizontal, 28)

            Text(text.changeLater)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 36)
                .padding(.bottom, 14)

            Spacer()
        }
    }

    // MARK: Starting points

    private func isChosen(_ point: OnboardingStartingPoint) -> Bool {
        OnboardingStartingPoint.selected(in: selectedFeatures,
                                         isInstallable: OnboardingView.isInstallable).contains(point)
    }

    private func toggle(_ point: OnboardingStartingPoint) {
        withAnimation(.easeOut(duration: 0.15)) {
            selectedFeatures = isChosen(point)
                ? OnboardingStartingPoint.removing(point, from: selectedFeatures,
                                                   isInstallable: OnboardingView.isInstallable)
                : OnboardingStartingPoint.adding(point, to: selectedFeatures,
                                                 isInstallable: OnboardingView.isInstallable)
        }
    }

    private static func tint(_ point: OnboardingStartingPoint) -> Color {
        switch point {
        case .launcher: return .indigo
        case .menuBar: return .blue
        case .batteryFans: return .green
        case .aiUsage: return PanelPalette.coral
        case .homeFocus: return PanelPalette.amber
        case .windows: return .teal
        case .filesLinks: return .orange
        }
    }

    private var launcherCard: some View {
        let point = OnboardingStartingPoint.launcher
        let chosen = isChosen(point)
        let card = text.card(point)
        return VStack(alignment: .leading, spacing: 0) {
            Button { toggle(point) } label: {
                HStack(alignment: .center, spacing: 12) {
                    PanelIconChip(symbol: point.symbolName, tint: Self.tint(point), size: 36, filled: chosen)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(card.title)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(.primary)
                        Text(card.detail)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    checkmark(chosen)
                }
                .padding(12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(card.title). \(card.detail)")
            .accessibilityAddTraits(chosen ? .isSelected : [])

            if chosen {
                Divider().padding(.horizontal, 12)
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        Text(text.launcherShortcutLabel)
                            .font(.system(size: 12, weight: .medium))
                        Picker(text.launcherShortcutLabel, selection: $launcherShortcut) {
                            Text(text.optionSpace).tag(OnboardingLauncherShortcut.optionSpace)
                            Text(text.commandSpace).tag(OnboardingLauncherShortcut.commandSpace)
                            if offersKeepShortcut {
                                Text(String(format: text.keepShortcutFormat, customShortcutLabel))
                                    .tag(OnboardingLauncherShortcut.current)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                        Spacer(minLength: 0)
                    }
                    Text(launcherShortcut == .commandSpace ? text.commandSpaceNote : text.optionSpaceNote)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Label(text.launcherAINote, systemImage: "lock.laptopcomputer")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 12)
                .padding(.top, 10)
                .padding(.bottom, 12)
                .transition(.opacity)
            }
        }
        .background(cardBackground(chosen))
    }

    private func pointCard(_ point: OnboardingStartingPoint) -> some View {
        let chosen = isChosen(point)
        let card = text.card(point)
        let unavailable = point.installableFeatures(OnboardingView.isInstallable).isEmpty
        return Button { toggle(point) } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top) {
                    PanelIconChip(symbol: point.symbolName, tint: Self.tint(point), size: 30, filled: chosen)
                    Spacer()
                    checkmark(chosen)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(card.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text(card.detail)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if unavailable {
                    Text(text.unavailableOnThisMac)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                } else if point.needsHelperApproval {
                    Label(text.helperNote, systemImage: "lock.shield")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(cardBackground(chosen))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(unavailable)
        .opacity(unavailable ? 0.45 : 1)
        .accessibilityLabel("\(card.title). \(card.detail)")
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private func checkmark(_ chosen: Bool) -> some View {
        Image(systemName: chosen ? "checkmark.circle.fill" : "circle")
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(chosen ? Color.accentColor : Color.secondary.opacity(0.4))
            .accessibilityHidden(true)
    }

    private func cardBackground(_ chosen: Bool) -> some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(chosen ? Color.accentColor.opacity(0.10) : Color.primary.opacity(0.045))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(chosen ? Color.accentColor.opacity(0.5) : Color.primary.opacity(0.06),
                                  lineWidth: 1)
            }
    }

    // MARK: Opt-in extras

    private var extras: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(text.extrasTitle.uppercased())
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.secondary)
                    .tracking(1)
                Text(text.extrasCaption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.leading, 2)
            ForEach(OnboardingOptIn.allCases) { optIn in
                optInRow(optIn)
            }
        }
    }

    private func optInRow(_ optIn: OnboardingOptIn) -> some View {
        let feature = optIn.feature
        let chosen = selectedFeatures.contains(feature)
        let card = text.card(optIn)
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeOut(duration: 0.15)) { toggleFeature(feature) }
            } label: {
                HStack(spacing: 10) {
                    PanelIconChip(symbol: feature.symbolName,
                                  tint: optIn == .recall ? .purple : .pink, size: 30, filled: chosen)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(card.title)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.primary)
                        Text(card.detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    checkmark(chosen)
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 9)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(card.title). \(card.detail)")
            .accessibilityAddTraits(chosen ? .isSelected : [])
            if chosen {
                optInNote(optIn)
                    .padding(.horizontal, 11)
                    .padding(.bottom, 11)
                    .transition(.opacity)
            }
        }
        .background(cardBackground(chosen))
    }

    private func optInNote(_ optIn: OnboardingOptIn) -> some View {
        Label {
            Text(text.note(optIn))
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "info.circle.fill")
                .foregroundStyle(Color.accentColor)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
    }

    // MARK: Exact list

    private func toggleFeature(_ feature: AppFeature) {
        if selectedFeatures.contains(feature) {
            selectedFeatures.remove(feature)
            if feature == .notch {
                selectedFeatures.subtract(AppFeature.dynamicIslandExtensions)
            }
        } else {
            selectedFeatures.formUnion(feature.initialInstallGroup)
        }
    }

    private func featureCard(_ feature: AppFeature) -> some View {
        let selected = selectedFeatures.contains(feature)
        // The picker writes availability through the same runtime gate as the
        // hub, so a feature this Mac cannot run would silently stay off after
        // being ticked here. It is shown and refused instead, exactly as the
        // hub row does it.
        let blocked = feature.installBlockedReason
        let card = Button {
            toggleFeature(feature)
        } label: {
            HStack(spacing: 10) {
                PanelIconChip(symbol: feature.symbolName, tint: PanelPalette.tint(forSymbol: feature.symbolName),
                              size: 32, filled: selected)
                VStack(alignment: .leading, spacing: 2) {
                    Text(feature.hubTitle(l10n.s, hub: hub))
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text(feature.hubDescription(hub))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary.opacity(0.45))
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(selected ? Color.accentColor.opacity(0.09) : Color.primary.opacity(0.035))
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(blocked != nil)
        .opacity(blocked == nil ? 1 : 0.4)
        .saturation(blocked == nil ? 1 : 0)
        .accessibilityLabel("\(feature.hubTitle(l10n.s, hub: hub)). \(feature.hubDescription(hub))"
                            + (blocked.map { ". \($0)" } ?? ""))
        .accessibilityAddTraits(selected ? .isSelected : [])
        // .help() never fires on a disabled control, so the tooltip sits on a
        // wrapper outside it, the same way the Features hub row does it.
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 0) { card }.help(blocked ?? "")
            // Picked from the list, an opt-in explains itself here too.
            if selected, let optIn = OnboardingOptIn.optIn(for: feature) {
                optInNote(optIn)
            }
        }
    }

    private func groupTitle(_ group: FeatureGroup) -> String {
        switch group {
        case .windowsDock: return hub.groupWindowsDock
        case .mouseKeyboard: return hub.groupMouseKeyboard
        case .clipboardFiles: return hub.groupClipboardFiles
        case .sound: return hub.groupSound
        case .energyDisplay: return hub.groupEnergyDisplay
        case .tools: return hub.groupTools
        case .dynamicIsland: return FeatureStrings.notch(l10n.language).title
        case .monitor: return hub.groupMonitor
        }
    }
}

private struct SelectedPermissionsStep: View {
    @ObservedObject private var l10n = L10n.shared
    @State private var showingOtherPermissions = false
    let features: Set<AppFeature>
    let permissions: [AppPermission]

    private var hub: FeatureHubStrings { FeatureStrings.hub(l10n.language) }
    private var otherPermissions: [AppPermission] {
        AppPermission.allCases.filter { !permissions.contains($0) }
    }

    var body: some View {
        VStack(spacing: 18) {
            StepHeader(icon: "key.horizontal.fill",
                       title: hub.tabPermissions,
                       subtitle: hub.permissionsIntro)

            VStack(alignment: .leading, spacing: 12) {
                Text(hub.onboardingSelectedPermissionsTitle)
                    .font(.headline)

                if permissions.isEmpty {
                    Label(hub.onboardingNoSelectedPermissions,
                          systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.secondary)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(permissions.enumerated()), id: \.offset) { index, permission in
                            if index > 0 { Divider().padding(.vertical, 12) }
                            VStack(alignment: .leading, spacing: 8) {
                                PermissionRow(kind: permission == .accessibility
                                              ? .accessibility : .screenRecording)
                                Text(permission.explainer(hub))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Text(String(format: hub.usedByFormat,
                                            featureNames(for: permission)))
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                    }
                }
            }
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.primary.opacity(0.05))
            )
            .padding(.horizontal, 28)

            DisclosureGroup(isExpanded: $showingOtherPermissions) {
                VStack(alignment: .leading, spacing: 14) {
                    PermissionsPortalSections(hub: hub,
                                              visiblePermissions: otherPermissions)
                }
                .padding(.top, 12)
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(hub.onboardingOtherPermissionsTitle)
                        .font(.headline)
                    Text(hub.onboardingOtherPermissionsCaption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.primary.opacity(0.05))
            )
            .padding(.horizontal, 28)

            // Bento: onboarding — the checklist takes over from here.
            VStack(spacing: 6) {
                Text(FeatureStrings.onboarding(l10n.language).permissionsLater)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(l10n.s.permissionRestartNote)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 36)
            .padding(.bottom, 14)

            Spacer()
        }
    }

    private func featureNames(for permission: AppPermission) -> String {
        features
            .filter { $0.onboardingPermissions.contains(permission) }
            .map { $0.hubTitle(l10n.s, hub: hub) }
            // Localized: a plain sort orders by Unicode scalar, which throws
            // every accented name past Z. On the first screen someone sees,
            // in a language with accents, that reads as a list in no order.
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            .joined(separator: ", ")
    }
}

// MARK: - Done

private struct DoneStep: View {
    @ObservedObject private var l10n = L10n.shared
    private var text: OnboardingStrings { FeatureStrings.onboarding(l10n.language) }
    var previewLauncherShortcut: String?
    var showsReview: Bool
    var reviewFixture: DuplicateMenuBarReview?

    /// Bento: onboarding — the one shortcut worth learning now, when the
    /// launcher was picked.
    private var launcherShortcut: String? {
        if let previewLauncherShortcut { return previewLauncherShortcut }
        guard AppFeature.commandBar.isAvailable,
              UserDefaults.standard.bool(forKey: DefaultsKey.commandBarShortcutEnabled) else { return nil }
        return GlobalShortcut.saved(for: DefaultsKey.commandBarShortcut,
                                    fallback: .commandBarDefault).displayString
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Theme.spaceGradient
                VStack(spacing: 14) {
                    BrandMark(width: 150)
                    Text(text.doneTitle)
                        .font(.system(size: 26, weight: .bold))
                        .foregroundStyle(.white)
                    Text(text.doneBody)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.white.opacity(0.85))
                }
            }
            .frame(height: showsReview || reviewFixture != nil ? 192 : 300)

            VStack(spacing: 14) {
                if let launcherShortcut {
                    HStack(spacing: 10) {
                        PanelIconChip(symbol: "command", tint: .indigo, size: 30, filled: true)
                        Text(String(format: text.doneLauncherFormat, launcherShortcut))
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color.primary.opacity(0.05))
                    )
                }
                VStack(spacing: 8) {
                    Image(systemName: "menubar.arrow.up.rectangle")
                        .font(.system(size: 24))
                        .foregroundStyle(.secondary)
                    Text(text.doneHint)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 60)
                }
                if showsReview || reviewFixture != nil {
                    DuplicateMenuBarReviewCard(compact: true, fixture: reviewFixture)
                        .padding(.horizontal, 24)
                }
            }
            .padding(.top, showsReview || reviewFixture != nil ? 14 : 30)

            Spacer(minLength: 10)
        }
    }
}

// MARK: - Shared header

private struct StepHeader: View {
    let icon: String
    let title: String
    let subtitle: String

    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Theme.spaceGradient)
                    .frame(width: 56, height: 56)
                Image(systemName: icon)
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(.white)
            }
            Text(title)
                .font(.system(size: 19, weight: .bold))
            Text(subtitle)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 48)
        }
        .padding(.top, 30)
    }
}
