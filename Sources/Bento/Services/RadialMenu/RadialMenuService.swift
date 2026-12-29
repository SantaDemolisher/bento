// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import Carbon.HIToolbox
import SwiftUI

/// The radial menu: a wheel of user-configured actions summoned by a global
/// shortcut. At rest it holds only the hotkeys and a pre-warmed hidden panel;
/// event monitors live only while a wheel is on screen.
final class RadialMenuService: ObservableObject {
    static let shared = RadialMenuService()

    /// Wheels from root to the currently shown submenu; the last entry is on
    /// screen. Empty means no session.
    @Published private(set) var stack: [[RadialMenuItem]] = []
    /// The profile active in the current session.
    @Published private(set) var activeProfile: RadialMenuProfile?
    /// Names of the submenus that were descended into, for the hub's back hint.
    @Published private(set) var trail: [String] = []
    @Published private(set) var highlightedIndex: Int?
    @Published private(set) var nowPlayingState = RadialNowPlayingState.nothingPlaying
    /// True while a hold-capable session still owns its shortcut or mouse
    /// button; release behavior is determined by `sessionActivationMode`.
    @Published private(set) var holdPhase = false
    /// True when macOS refused a shortcut (taken by another app).
    @Published private(set) var registrationFailed = false
    /// True while the app can actually watch for the chosen mouse button.
    @Published private(set) var isWatchingMouseButton = false
    /// The last extra mouse button seen while the settings screen asks.
    @Published private(set) var lastMouseButtonSeen: Int?
    /// Set only while the settings screen is on screen.
    private var isReportingMouseButtons = false

    func setReportingMouseButtons(_ reporting: Bool) {
        isReportingMouseButtons = reporting
        if !reporting, lastMouseButtonSeen != nil { lastMouseButtonSeen = nil }
        // Rebuild a tap the system disabled, which would look like a dead button.
        if reporting { syncMouseTap() }
    }

    /// Drives the wheel's grow-in and shrink-away animations.
    @Published private(set) var visible = false

    private var hotkeys: [UUID: QuickToolHotkey] = [:]
    private var scopedShortcutObserver: NSObjectProtocol?
    private var consumedExtraButtons = Set<Int64>()
    private var runningActions: [UUID: Task<Void, Never>] = [:]
    private var panel: NSPanel?
    private var wheelCenter: CGPoint = .zero
    private var openPointerLocation: CGPoint = .zero
    private var pointerActivated = false
    private var sessionShortcut: GlobalShortcut?
    private var sessionActivationMode = RadialMenuActivationMode.pressOrHold
    private var sessionUsesSuperKey = false
    private var sessionID = 0
    /// The mouse button that summoned this session while it is still down.
    private var holdButton: Int64?
    private var mouseTap: CFMachPort?
    private var mouseTapSource: CFRunLoopSource?
    private var eventMonitors: [Any] = []
    private var activationObserver: NSObjectProtocol?
    private var promptedForAccessibility = false
    private let dismissal = PanelDismissal()

    private init() {
        // A switched-away session's filter tap stalls the account on screen
        // (#1075), so hand it back on resign. The open wheel goes too: only
        // this tap sees a held summoner released.
        SessionActivity.shared.onChange { [weak self] active in
            if !active {
                self?.endSession()
                self?.cancelActions()
            }
            self?.syncMouseTap()
        }
    }

    var sessionActive: Bool { !stack.isEmpty && !dismissal.isActive }

    private var currentItems: [RadialMenuItem] { stack.last ?? [] }

    // MARK: - Lifecycle

    func syncWithPreferences() {
        // The trackpad tap is recognized by the middle click's contact reader.
        defer { MiddleClickService.shared.syncWithPreferences() }
        let defaults = UserDefaults.standard
        let enabled = AppFeature.radialMenu.isAvailable
            && defaults.bool(forKey: DefaultsKey.radialMenuEnabled)
        guard enabled else {
            suspend()
            registrationFailed = false
            return
        }

        let profiles = RadialMenuSupport.decodeProfiles(
            defaults.data(forKey: DefaultsKey.radialMenuProfiles),
            defaults: defaults
        )

        for hotkey in hotkeys.values { hotkey.unregister() }
        hotkeys.removeAll()
        syncHotkeys(profiles: profiles)
        syncScopedShortcutObserver(profiles: profiles)
        syncMouseTap(profiles: profiles)
        // Pay the first render now so the wheel appears instantly.
        ensurePanel().contentView?.layoutSubtreeIfNeeded()
    }

    private func syncScopedShortcutObserver(profiles: [RadialMenuProfile]) {
        let workspace = NSWorkspace.shared.notificationCenter
        guard profiles.contains(where: { $0.applicationID != nil && !$0.shortcut.isEmpty }) else {
            if let scopedShortcutObserver { workspace.removeObserver(scopedShortcutObserver) }
            scopedShortcutObserver = nil
            return
        }
        if scopedShortcutObserver == nil {
            scopedShortcutObserver = workspace.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
            ) { [weak self] _ in
                guard !ShortcutCapture.isCapturing else { return }
                self?.syncHotkeys(profiles: RadialMenuSupport.decodeProfiles(
                    UserDefaults.standard.data(forKey: DefaultsKey.radialMenuProfiles)))
            }
        }
    }

    private func syncHotkeys(profiles: [RadialMenuProfile]) {
        let activeApp = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let pairs = profiles.compactMap { profile in
            GlobalShortcut(storageValue: profile.shortcut).map { ($0, profile) }
        }
        let groups = Dictionary(grouping: pairs, by: { $0.0 })
        let wanted = Set(groups.values.compactMap {
            RadialMenuSupport.matchingProfile(in: $0.map { $0.1 }, activeApp: activeApp)?.id
        })
        for id in Array(hotkeys.keys) where !wanted.contains(id) {
            hotkeys.removeValue(forKey: id)?.unregister()
        }

        var anyFailed = false
        for (index, profile) in profiles.enumerated() where wanted.contains(profile.id) {
            guard let shortcut = GlobalShortcut(storageValue: profile.shortcut) else { continue }
            let hotkey = hotkeys[profile.id] ?? QuickToolHotkey(id: 1700 + UInt32(index))
            hotkey.onPress = { [weak self] in self?.hotkeyPressed(for: profile) }
            let registered = hotkey.sync(
                enabled: true, shortcut: shortcut,
                storageKey: "\(DefaultsKey.radialMenuProfiles).\(profile.id.uuidString)")
            if !registered { anyFailed = true }
            hotkeys[profile.id] = hotkey
        }
        registrationFailed = anyFailed
    }

    func suspend() {
        if let scopedShortcutObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(scopedShortcutObserver)
            self.scopedShortcutObserver = nil
        }
        cancelActions()
        for hotkey in hotkeys.values { hotkey.unregister() }
        hotkeys.removeAll()
        tearDownMouseTap()
        endSession()
        panel = nil
    }

    // MARK: - Mouse button trigger (a tap, so the click never reaches the app)

    /// Whether the button tap has a job. The settings capture row wants it
    /// even with the feature off, to tell an unseen button from an unset one.
    private func mouseTapWanted(profiles: [RadialMenuProfile]?) -> Bool {
        let defaults = UserDefaults.standard
        // Without profiles in hand, the cheap read avoids decoding icons.
        let hasAnyButton = profiles.map { list in
            list.contains { RadialMenuMouseTrigger.sanitized($0.mouseButton).buttonNumber != nil }
        } ?? !RadialMenuSupport.claimedMouseButtons(
            defaults.data(forKey: DefaultsKey.radialMenuProfiles),
            defaults: defaults
        ).isEmpty
        let enabled = AppFeature.radialMenu.isAvailable
            && defaults.bool(forKey: DefaultsKey.radialMenuEnabled)
        return (hasAnyButton && enabled) || isReportingMouseButtons
    }

    private func syncMouseTap(profiles: [RadialMenuProfile]? = nil) {
        // Asked live: a stale polled grant would reinstall a tap the re-arm stopped.
        guard SessionActivitySupport.tapShouldRun(
            featureWanted: mouseTapWanted(profiles: profiles),
            accessibilityGranted: AXIsProcessTrusted(),
            sessionIsActive: SessionActivity.shared.isActive
        ) else {
            tearDownMouseTap()
            return
        }
        // A tap the system disabled never revives on its own.
        if let mouseTap, !CGEvent.tapIsEnabled(tap: mouseTap) {
            tearDownMouseTap()
        }
        guard mouseTap == nil else { return }
        let mask = (CGEventMask(1) << CGEventType.otherMouseDown.rawValue)
            | (CGEventMask(1) << CGEventType.otherMouseUp.rawValue)
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, userInfo in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                let service = Unmanaged<RadialMenuService>.fromOpaque(userInfo).takeUnretainedValue()
                return service.handleMouseTap(type: type, event: event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return }
        mouseTap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        mouseTapSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        if !isWatchingMouseButton { isWatchingMouseButton = true }
    }

    private func tearDownMouseTap() {
        if let mouseTap {
            CGEvent.tapEnable(tap: mouseTap, enable: false)
            CFMachPortInvalidate(mouseTap)
        }
        if let mouseTapSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), mouseTapSource, .commonModes)
        }
        mouseTap = nil
        mouseTapSource = nil
        consumedExtraButtons.removeAll()
        if isWatchingMouseButton { isWatchingMouseButton = false }
    }

    private func handleMouseTap(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            // Re-arm only for the session on screen (#1075) and with a live
            // Accessibility grant, since this tap swallows clicks.
            if SessionActivitySupport.tapShouldRun(
                featureWanted: mouseTapWanted(profiles: nil),
                accessibilityGranted: AXIsProcessTrusted(),
                sessionIsActive: SessionActivity.shared.isActive
            ), let mouseTap {
                CGEvent.tapEnable(tap: mouseTap, enable: true)
            } else {
                // Invalidating the port from its own callback stack is unsafe;
                // finish this callback fail-open, then release the tap.
                DispatchQueue.main.async { [weak self] in self?.syncMouseTap() }
            }
            return Unmanaged.passUnretained(event)
        }
        let pressed = Int(event.getIntegerValueField(.mouseEventButtonNumber))
        // The mouse button shortcuts capture row owns every press while it listens.
        if MouseButtonShortcutService.isCaptureActive {
            return Unmanaged.passUnretained(event)
        }
        if isReportingMouseButtons, type == .otherMouseDown {
            lastMouseButtonSeen = pressed
        }
        let defaults = UserDefaults.standard
        let button = Int64(pressed)
        if type == .otherMouseUp {
            guard consumedExtraButtons.remove(button) != nil else { return Unmanaged.passUnretained(event) }
            if holdPhase, holdButton == button { endHoldPhase() }
            return nil
        }
        guard AppFeature.radialMenu.isAvailable, defaults.bool(forKey: DefaultsKey.radialMenuEnabled)
        else { return Unmanaged.passUnretained(event) }
        let data = defaults.data(forKey: DefaultsKey.radialMenuProfiles)
        let activeApp = { NSWorkspace.shared.frontmostApplication?.bundleIdentifier }
        guard RadialMenuSupport.claimedMouseButtons(data, defaults: defaults, activeApp: activeApp).contains(button)
        else { return Unmanaged.passUnretained(event) }
        // Claimed: both halves of the click are swallowed from here on.
        consumedExtraButtons.insert(button)
        if type == .otherMouseDown {
            if !sessionActive {
                let matches = RadialMenuSupport.decodeProfiles(data, defaults: defaults).filter {
                    RadialMenuMouseTrigger.sanitized($0.mouseButton).buttonNumber == button
                }
                if let profile = RadialMenuSupport.matchingProfile(in: matches, activeApp: activeApp()) {
                    openOrRun(profile, hold: false, heldButton: button)
                }
            } else if !holdPhase {
                endSession()
            }
        }
        return nil
    }

    // MARK: - Session

    private func hotkeyPressed(for profile: RadialMenuProfile) {
        guard !ShortcutCapture.isCapturing,
              profile.applicationID == nil
                || profile.applicationID == NSWorkspace.shared.frontmostApplication?.bundleIdentifier else { return }
        // Carbon hot keys never autorepeat, so a press mid-session means close.
        if sessionActive {
            if activeProfile?.id == profile.id {
                endSession()
                return
            }
            endSession()
        }
        openOrRun(profile, hold: true)
    }

    /// A four-finger tap or swipe uses the matching wheel for the active app.
    func toggleFromTrackpad(swipe: RadialTrackpadSwipe? = nil) {
        let defaults = UserDefaults.standard
        guard AppFeature.radialMenu.isAvailable, defaults.bool(forKey: DefaultsKey.radialMenuEnabled)
        else { return }
        let profiles = RadialMenuSupport.decodeProfiles(
            defaults.data(forKey: DefaultsKey.radialMenuProfiles), defaults: defaults)
        let candidates = profiles.filter { profile in
            if let swipe { return profile.swipe == swipe }
            return profile.trackpadTap
        }
        guard let profile = RadialMenuSupport.matchingProfile(
            in: candidates, activeApp: NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        ) else { return }
        if sessionActive {
            let sameWheel = activeProfile?.id == profile.id
            endSession()
            if sameWheel { return }
        }
        openOrRun(profile, hold: false)
    }

    private func openOrRun(_ profile: RadialMenuProfile, hold: Bool, heldButton: Int64? = nil) {
        switch profile.triggerBehavior {
        case .openMenu:
            beginSession(for: profile, hold: hold, heldButton: heldButton)
        case .firstAction:
            if let item = availableItems(profile.items).first(where: { $0.kind != .submenu }) {
                runActions([item], profileID: profile.id)
            } else {
                NSSound.beep()
            }
        case .sequence:
            let actions = availableItems(profile.items, includeDelays: true).filter { $0.kind != .submenu }
            guard actions.contains(where: { $0.kind != .delay }) else { NSSound.beep(); return }
            runActions(actions, profileID: profile.id)
        }
    }

    func triggerProfile(_ id: UUID) {
        let defaults = UserDefaults.standard
        guard AppFeature.radialMenu.isAvailable, defaults.bool(forKey: DefaultsKey.radialMenuEnabled),
              let profile = RadialMenuSupport.decodeProfiles(defaults.data(forKey: DefaultsKey.radialMenuProfiles),
                                                            defaults: defaults).first(where: { $0.id == id })
        else { return }
        if sessionActive { endSession() }
        openOrRun(profile, hold: false)
    }

    /// The Settings page's try-it button: a sticky session with the saved
    /// placement, exactly like a quick press of the shortcut.
    func presentPreview(for profile: RadialMenuProfile? = nil) {
        endSession()
        let defaults = UserDefaults.standard
        let profiles = RadialMenuSupport.decodeProfiles(
            defaults.data(forKey: DefaultsKey.radialMenuProfiles),
            defaults: defaults
        )
        let targetProfile = profile ?? profiles.first ?? RadialMenuProfilePreset.general.createProfile()
        beginSession(for: targetProfile, hold: false)
    }

    private func beginSession(for profile: RadialMenuProfile, hold: Bool, heldButton: Int64? = nil) {
        let defaults = UserDefaults.standard
        let items = availableItems(profile.items)
        guard !items.isEmpty else {
            NSSound.beep()
            return
        }
        dismissal.cancel { forgetSession() }
        visible = false
        activeProfile = profile
        if RadialMenuSupport.containsNowPlaying(items) {
            let nowPlaying = RadialNowPlayingService.shared
            nowPlaying.dismissDetails()
            nowPlaying.refresh { [weak self] state in self?.nowPlayingState = state }
        } else {
            nowPlayingState = .nothingPlaying
        }

        let shortcut = GlobalShortcut(storageValue: profile.shortcut) ?? .radialMenuDefault
        let activationMode = RadialMenuActivationMode.sanitized(
            defaults.string(forKey: DefaultsKey.radialMenuActivationMode))
        let startsHeld = activationMode.startsHeld(
            requestedHold: hold,
            hasHeldButton: heldButton != nil,
            shortcutHasModifiers: !shortcut.modifiers.isEmpty)
        // Only held sessions keep their summoner.
        sessionActivationMode = activationMode
        sessionShortcut = startsHeld && heldButton == nil ? shortcut : nil
        sessionUsesSuperKey = startsHeld && heldButton == nil
            && SuperKeyService.isEngaged && SuperKeyService.shared.isHeld
        holdButton = startsHeld ? heldButton : nil
        holdPhase = startsHeld
        sessionID &+= 1
        let activeSessionID = sessionID
        if sessionUsesSuperKey {
            SuperKeyService.shared.onHoldEnded = { [weak self] released in
                guard let self,
                      self.sessionUsesSuperKey,
                      self.sessionID == activeSessionID else { return }
                self.sessionShortcut = nil
                DispatchQueue.main.async {
                    guard self.sessionUsesSuperKey,
                          self.sessionID == activeSessionID else { return }
                    if released {
                        self.endHoldPhase()
                    } else {
                        self.endSession()
                    }
                }
            }
        }
        stack = [items]
        trail = []
        highlightedIndex = nil
        pointerActivated = false
        openPointerLocation = NSEvent.mouseLocation

        let atPointer = defaults.bool(forKey: DefaultsKey.radialMenuAtPointer)
        let visibleFrame = NSScreen.pointerVisibleFrame
        let wanted = atPointer ? NSEvent.mouseLocation
                               : CGPoint(x: visibleFrame.midX, y: visibleFrame.midY)
        wheelCenter = clampedCenter(wanted, in: visibleFrame)

        let panel = ensurePanel()
        let half = RadialMenuLayout.panelSize / 2
        panel.setFrame(NSRect(x: wheelCenter.x - half, y: wheelCenter.y - half,
                              width: RadialMenuLayout.panelSize, height: RadialMenuLayout.panelSize),
                       display: false)
        WheelMotion.present(panel)
        installMonitors(for: panel)
        refreshHighlight()
        // Next turn, so the wheel was drawn small once and can grow.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.sessionActive, self.sessionID == activeSessionID else { return }
            self.visible = true
        }
    }

    private func endSession() {
        if dismissal.isActive { return }
        removeMonitors()
        stopTrackingSuperKeyHold()
        guard let panel, panel.isVisible, !stack.isEmpty else {
            forgetSession()
            return
        }
        // The wheel keeps its slices while it shrinks.
        visible = false
        dismissal.begin(panel) { [weak self] in self?.forgetSession() }
    }

    /// Everything a session leaves behind, dropped once the wheel is gone.
    private func forgetSession() {
        visible = false
        panel?.orderOut(nil)
        stack = []
        activeProfile = nil
        trail = []
        highlightedIndex = nil
        holdPhase = false
        holdButton = nil
        sessionShortcut = nil
        sessionActivationMode = .pressOrHold
        // A try-it session can run with the feature off; free the panel.
        if !AppFeature.radialMenu.isAvailable
            || !UserDefaults.standard.bool(forKey: DefaultsKey.radialMenuEnabled) {
            panel = nil
        }
    }

    /// Only what can run today: uninstalled tools leave no dead slice.
    private func availableItems(_ items: [RadialMenuItem], includeDelays: Bool = false) -> [RadialMenuItem] {
        items.compactMap { item in
            var item = item
            if item.kind == .delay, !includeDelays { return nil }
            if let tool = item.tool, !tool.isRunnable() { return nil }
            if item.kind == .quickToggle,
               !(item.quickToggle?.feature ?? .quickToggles).isAvailable { return nil }
            if item.kind == .windowLayout, !AppFeature.windowLayout.isAvailable { return nil }
            if item.kind == .submenu {
                item.children = availableItems(item.children)
                if item.children.isEmpty { return nil }
            }
            return item
        }
    }

    private func clampedCenter(_ wanted: CGPoint, in frame: NSRect) -> CGPoint {
        let half = RadialMenuLayout.panelSize / 2
        guard frame.width > RadialMenuLayout.panelSize,
              frame.height > RadialMenuLayout.panelSize else { return wanted }
        return CGPoint(x: min(max(wanted.x, frame.minX + half), frame.maxX - half),
                       y: min(max(wanted.y, frame.minY + half), frame.maxY - half))
    }

    // MARK: - Selection

    private func refreshHighlight() {
        let pointer = NSEvent.mouseLocation
        if !pointerActivated {
            let dx = pointer.x - openPointerLocation.x
            let dy = pointer.y - openPointerLocation.y
            // A tremor must not erase a highlight the arrow keys picked.
            guard (dx * dx + dy * dy).squareRoot() >= RadialMenuLayout.moveActivationDistance else {
                return
            }
            pointerActivated = true
        }
        let index = RadialMenuGeometry.highlightedIndex(dx: pointer.x - wheelCenter.x,
                                                        dyUp: pointer.y - wheelCenter.y,
                                                        deadZoneRadius: RadialMenuLayout.deadZoneRadius,
                                                        itemCount: currentItems.count)
        if index != highlightedIndex { highlightedIndex = index }
    }

    /// A click past the edge dismisses, the hub steps back, a highlighted
    /// slice runs.
    func activatePointer() {
        guard sessionActive else { return }
        let pointer = NSEvent.mouseLocation
        let dx = pointer.x - wheelCenter.x
        let dyUp = pointer.y - wheelCenter.y
        let distance = (dx * dx + dyUp * dyUp).squareRoot()
        if distance > RadialMenuLayout.wheelDiameter / 2 {
            endSession()
        } else if distance < RadialMenuLayout.deadZoneRadius {
            stepBack()
        } else if let index = highlightedIndex {
            select(index)
        }
    }

    func select(_ index: Int) {
        guard sessionActive, currentItems.indices.contains(index) else { return }
        let item = currentItems[index]
        if item.kind == .submenu {
            stack.append(item.children)
            trail.append(item.name)
            highlightedIndex = nil
            // Submenus are sticky; re-arming the pointer keeps a double-click
            // from running the child in the parent slice's direction.
            enterStickyPhase()
            pointerActivated = false
            openPointerLocation = NSEvent.mouseLocation
            return
        }
        endSession()
        runActions([item])
    }

    /// Esc or a click on the hub: leave the submenu, then the wheel.
    func stepBack() {
        guard sessionActive else { return }
        if stack.count > 1 {
            stack.removeLast()
            trail.removeLast()
            highlightedIndex = nil
            refreshHighlight()
        } else {
            endSession()
        }
    }

    private func rotateHighlight(by delta: Int) {
        let count = currentItems.count
        guard count > 0 else { return }
        let current = highlightedIndex ?? (delta > 0 ? -1 : 0)
        highlightedIndex = ((current + delta) % count + count) % count
    }

    // MARK: - Monitors (session-scoped, removed the moment the wheel closes)

    private func installMonitors(for panel: NSPanel) {
        removeMonitors()

        if let monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self, weak panel] event in
            guard let self, let panel, event.window === panel else { return event }
            return self.handleKeyDown(event) ? nil : event
        }) { eventMonitors.append(monitor) }

        if let monitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged, handler: { [weak self] event in
            self?.handleFlagsChanged(event.modifierFlags)
            return event
        }) { eventMonitors.append(monitor) }

        if let monitor = NSEvent.addLocalMonitorForEvents(matching: RadialMenuSupport.sessionMoveMask,
                                                          handler: { [weak self] event in
            self?.pointerMoved()
            return event
        }) { eventMonitors.append(monitor) }
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: RadialMenuSupport.sessionMoveMask,
                                                           handler: { [weak self] _ in
            self?.pointerMoved()
        }) { eventMonitors.append(monitor) }

        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: clicks, handler: { [weak self, weak panel] event in
            guard let self, let panel, panel.isVisible else { return event }
            if event.window !== panel, !Self.pointerInside(panel) {
                self.endSession()
            }
            return event
        }) { eventMonitors.append(monitor) }
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: clicks, handler: { [weak self, weak panel] event in
            guard let self, let panel, panel.isVisible else { return }
            if event.windowNumber != panel.windowNumber, !Self.pointerInside(panel) {
                self.endSession()
            }
        }) { eventMonitors.append(monitor) }

        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let self,
                  let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.bundleIdentifier != Bundle.main.bundleIdentifier
            else { return }
            self.endSession()
        }
    }

    private func removeMonitors() {
        eventMonitors.forEach { NSEvent.removeMonitor($0) }
        eventMonitors = []
        if let activationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(activationObserver)
            self.activationObserver = nil
        }
    }

    private static func pointerInside(_ panel: NSPanel) -> Bool {
        panel.frame.insetBy(dx: -2, dy: -2).contains(NSEvent.mouseLocation)
    }

    private func pointerMoved() {
        guard sessionActive else { return }
        // Catches a chord release that landed before the flags monitor did.
        if holdPhase, holdButton == nil { handleFlagsChanged(NSEvent.modifierFlags) }
        refreshHighlight()
    }

    private func handleFlagsChanged(_ flags: NSEvent.ModifierFlags) {
        guard sessionActive, holdPhase, let shortcut = sessionShortcut else { return }
        guard !RadialMenuSupport.shortcutIsStillHeld(
            modifiersHeld: shortcut.requiredModifiersHeld(in: flags),
            superKeyHeld: sessionUsesSuperKey && SuperKeyService.isEngaged
                && SuperKeyService.shared.isHeld
        ) else { return }
        endHoldPhase()
    }

    /// Resolves the release with the mode captured when the session opened.
    private func endHoldPhase() {
        guard sessionActive, holdPhase else { return }
        switch sessionActivationMode.releaseAction(hasSelection: highlightedIndex != nil) {
        case .stayOpen:
            enterStickyPhase()
        case .dismiss:
            endSession()
        case .select:
            guard let index = highlightedIndex else { return }
            select(index)
        }
    }

    private func enterStickyPhase() {
        holdPhase = false
        holdButton = nil
        stopTrackingSuperKeyHold()
    }

    private func stopTrackingSuperKeyHold() {
        guard sessionUsesSuperKey else { return }
        sessionUsesSuperKey = false
        SuperKeyService.shared.onHoldEnded = nil
    }

    private func handleKeyDown(_ event: NSEvent) -> Bool {
        switch Int(event.keyCode) {
        case kVK_Escape:
            stepBack()
            return true
        case kVK_Return, kVK_ANSI_KeypadEnter:
            if let index = highlightedIndex { select(index) }
            return true
        case kVK_LeftArrow, kVK_UpArrow:
            // Arrows make the wheel sticky, except in strict hold mode.
            if sessionActivationMode != .hold { enterStickyPhase() }
            rotateHighlight(by: -1)
            return true
        case kVK_RightArrow, kVK_DownArrow:
            if sessionActivationMode != .hold { enterStickyPhase() }
            rotateHighlight(by: 1)
            return true
        default:
            if let character = event.charactersIgnoringModifiers?.first,
               let digit = character.wholeNumberValue, (1...9).contains(digit),
               currentItems.indices.contains(digit - 1) {
                select(digit - 1)
                return true
            }
            return false
        }
    }

    // MARK: - Actions

    private func runActions(_ items: [RadialMenuItem], profileID: UUID? = nil) {
        let id = profileID ?? UUID()
        guard runningActions[id] == nil else { return }
        guard runningActions.count < 4 else { NSSound.beep(); return }
        runningActions[id] = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.runningActions.removeValue(forKey: id) }
            for item in items {
                guard !Task.isCancelled else { return }
                await self.run(item)
            }
        }
    }

    private func cancelActions() {
        for action in runningActions.values { action.cancel() }
    }

    private func run(_ item: RadialMenuItem) async {
        switch item.kind {
        case .app:
            let url = URL(fileURLWithPath: (item.payload as NSString).expandingTildeInPath)
            do { _ = try await NSWorkspace.shared.openApplication(at: url, configuration: .init()) }
            catch { NSSound.beep() }
        case .file:
            let path = (item.payload as NSString).expandingTildeInPath
            guard FileManager.default.fileExists(atPath: path) else {
                NSSound.beep()
                return
            }
            NSWorkspace.shared.open(URL(fileURLWithPath: path))
        case .url:
            if let normalized = RadialMenuSupport.normalizedURL(item.payload),
               let url = URL(string: normalized) {
                NSWorkspace.shared.open(url)
            }
        case .shortcut:
            if let shortcut = GlobalShortcut(storageValue: item.payload) {
                if await waitForModifiersToRelease() { await postShortcut(shortcut) }
            }
        case .appleScript:
            await runAppleScript(item.payload)
        case .delay:
            if let seconds = RadialMenuSupport.delaySeconds(item.payload) { _ = await pause(seconds) }
        case .media:
            if let key = item.mediaKey {
                if key == .nowPlaying {
                    RadialNowPlayingService.shared.presentDetails(at: wheelCenter)
                } else {
                    if await waitForModifiersToRelease() { Self.postMediaKey(key) }
                }
            }
        case .tool:
            if let tool = item.tool { await run(tool) }
        case .quickToggle:
            if let action = item.quickToggle { await run(action) }
        case .windowLayout:
            if let action = item.windowLayoutAction { await run(action) }
        case .submenu:
            break
        }
    }

    private func runAppleScript(_ source: String) async {
        let cancellation = BoundedProcessCancellation()
        let result = await withTaskCancellationHandler {
            await Task.detached(priority: .utility) {
                BoundedProcessRunner.run("/usr/bin/osascript", ["-e", source], timeout: 30, maxOutputBytes: 0,
                                         cancellation: cancellation)
            }.value
        } onCancel: {
            cancellation.cancel()
        }
        if !Task.isCancelled, result.status != 0 { NSSound.beep() }
    }

    private func pause(_ seconds: Double) async -> Bool {
        do {
            try await Task.sleep(for: .seconds(seconds))
            return !Task.isCancelled
        } catch {
            return false
        }
    }

    private func run(_ tool: RadialMenuTool) async {
        guard tool.isRunnable() else { return }
        // Let the wheel disappear before anything captures or presents.
        guard await pause(0.15) else { return }
        switch tool {
        case .screenshot: ScreenshotService.shared.capture()
        case .screenRecorder: ScreenRecorderService.shared.toggle()
        case .colorPicker: ColorSamplerService.shared.pick()
        case .screenOCR: ScreenTextService.shared.capture()
        case .micMute: MicMuteService.shared.toggle()
        case .clipboardHistory: ClipboardHistoryService.shared.showHistoryWindow()
        case .quickLauncher: QuickLauncherService.shared.show()
        case .cameraPreview: CameraPreviewService.shared.show()
        case .scratchpad: ScratchpadService.shared.show()
        case .shelf: ShelfService.shared.summon()
        case .cleaner: Self.openSettings(at: .cleaner)
        case .uninstaller: Self.openSettings(at: .uninstaller)
        case .appUpdates:
            AppUpdatesService.shared.check()
            Self.openSettings(at: .appUpdates)
        case .cleaningMode: CleaningModeManager.shared.activate()
        case .keepAwake: KeepAwakeManager.shared.toggle()
        }
    }

    private static func openSettings(at page: SettingsPage) {
        SettingsRouter.shared.request(FeatureSettingsDestination(page))
        appDelegate()?.openSettingsWindow()
    }

    private func run(_ action: RadialMenuQuickToggle) async {
        guard action.feature.isAvailable else { return }
        guard await pause(0.15) else { return }
        let toggles = QuickTogglesService.shared
        switch action {
        case .darkMode: toggles.toggleDarkMode()
        case .emptyTrash: toggles.emptyTrash()
        case .quitAllApps: toggles.showQuitApps()
        case .ejectDisks: toggles.ejectAllDisks()
        case .hiddenFiles: toggles.toggleHiddenFiles()
        case .desktopIcons: toggles.toggleDesktopIcons()
        case .lockScreen: toggles.lockScreen()
        case .displayOff: toggles.turnDisplayOff()
        case .screenSaver: toggles.startScreenSaver()
        }
    }

    private func run(_ action: WindowLayoutAction) async {
        guard AppFeature.windowLayout.isAvailable, ensureAccessibilityPermission() else { return }
        guard await pause(0.15) else { return }
        if case .failure = WindowLayoutService.shared.apply(action) { NSSound.beep() }
    }

    // MARK: - Accessibility-gated actions (asked once and in context)

    private func ensureAccessibilityPermission() -> Bool {
        guard AXIsProcessTrusted() else {
            if promptedForAccessibility {
                NSSound.beep()
            } else {
                promptedForAccessibility = true
                Permissions.shared.requestAccessibility()
            }
            return false
        }
        return true
    }

    /// Waits up to ~1.5 s for the summoning chord's modifiers to lift, or the
    /// synthetic key would merge with them.
    private func waitForModifiersToRelease() async -> Bool {
        guard ensureAccessibilityPermission() else { return false }
        for _ in 0..<100 {
            let held = CGEventSource.flagsState(.combinedSessionState)
                .intersection([.maskCommand, .maskAlternate, .maskShift, .maskControl])
            if held.isEmpty { break }
            guard await pause(0.015) else { return false }
        }
        return await pause(0.06)
    }

    private func postShortcut(_ shortcut: GlobalShortcut) async {
        guard let keyDown = CGEvent(keyboardEventSource: nil,
                                    virtualKey: CGKeyCode(shortcut.keyCode), keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: nil,
                                  virtualKey: CGKeyCode(shortcut.keyCode), keyDown: false)
        else { return }
        // The flags a real press carries, so arrow and F keys work (#401).
        keyDown.flags = shortcut.syntheticEventFlags
        keyDown.post(tap: .cghidEventTap)
        _ = await pause(0.04)
        keyUp.flags = CGEventSource.flagsState(.hidSystemState)
        keyUp.post(tap: .cghidEventTap)
    }

    /// Posts the aux-button pair the physical media keys produce.
    private static func postMediaKey(_ key: RadialMenuMediaKey) {
        guard let auxKeyType = key.auxKeyType else { return }
        postAuxKey(auxKeyType, down: true)
        postAuxKey(auxKeyType, down: false)
    }

    private static func postAuxKey(_ type: Int32, down: Bool) {
        let stateFlags: NSEvent.ModifierFlags = down
            ? NSEvent.ModifierFlags(rawValue: 0xA00)
            : NSEvent.ModifierFlags(rawValue: 0xB00)
        let data1 = (Int(type) << 16) | ((down ? 0xA : 0xB) << 8)
        guard let event = NSEvent.otherEvent(with: .systemDefined,
                                             location: .zero,
                                             modifierFlags: stateFlags,
                                             timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: 0,
                                             context: nil,
                                             subtype: 8,
                                             data1: data1,
                                             data2: -1)
        else { return }
        event.cgEvent?.post(tap: .cghidEventTap)
    }

    // MARK: - Panel

    /// The wheel needs key status for Esc, arrows and digits.
    private final class KeyableWheelPanel: OverlayPanel {
        override var canBecomeKey: Bool { true }
    }

    private func ensurePanel() -> NSPanel {
        if let panel { return panel }
        let size = RadialMenuLayout.panelSize
        let panel = KeyableWheelPanel(contentRect: NSRect(x: 0, y: 0, width: size, height: size),
                                      styleMask: [.borderless, .nonactivatingPanel],
                                      backing: .buffered,
                                      defer: false)
        panel.title = "Bento"
        panel.isReleasedWhenClosed = false
        panel.isMovableByWindowBackground = false
        panel.hidesOnDeactivate = false
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.acceptsMouseMovedEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.contentViewController = NSHostingController(rootView: RadialMenuView())
        self.panel = panel
        return panel
    }
}

/// The wheel's fade in and out, skipped under Reduce Motion.
private enum WheelMotion {
    static var isEnabled: Bool { !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    static func present(_ panel: NSPanel) {
        panel.ignoresMouseEvents = false
        guard isEnabled else {
            panel.alphaValue = 1
            panel.orderFrontRegardless()
            panel.makeKey()
            return
        }
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        panel.makeKey()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
        }
    }

    /// Fades out, then lets the caller order the panel away. Key status is
    /// dropped on the first frame (out and straight back in, one commit) so
    /// typing reaches the window underneath.
    static func dismiss(_ panel: NSPanel, completion: @escaping () -> Void) {
        guard isEnabled, panel.isVisible else {
            completion()
            return
        }
        if panel.isKeyWindow {
            panel.orderOut(nil)
            panel.orderFrontRegardless()
        }
        panel.ignoresMouseEvents = true
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.13
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        } completionHandler: { completion() }
    }
}

/// One closing at a time, and one a new summon overtook never orders the
/// panel away under it.
final class PanelDismissal {
    /// True while the panel only fades: the wheel already counts as closed.
    private(set) var isActive = false
    private var token = 0

    func begin(_ panel: NSPanel, finish: @escaping () -> Void) {
        isActive = true
        token &+= 1
        let started = token
        WheelMotion.dismiss(panel) { [weak self] in
            guard let self, self.isActive, self.token == started else { return }
            self.isActive = false
            panel.orderOut(nil)
            finish()
        }
    }

    /// A new summon finishes the interrupted closing now.
    func cancel(finish: () -> Void) {
        guard isActive else { return }
        isActive = false
        token &+= 1
        finish()
    }
}
