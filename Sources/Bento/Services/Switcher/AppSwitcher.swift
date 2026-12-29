// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import Carbon.HIToolbox
import Combine

/// The window switcher: a global event tap takes over the configured shortcut,
/// and while its modifiers are held a non-activating panel cycles through real
/// windows.
final class AppSwitcher: ObservableObject {
    static let shared = AppSwitcher()

    @Published private(set) var windows: [SwitcherItem] = []
    @Published private(set) var previews: [CGWindowID: CGImage] = [:]
    @Published private(set) var selectedIndex = 0 {
        didSet {
            guard oldValue != selectedIndex else { return }
            letterConfirmation.cancel()
            if !windows.isEmpty { layOutIconRow() }
            if sessionActive, preferences.simpleMode, !usesWindowRow {
                resizePanel(animated: !preferences.selectsInstantly)
            }
        }
    }
    @Published private(set) var grid = SwitcherGrid()
    @Published private(set) var iconRowLayout = SwitcherIconRowLayout()
    @Published private(set) var iconRowPager = SwitcherIconPager()
    @Published private(set) var searchQuery = ""
    /// True once S pinned the search field open.
    @Published private(set) var isSearchPinned = false
    @Published private(set) var coversSecureInput = false

    var totalWindowCount: Int { session.items.count }
    var sessionScope: SwitcherSessionScope { session.scope }
    var sessionShortcut: GlobalShortcut? { session.shortcut }

    /// Everything one opening of the panel remembers.
    private struct Session {
        var items: [SwitcherItem] = []
        var windowServerSnapshot: SwitcherWindowServerSnapshot?
        var scope = SwitcherSessionScope.allApps
        var shortcut: GlobalShortcut?
        /// What was in front when the session opened.
        var source: SwitcherItem?
        /// Its window, which becomes the second-most-recent one on commit, so a
        /// flick toggles straight back.
        var sourceWindowID: CGWindowID?
        var shiftIsHeld = false
        /// Pressing Shift mid-session already steps back once, so the Tab landing
        /// in that same physical chord must not step again — but later Tabs during
        /// the same Shift hold must keep walking the list (issue #784).
        var shiftChordEnds: TimeInterval = 0
        /// Items already asked to close, still listed until they are really gone.
        var closingIDs: Set<String> = []
        /// Apps already asked to quit, so a repeated Q is ignored while a window
        /// closing through W is not.
        var quittingPIDs: Set<pid_t> = []
        var commitsAfterClose = false
        /// Mouse position when the panel appeared; hover is inert until it moves.
        var hoverAnchor: NSPoint?
        var hoveredIndex: Int?
        var scroll = SwitcherScrollNavigation()
        /// The placement screen's visible frame from the last layout pass, so
        /// browsing never asks the window server for the pointer's screen again.
        var screenFrame: CGRect?
    }
    private var session = Session()

    /// Keep the first main-thread sample through inventory callbacks and activation.
    private struct SessionOrigin {
        struct AnnouncedWindows {
            let spaceRevision: Int
            var waiting = true
            var focusedWindowID: CGWindowID?
        }
        let generation: UInt64
        let pid: pid_t
        var bundleIdentifier: String?
        let displayScope: SwitcherWindowSelection.DisplayScope?
        var readingFrontApp = false
        var announcedWindows: AnnouncedWindows?
        var groupedSource: SwitcherWindowInventory.GroupedSource?
        var removals: Set<SwitcherWindowInventory.Removal> = []
        var environmentStillCurrent: (() -> Bool)?

        func lost(_ item: SwitcherItem) -> Bool { removals.contains { $0.removes(item) } }
    }
    private var origin: SessionOrigin?

    private let routeLock = NSLock()
    private var route = SwitcherRoute()
    private func routing<Result>(_ body: (inout SwitcherRoute) -> Result) -> Result {
        routeLock.withLock { body(&route) }
    }

    private let system: SwitcherSystem
    private var tap: SwitcherTap?
    private(set) var inventory: SwitcherWindowInventory?
    private var panel: SwitcherSurface?
    private let secureInputHotKeys: SwitcherSecureInputHotKeys
    private var secureInputRegistrationFailed = false
    private lazy var secureInputWatch = SecureInputWatch { [weak self] in self?.secureInputChanged($0) }
    private lazy var fullscreenWatch = SwitcherExclusiveFullscreenWatch { [weak self] in
        self?.setYieldsToFullscreen($0)
    }
    /// Alive only while the tap needs layout labels off main.
    private var keyboardLayoutObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    /// Live only while a session is open.
    private var terminationObserver: NSObjectProtocol?
    private var swallowingMiddleMouseUp = false

    private let wakeRetry = SwitcherDelay()
    private let pendingShow = SwitcherDelay()
    private let letterConfirmation = SwitcherLetterConfirmation()
    private let edgeHover = SwitcherDelay()
    private var edgeHoverIcon: Int?
    private let previewUpdates = SwitcherPreviewUpdates()

    private var preferences: SwitcherPreferences { SwitcherPreferences.current }
    private var sessionActive: Bool { routing { $0.sessionIsOpen } }

    /// Other keyboard filters yield while the switcher owns the keys.
    var keyboardInputOwnership: (isOwned: Bool, generation: UInt64) { routing { ($0.ownsKeyboard, $0.generation) } }
    var scrollNavigationActive: Bool { routing { $0.hasInteractiveSession && !$0.isCapturing && !$0.isRecoveringTap } }

    private init() {
        system = SwitcherSystem()
        secureInputHotKeys = SwitcherSecureInputHotKeys()
        SessionActivity.shared.onChange { [weak self] _ in self?.syncWithPreferences() }
        secureInputHotKeys.onPress = { [weak self] in self?.replaySecureInputPress($0) }
    }

    /// A switcher over a given inventory and panel, without a real tap.
    init(testing inventory: SwitcherWindowInventory, panel: SwitcherSurface, system: SwitcherSystem,
         shortcuts: SwitcherShortcuts, hotKeys: SwitcherSecureInputHotKeys) {
        self.panel = panel
        self.system = system
        secureInputHotKeys = hotKeys
        hotKeys.onPress = { [weak self] in self?.replaySecureInputPress($0) }
        adopt(inventory)
        routing {
            $0.shortcuts = shortcuts
            $0.canStart = true
        }
    }

    // MARK: - Lifecycle

    private static var isWanted: Bool {
        SessionActivitySupport.tapShouldRun(
            featureWanted: SwitcherPreferences.current.isAvailable && SwitcherPreferences.current.isEnabled,
            accessibilityGranted: AccessibilityPort.current.isTrusted(),
            sessionIsActive: SessionActivity.shared.isActive)
    }

    /// Applies the persisted preference; safe to call repeatedly.
    func syncWithPreferences() {
        secureInputRegistrationFailed = false
        let isWanted = Self.isWanted
        routing {
            $0.shortcuts = .saved
            $0.canStart = isWanted
        }
        guard isWanted else {
            suspend()
            stopObserving(&keyboardLayoutObserver, in: DistributedNotificationCenter.default())
            WindowPreviewProvider.shared.stopWarming()
            return
        }
        if inventory == nil {
            let inventory = SwitcherWindowInventory()
            adopt(inventory)
            inventory.start()
        }
        observeKeyboardLayout()
        observeWake()
        installTap()
        // A live tap can pick up a shortcut change without rebuilding;
        // apply here so the native hotkeys follow immediately.
        if preferences.takesOverSystemShortcuts {
            secureInputWatch.start()
            fullscreenWatch.start()
            takeOverNativeKeysIfLive()
        } else {
            secureInputWatch.stop()
            stopWatchingFullscreen()
            restoreNativeKeys()
        }
        if panel == nil { panel = SwitcherPanel(self) }
        if preferences.simpleMode {
            previewUpdates.cancel()
            WindowPreviewProvider.shared.stopWarming()
        } else {
            WindowPreviewProvider.shared.startWarming()
        }
    }

    /// Force-stops the tap regardless of the preference.
    func suspend() {
        routing { $0.canStart = false }
        inventory?.stop()
        inventory = nil
        secureInputWatch.stop()
        stopWatchingFullscreen()
        restoreNativeKeys()
        stopObserving(&wakeObserver, in: NSWorkspace.shared.notificationCenter)
        wakeRetry.cancel()
        removeTap()
    }

    private func adopt(_ inventory: SwitcherWindowInventory) {
        self.inventory = inventory
        inventory.onReady = { [weak self] items in
            guard let self else { return }
            if let start = routing({ $0.firstStart }) {
                beginSession(start.generation)
            } else {
                updateTitles(from: items)
            }
        }
    }

    /// While a shortcut field is listening, every key has to reach it, even
    /// the switcher's own combination.
    func setCapturingShortcut(_ capturing: Bool) {
        if capturing { endSession() }
        routing {
            $0.isCapturing = capturing
            if capturing { $0.dropStarts() }
        }
        if capturing { unregisterSecureInputHotKeys() }
        takeOverNativeKeysIfLive()
    }

    private func stopObserving(_ observer: inout NSObjectProtocol?, in center: NotificationCenter) {
        observer.map(center.removeObserver)
        observer = nil
    }

    private func observeKeyboardLayout() {
        GlobalShortcut.refreshLayoutLabels()
        guard keyboardLayoutObserver == nil else { return }
        keyboardLayoutObserver = DistributedNotificationCenter.default().addObserver(
            forName: .init(kTISNotifySelectedKeyboardInputSourceChanged as String), object: nil, queue: .main
        ) { [weak self] _ in
            GlobalShortcut.refreshLayoutLabels()
            // The guarded Q/W positions can change with the keyboard layout.
            guard let self, DesktopPort.current.isSecureInput(), keyboardInputOwnership.isOwned else { return }
            routing { $0.abandon() }
            endSession()
            secureInputHotKeys.releaseActions()
        }
    }

    private func observeWake() {
        guard wakeObserver == nil else { return }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.reconcileTakeover()
            // Input services and Dock hotkeys can settle after the workspace wake
            // itself. Recheck once so neither half of the takeover stays stale.
            self?.wakeRetry.run(after: 3) { [weak self] in self?.reconcileTakeover() }
        }
    }

    private func reconcileTakeover() {
        guard Self.isWanted else { return restoreNativeKeys() }
        if tap?.isLive != true {
            restoreNativeKeys()
            removeTap()
            installTap()
        } else {
            takeOverNativeKeysIfLive()
        }
    }

    // MARK: - Exclusive full screen

    private func stopWatchingFullscreen() {
        fullscreenWatch.stop()
        setYieldsToFullscreen(false)
    }

    func setYieldsToFullscreen(_ yields: Bool) {
        guard routing({ route in
            guard route.yieldsToFullscreen != yields else { return false }
            route.yieldsToFullscreen = yields
            if yields { route.abandon() }
            return true
        }) else { return }
        if yields {
            endSession()
            // A disabled tap can still own Dock hotkeys from before its timeout.
            restoreNativeKeys()
        } else {
            takeOverNativeKeysIfLive()
        }
    }

    // MARK: - Event tap

    private func installTap() {
        guard tap == nil else { return }
        routing { $0.isRecoveringTap = false }
        var installed: SwitcherTap?
        let tap = system.makeTap({ [weak self] type, event in
            self.map { $0.route(type, event) } ?? Unmanaged.passUnretained(event)
        }, { [weak self] isInstalled in
            guard let self, let installed, self.tap === installed else { return }
            if isInstalled {
                takeOverNativeKeysIfLive()
            } else {
                self.tap = nil
                restoreNativeKeys()
            }
        })
        installed = tap
        self.tap = tap
    }

    private func removeTap() {
        endSession()
        swallowingMiddleMouseUp = false
        routing { $0.abandon() }
        secureInputHotKeys.releaseActions()
        tap?.stop()
        tap = nil
    }

    /// Quartz has stopped filtering. Runs on the tap thread.
    private func recoverTap() {
        guard routing({ route in
            guard !route.isRecoveringTap else { return false }
            route.isRecoveringTap = true
            route.abandon()
            return true
        }) else { return }
        DesktopPort.current.run(.main) { [weak self] in
            guard let self, let tap else { return }
            endSession()
            swallowingMiddleMouseUp = false
            releaseSecureInputIfIdle()
            if Self.isWanted, tap.enable() {
                routing { $0.isRecoveringTap = false }
                takeOverNativeKeysIfLive()
                return
            }
            // Permission can return before the preference sync checks
            // again. Stop this tap so that sync can start a replacement.
            restoreNativeKeys()
            removeTap()
            syncWithPreferences()
        }
    }

    // MARK: - macOS's own shortcuts

    private static func nativeKeys(for shortcuts: SwitcherShortcuts, secureInput: Bool, fullscreen: Bool = false,
                                   system: SwitcherSystem = SwitcherSystem()) -> Set<Int32> {
        shortcuts.hotkeysToSuppress(
            takeOverSystemShortcuts: SwitcherPreferences.current.takesOverSystemShortcuts,
            secureInputEnabled: secureInput,
            exclusiveFullscreen: fullscreen, liveEntries: system.nativeShortcuts())
    }

    /// What the switcher will ask to keep switched off once it is running,
    /// read from preferences alone so launch recovery can hold those ids
    /// instead of flipping them on and back off while the tap comes up.
    static func launchTakeoverIDs() -> Set<Int32> {
        // The same gate as the tap's: without Accessibility or an active
        // session the switcher hands its keys back moments later, so launch
        // must not hold them either or the keys flip off and on.
        isWanted ? nativeKeys(for: .saved, secureInput: DesktopPort.current.isSecureInput()) : []
    }

    /// Dock's ⌘Tab handler is a symbolic hotkey, not an event the session tap
    /// can swallow.
    private func takeOverNativeKeysIfLive() {
        guard tap?.isLive == true, routing({ $0.canStart }) else { return }
        updateSecureInputHotKeys()
        let route = routing { $0 }
        // Recording uses the focused AppKit field, even under secure
        // input. Keep native keys out of its way while Carbon yields.
        let secureInput = DesktopPort.current.isSecureInput() && secureInputHotKeys.isEmpty && !route.isCapturing
        system.takeOverNativeKeys(
            Self.nativeKeys(for: route.shortcuts, secureInput: secureInput, fullscreen: route.yieldsToFullscreen,
                            system: system))
    }

    private func restoreNativeKeys() {
        if DesktopPort.current.isSecureInput() {
            routing { $0.dropStarts() }
            endSession()
        }
        unregisterSecureInputHotKeys()
        system.takeOverNativeKeys([])
    }

    // MARK: - Secure input

    func secureInputChanged(_ enabled: Bool) {
        secureInputRegistrationFailed = false
        if enabled {
            routing { $0.dropStarts() }
            endSession()
            releaseSecureInputIfIdle()
        }
        takeOverNativeKeysIfLive()
        if enabled, secureInputHotKeys.isEmpty, !routing({ $0.isCapturing }) { restoreNativeKeys() }
    }

    func updateSecureInputHotKeys() {
        let route = routing { $0 }
        // No Carbon stand-in either while a game owns the display: macOS's
        // switcher answers ⌘Tab there, as it does without any stand-in.
        guard route.canStart, !route.isCapturing, !route.yieldsToFullscreen, preferences.takesOverSystemShortcuts,
              DesktopPort.current.isSecureInput(), !secureInputRegistrationFailed
        else { return unregisterSecureInputHotKeys() }
        let shortcuts = route.shortcuts.secureInputHotKeys
        guard secureInputHotKeys.isEmpty || secureInputHotKeys.shortcuts != Set(shortcuts) else { return }
        if !secureInputHotKeys.isEmpty {
            routing { $0.dropStarts() }
            endSession()
        }
        unregisterSecureInputHotKeys()
        secureInputHotKeys.register(shortcuts)
        coversSecureInput = !secureInputHotKeys.isEmpty
    }

    private func unregisterSecureInputHotKeys() {
        routing { $0.replays.invalidate() }
        secureInputHotKeys.unregister()
        if coversSecureInput { coversSecureInput = false }
    }

    private func guardSecureInputActions(for shortcut: GlobalShortcut) -> Bool {
        guard DesktopPort.current.isSecureInput(), !secureInputHotKeys.guardActions(for: shortcut) else { return true }
        secureInputRegistrationFailed = true
        restoreNativeKeys()
        return false
    }

    private func releaseSecureInputIfIdle() {
        guard routing({ !$0.sessionIsOpen && !$0.isWaiting }) else { return }
        forgetOrigin()
        secureInputHotKeys.releaseActions()
    }

    private func releaseSecureInputSoon() {
        DesktopPort.current.run(.main) { [weak self] in self?.releaseSecureInputIfIdle() }
    }

    /// Hands a Carbon press to the tap's thread, in order with the keys around it.
    private func replaySecureInputPress(_ shortcut: GlobalShortcut) {
        guard DesktopPort.current.isSecureInput(), let tap, tap.isInstalled,
              let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(shortcut.keyCode), keyDown: true)
        else { return }
        event.flags = shortcut.syntheticEventFlags
        // Claim ownership and guard Q/W on this callback, before the tap or
        // enumeration can be delayed. A click can cancel this queued start.
        guard let press = routing({ [session] route -> (replay: UInt64, shortcuts: [GlobalShortcut])? in
            guard route.canStart, !route.passesEverything, let match = route.shortcuts.match(event) else { return nil }
            let owner = session.shortcut ?? route.firstStart?.shortcut ?? route.replays.shortcut ?? match.shortcut
            return (route.replays.enqueue(shortcut: owner), [owner, match.shortcut])
        }) else { return }
        let isCurrent = { [weak self] in self?.routing { $0.replays.contains(press.replay) } == true }
        guard press.shortcuts.allSatisfy(guardSecureInputActions), isCurrent()
        else { return releaseSecureInputIfIdle() }
        tap.perform { [weak self] in
            if DesktopPort.current.isSecureInput(), isCurrent() { _ = self?.route(.keyDown, event, isReplay: true) }
            self?.routing { $0.replays.finish(press.replay) }
            self?.releaseSecureInputSoon()
        }
    }

    // MARK: - Routing

    /// Decides on the tap thread who gets an event, and goes to main only for
    /// a session that is open.
    func route(_ type: CGEventType, _ event: CGEvent, isReplay: Bool = false) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            recoverTap()
            return pass
        }
        func handleOnMain() -> Unmanaged<CGEvent>? {
            if Thread.isMainThread { return handle(type, event) }
            return DispatchQueue.main.sync { self.handle(type, event) }
        }
        let current = routing { $0 }
        if current.passesEverything { return pass }
        if current.hasInteractiveSession { return handleOnMain() }
        guard current.canStart else { return pass }

        switch type {
        case .flagsChanged:
            guard let wasReleased = routing({ $0.hasInteractiveSession ? nil : $0.observe(event.flags) })
            else { return handleOnMain() }
            if wasReleased { releaseSecureInputSoon() }
            return pass
        case .leftMouseDown, .rightMouseDown, .otherMouseDown, .otherMouseUp:
            // A click discards a session that is still enumerating, so that pointing
            // at something else while it prepares does not open a panel over it.
            let pressedAKey = current.isWaiting && AssistiveKeyboard.ownsPoint(event.location)
            guard routing({ route in
                if route.hasInteractiveSession { return false }
                if !pressedAKey { route.abandon() }
                return true
            }) else { return handleOnMain() }
            if current.isWaiting, !pressedAKey { releaseSecureInputSoon() }
            return pass
        case .keyDown:
            let match = current.shortcuts.match(event)
            let isWaiting = current.firstStart != nil
            guard match != nil || isWaiting else { return pass }
            let isEscape = isWaiting && event.keyCode == kVK_Escape
            guard let claim = routing({ route in
                route.claim(match, isEscape: isEscape, isReplay: isReplay,
                            opensWindows: preferences.usesIndividualWindows) {
                    Self.hasLanded($0, eventTarget: event.getIntegerValueField(.eventTargetUnixProcessID))
                }
            }) else { return pass }
            switch claim.decision {
            case .handleActiveSession: return handleOnMain()
            case .cancelAndSwallow: releaseSecureInputSoon()
            case .swallow: break
            case .routeShortcut:
                // The active tap returns before main performs TCC or window enumeration.
                if let generation = claim.generation {
                    DesktopPort.current.run(.main) { [weak self] in self?.beginSession(generation) }
                }
            }
            return nil
        default:
            return pass
        }
    }

    /// Whether a quick switch already reached its window, so the key is for it.
    private static func hasLanded(_ target: SwitcherItem, eventTarget: Int64) -> Bool {
        guard let id = target.windowID, let frontmost = DesktopPort.current.frontmostPID(),
              frontmost == target.pid || frontmost == target.windowOwnerPID,
              eventTarget == 0 || eventTarget == Int64(frontmost) else { return false }
        let focus = WindowUseTracker.shared.frontAppFocus(for: frontmost, appPID: target.pid)
        return focus.windowID == id && focus.latest?.wasObserved == true
    }

    /// The main-thread side of the tap, for events a session may care about.
    func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        // A hand-back on main can precede an active-session event dispatched by the tap.
        guard !routing({ $0.yieldsToFullscreen }) else { return pass }
        // With Accessibility revoked the AX lookups behind a session would hang
        // and freeze input; pass events through and drop any session that was open.
        guard AccessibilityPort.current.isGranted() else {
            endSession()
            return pass
        }
        switch type {
        case .scrollWheel:
            guard sessionActive else { return pass }
            scroll(event)
            return nil
        case .keyDown:
            if sessionActive { handleKeyDown(event) }
            return nil
        case .flagsChanged:
            guard sessionActive, !isSearchPinned, let shortcut = session.shortcut else { return pass }
            guard shortcut.requiredModifiersHeld(in: event.flags) else {
                commitSession()
                return pass
            }
            return stepBackOnShift(event.flags, with: shortcut) ? nil : pass
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            swallowingMiddleMouseUp = type == .otherMouseDown
                && event.getIntegerValueField(.mouseEventButtonNumber) == 2
                && closeHoveredWindow()
            if swallowingMiddleMouseUp { return nil }
            dismissForClickOutside(event)
            return pass
        case .otherMouseUp:
            // A release is swallowed only when its matching press closed a card.
            defer { swallowingMiddleMouseUp = false }
            return swallowingMiddleMouseUp && event.getIntegerValueField(.mouseEventButtonNumber) == 2 ? nil : pass
        default:
            return pass
        }
    }

    private func scroll(_ event: CGEvent) {
        // A remote screen's scroll comes already turned the controlling
        // computer's way, so Scroll Direction is for local wheels only.
        let direction = ScrollDirectionPreferences(defaults: .standard)
        let applies = direction.isEnabled && ScrollWheelHIDStage.shared.passed(event)
            && !MouseAppExceptions.shared.excludesPointerTarget(
                .scrollDirection, at: event.location,
                sourceProcessID: event.getIntegerValueField(.eventSourceUnixProcessID))
        let delta = session.scroll.selectionDelta(for: event, direction: applies ? direction : nil)
        guard delta != 0 else { return }
        // Moving the row must not select the card under a stationary pointer.
        ignoreHoverUntilMoved()
        advanceSelection(by: delta, wrapping: false)
    }

    private func closeHoveredWindow() -> Bool {
        guard let index = session.hoveredIndex, windows.indices.contains(index), let panel, panel.isVisible,
              panel.isUnderPointer else { return false }
        session.hoveredIndex = nil
        closeWindow(windows[index])
        return true
    }

    /// A click outside cancels before the event continues through the session tap.
    private func dismissForClickOutside(_ event: CGEvent) {
        // On the Accessibility Keyboard a modifier is latched by double-clicking
        // it and every other key is then pressed with the mouse.
        guard sessionActive, let panel, !AssistiveKeyboard.ownsPoint(event.location), panel.isVisible,
              !panel.isUnderPointer else { return }
        endSession()
    }

    /// Stray keys are swallowed so they never leak into the focused app.
    private func handleKeyDown(_ event: CGEvent) {
        let shortcuts = routing { $0.shortcuts }
        let shortcut = session.shortcut ?? shortcuts.apps
        // Holding the key stops at the list's end instead of wrapping, like
        // the system switcher; a fresh press wraps around (issue #187).
        let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
        func step(with shortcut: GlobalShortcut) {
            let isReversed = shortcut.isReversed(by: event)
            if isReversed, consumesShiftChord() { return }
            advanceSelection(by: isReversed ? -1 : 1, wrapping: !isRepeat)
        }
        let namesWindow = shortcuts.windows.matches(event: event, allowingExtraShift: true,
                                                    tolerating: shortcut.modifiers)
        if shortcut.matches(event: event, allowingExtraShift: true) {
            step(with: shortcut)
        } else if session.scope != .allApps,
                  shortcuts.apps.matches(event: event, allowingExtraShift: true, tolerating: shortcut.modifiers) {
            // A window-scoped session keeps its list when the Apps shortcut is
            // pressed with overlapping modifiers instead of changing scope.
            step(with: shortcuts.apps)
        } else if searchQuery.isEmpty,
                  namesWindow || shortcuts.windows.matchesByCharacter(event: event, tolerating: shortcut.modifiers) {
            // Jumps between the selected app's windows.
            let delta = namesWindow && shortcuts.windows.isReversed(by: event) ? -1 : 1
            if session.scope == .frontmostApp {
                advanceSelection(by: delta, wrapping: !isRepeat)
            } else {
                advanceWindowInSelectedApp(by: delta)
            }
        } else {
            switch Int(event.keyCode) {
            case kVK_RightArrow: advanceSelection(by: 1)
            case kVK_LeftArrow: advanceSelection(by: -1)
            case kVK_DownArrow: moveSelection(down: true)
            case kVK_UpArrow: moveSelection(down: false)
            case kVK_Delete: if !searchQuery.isEmpty { search(String(searchQuery.dropLast())) }
            case kVK_Escape: endSession()
            case kVK_Return: commitSession()
            default: type(event, isRepeat: isRepeat)
            }
        }
    }

    private func type(_ event: CGEvent, isRepeat: Bool) {
        let text = event.printableText
        // The first letter typed is a command: W closes the highlighted
        // window, Q quits its app, S pins the search field open so typing
        // no longer needs the session's modifier held.
        if searchQuery.isEmpty, !isSearchPinned,
           let action = SwitcherLetterAction(typedCharacter: text, keyCode: event.keyCode,
                                             pinSearchEnabled: preferences.pinsSearch) {
            // One window per press: holding the key down must never walk
            // through the list closing or quitting everything on the way.
            if !isRepeat { perform(action) }
        } else if let text, !text.isEmpty, searchQuery.count < 64 {
            search(searchQuery + text.prefix(64 - searchQuery.count))
        }
    }

    // MARK: - Opening a session

    private func isPending(_ generation: UInt64) -> Bool { routing { $0.firstStart?.generation == generation } }

    private func isCurrent(_ generation: UInt64) -> Bool { routing { $0.sessionIsOpen && $0.generation == generation } }

    private func forgetOrigin() {
        origin = nil
        inventory?.onRemoval = nil
    }

    /// The tap returns before main adopts the remembered list.
    private func beginSession(_ generation: UInt64) {
        guard let start = routing({ $0.quickCommit == generation ? nil : $0.firstStart }),
              start.generation == generation
        else { return }
        guard let inventory, AccessibilityPort.current.isGranted(), AccessibilityPort.current.isTrusted(),
              tap?.isInstalled ?? true else { return discard(generation) }
        if origin?.generation != generation {
            inventory.onRemoval = nil
            guard let pid = DesktopPort.current.frontmostPID() else { return discard(generation) }
            origin = SessionOrigin(generation: generation, pid: pid, displayScope: SwitcherPanel.displayScope)
            if start.scope == .frontmostApp, let app = DesktopPort.current.app(pid),
               app.isRegular || pid == WindowActivator.ownPID {
                origin?.bundleIdentifier = app.bundleIdentifier
            }
        }
        guard let origin else { return }
        let isFrontAppSession = start.scope == .frontmostApp
        if isFrontAppSession, SwitcherWindowSelection.excludesFrontmostApp(
            pid: origin.pid, regularBundleIdentifier: origin.bundleIdentifier, remembered: inventory.remembered) {
            return discard(generation)
        }
        guard guardSecureInputActions(for: start.shortcut) else { return discard(generation) }
        if isFrontAppSession {
            if start.isSecureInputReplay,
               !start.shortcut.requiredModifiersHeld(in: DesktopPort.current.heldModifiers()) {
                return discard(generation)
            }
            if !origin.readingFrontApp { readFrontAppWindows(origin, inventory: inventory) }
            return
        }
        let currentSpaceOnly = preferences.currentSpaceOnly
        let isReady = inventory.readyForSession(currentSpaceOnly: currentSpaceOnly)
        let opensWindows = preferences.usesIndividualWindows(in: start.scope)
        if let announced = origin.announcedWindows {
            guard opensWindows, !currentSpaceOnly || announced.spaceRevision == inventory.spaceRevision,
                  announced.focusedWindowID.map(inventory.knownWindowIDs.contains) != false
            else { return discard(generation) }
        } else if opensWindows, inventory.afterAnnouncedWindows(
            frontmostPID: origin.pid, isPending: { [weak self] in self?.isPending(generation) == true },
            resume: { [weak self] in self?.confirmAnnouncedWindows(origin, needsFocus: $0) }) {
            self.origin?.announcedWindows = .init(spaceRevision: inventory.spaceRevision)
        }
        guard isReady, self.origin?.announcedWindows?.waiting != true, let selection = inventory.selection(
            for: generation, scope: start.scope, frontmostPID: origin.pid, displayScope: origin.displayScope,
            confirmedFocus: origin.announcedWindows?.focusedWindowID) else {
            if opensWindows, start.isSecureInputReplay, routing({
                $0.awaitWindowSelection(generation: generation, heldModifiers: DesktopPort.current.heldModifiers())
            }) { discard(generation) }
            return
        }
        openSession(generation, list: selection.list, frontmostPID: origin.pid,
                    focusedWindowID: selection.focusedWindowID)
    }

    /// Creation and ordering notifications alone cannot tell whether the new window took focus.
    private func confirmAnnouncedWindows(_ origin: SessionOrigin, needsFocus: Bool) {
        guard isPending(origin.generation) else { return }
        let tracker = WindowUseTracker.shared
        let known = needsFocus ? inventory?.knownWindowIDs ?? [] : []
        let observation = needsFocus ? tracker.frontAppFocus(for: origin.pid).latest?.confirmation : nil
        let resume = { [weak self] (focus: CGWindowID?) in
            guard let self, let inventory, isPending(origin.generation) else { return }
            let latest = needsFocus ? tracker.frontAppFocus(for: origin.pid).latest : nil
            guard DesktopPort.current.frontmostPID() == origin.pid,
                  latest?.confirmation == observation || latest?.windowID == focus
            else { return discard(origin.generation) }
            // An unlisted inspector can hold AX focus. Only a listed window can be the switcher's source.
            self.origin?.announcedWindows?.focusedWindowID = focus.flatMap {
                known.contains($0) || inventory.knownWindowIDs.contains($0) ? $0 : nil
            }
            self.origin?.announcedWindows?.waiting = false
            beginSession(origin.generation)
        }
        guard needsFocus else { return resume(nil) }
        DesktopPort.current.run(.frontApp) { [weak self] in
            guard self?.isPending(origin.generation) == true else { return }
            let focus = WindowActivator.focusedWindowID(for: origin.pid)
            DesktopPort.current.run(.main) { resume(focus) }
        }
    }

    /// The app can focus a new window before either inventory observer catches up.
    private func readFrontAppWindows(_ origin: SessionOrigin, inventory: SwitcherWindowInventory) {
        let generation = origin.generation
        self.origin?.readingFrontApp = true
        let desktop = DesktopPort.current
        let deadline = AccessibilityPort.current.uptime() + 1
        let isCancelled = { [weak self] in
            AccessibilityPort.current.uptime() >= deadline || self?.isPending(generation) != true
        }
        let currentSpaceOnly = preferences.currentSpaceOnly
        let secureInput = desktop.isSecureInput()
        let spaceRevision = inventory.spaceRevision
        let visibleSpaces = currentSpaceOnly ? SpaceWindowBridge.topology()?.visibleSpaces : nil
        inventory.onRemoval = { [weak self] removal in
            guard let self, self.origin?.generation == generation else { return }
            if session.items.isEmpty || session.items.contains(where: removal.removes)
                || session.source.map(removal.removes) == true { self.origin?.removals.insert(removal) }
        }
        desktop.after(1) { [weak self] in
            guard let self, self.origin?.generation == generation else { return }
            if isPending(generation) { discard(generation) } else { releaseSecureInputIfIdle() }
        }
        let knownIDs = inventory.knownWindowIDs
        var snapshot = WindowEnumerator.snapshot(includingRunningApps: false)
        desktop.run(.frontApp) { [weak self] in
            var previousOrder: (focused: CGWindowID, front: CGWindowID)?
            func read(isRetry: Bool) -> FrontAppSelection {
                snapshot.runningApps = desktop.runningApps()
                return .read(snapshot: snapshot, frontmostPID: origin.pid, displayScope: origin.displayScope,
                             knownWindowIDs: knownIDs, isRetry: isRetry, confirmsFocusBehindFront: { focused, front in
                    defer { previousOrder = (focused, front) }
                    return previousOrder.map { $0 == (focused, front) } ?? false
                }, isCancelled: isCancelled)
            }
            guard !isCancelled() else { return }
            var selection = read(isRetry: false)
            // AX and the WindowServer may straddle the creation or focus change.
            if selection.list.items.isEmpty, !isCancelled() { selection = read(isRetry: true) }
            desktop.run(.main) { [weak self, selection] in
                guard let self, !isCancelled() else { return }
                let environmentStillCurrent = { [weak self] in
                    guard let self, desktop.isSecureInput() == secureInput else { return false }
                    guard currentSpaceOnly else { return true }
                    // A late notification can describe the Space already sampled at the key press.
                    let current = SpaceWindowBridge.topology()?.visibleSpaces
                    let sameOrigin = visibleSpaces.map { $0 == current }
                        ?? (spaceRevision == self.inventory?.spaceRevision)
                    return sameOrigin && (selection.list.capturedVisibleSpaces.map { $0 == current } ?? true)
                }
                guard environmentStillCurrent(), selection.focusStillCurrent() else { return discard(generation) }
                self.origin?.environmentStillCurrent = environmentStillCurrent
                openSession(generation, list: selection.list,
                            frontmostPID: selection.list.items.first?.pid ?? origin.pid,
                            focusedWindowID: selection.focusedWindowID, focusStillCurrent: selection.focusStillCurrent)
            }
        }
    }

    private func openSession(_ generation: UInt64, list: WindowEnumerator.WindowList, frontmostPID: pid_t,
                             focusedWindowID: CGWindowID?, focusStillCurrent: () -> Bool = { true }) {
        guard isPending(generation) else { return }
        guard !list.items.isEmpty else { return discard(generation) }
        // The foreground window is what a session is measured against, and it
        // does not always exist: an app left with no windows, or with all of
        // them minimized or on another Space, still owns the keyboard.
        let source = SwitcherSupport.sessionSourceItem(frontmostPID: frontmostPID, focusedWindowID: focusedWindowID,
                                                       items: list.sourceItems)
        // Keep the original source for activation, but start at the first
        // entry if display filtering removes the foreground window.
        let listsSource = list.items.contains { $0.id == source?.id }
        let items = listsSource ? SwitcherSupport.orderedForSession(list.items, currentID: source?.id) : list.items
        guard let start = routing({
            $0.openSession(generation: generation, heldModifiers: DesktopPort.current.heldModifiers,
                           opensWindows: preferences.usesIndividualWindows)
        }) else { return }
        if start.cancelsReleasedReplay, start.commitWhenReady { return endSession() }

        session = Session(items: items, windowServerSnapshot: list.activationSnapshot, scope: start.scope,
                          shortcut: start.shortcut, source: source, sourceWindowID: source?.windowID,
                          shiftIsHeld: start.reversed && start.shortcut.shiftIsNavigationModifier)
        SwitcherAppIconCache.beginSession()
        windows = items
        if let source, start.scope == .allApps, !preferences.usesIndividualWindows(in: start.scope) {
            followGroupedSource(source, frontmostPID: frontmostPID, generation: generation)
        }
        layOut()
        previews = preferences.simpleMode ? [:] : items.compactMap(\.previewWindowID).reduce(into: [:]) {
            $0[$1] = WindowPreviewProvider.shared.cachedPreview(for: $1)
        }
        selectedIndex = initialSelection(reversed: start.reversed, listsSource: listsSource, frontmostPID: frontmostPID)
        for _ in 0..<abs(start.additionalNavigation) { advanceSelection(by: start.additionalNavigation.signum()) }
        observeTermination(generation)
        if start.commitWhenReady {
            guard focusStillCurrent(), source.map({ origin?.lost($0) == true }) != true
            else { return abandonSession() }
            return commitSession()
        }
        let delay = Double(preferences.appearanceDelayMilliseconds) / 1_000
        pendingShow.run(after: delay) { [weak self] in
            guard let self, sessionActive else { return }
            showPanel()
            DesktopPort.current.run(.main) { [weak self] in self?.refreshPreviews(of: items, generation: generation) }
        }
    }

    /// The grouped source can still turn out to be a window that was only announced.
    private func followGroupedSource(_ source: SwitcherItem, frontmostPID: pid_t, generation: UInt64) {
        guard let grouped = inventory?.groupedSource(frontmostPID: frontmostPID, representative: source) else { return }
        origin?.groupedSource = grouped
        inventory?.onRemoval = { [weak self] removal in
            guard let self, origin?.generation == generation,
                  removal.removes(source) || grouped.confirmed.map(removal.removes) == true else { return }
            origin?.removals.insert(removal)
        }
    }

    /// Only the press that is still waiting may end itself: a replaced one was already settled.
    private func discard(_ generation: UInt64) {
        if routing({ route in
            guard route.firstStart?.generation == generation else { return false }
            route.abandon()
            return true
        }) { forgetOrigin() }
        releaseSecureInputIfIdle()
    }

    // MARK: - Moving the selection

    /// Index 0 is the on-screen window; index 1 is the most-recently-used
    /// other window — the toggle target, which may be another window of the
    /// same app.
    private func initialSelection(reversed: Bool, listsSource: Bool, frontmostPID: pid_t) -> Int {
        let steps = stepsByApp ? appGroups(items: windows) : nil
        let position = SwitcherSupport.initialSelectionPosition(
            pids: steps?.map(\.pid) ?? windows.map(\.pid), hasForegroundEntry: listsSource,
            frontmostPID: session.scope == .allApps
                ? SwitcherSupport.appPID(forFrontmost: frontmostPID, items: windows) : nil,
            reversed: reversed)
        // The icon row lands on the chosen group's representative window.
        return steps?[position].representativeIndex ?? position
    }

    private func stepBackOnShift(_ flags: CGEventFlags, with shortcut: GlobalShortcut) -> Bool {
        let wasHeld = session.shiftIsHeld
        session.shiftIsHeld = flags.contains(.maskShift)
        guard shortcut.shiftIsNavigationModifier, session.shiftIsHeld, !wasHeld else { return false }
        advanceSelection(by: -1)
        session.shiftChordEnds = AccessibilityPort.current.uptime() + 0.35
        return true
    }

    /// True exactly once for the Tab that belongs to the Shift press that just
    /// stepped back; consuming it keeps a Shift+Tab chord at one step.
    private func consumesShiftChord() -> Bool {
        defer { session.shiftChordEnds = 0 }
        return AccessibilityPort.current.uptime() < session.shiftChordEnds
    }

    func select(index: Int) {
        if sessionActive, windows.indices.contains(index) { selectedIndex = index }
    }

    /// Hover-selection from the panel.
    func hoverSelect(index: Int) {
        guard sessionActive, windows.indices.contains(index) else { return }
        session.hoveredIndex = index
        if let anchor = session.hoverAnchor {
            let pointer = DesktopPort.current.pointer()
            guard hypot(pointer.x - anchor.x, pointer.y - anchor.y) > 4 else { return }
            session.hoverAnchor = nil
        }
        if !preferences.ignoresHover { select(index: index) }
    }

    func hoverSelectEnded(index: Int) {
        if session.hoveredIndex == index { session.hoveredIndex = nil }
    }

    /// The same for the icon row, which also pages while the pointer rests on its edge.
    func hoverSelectIconRow(index: Int) {
        hoverSelect(index: index)
        guard session.hoverAnchor == nil else { return }
        guard let icon = icon(forSelection: index), iconRowPager.stepped(hovering: icon) != nil
        else { return cancelEdgeHover() }
        guard edgeHoverIcon != icon else { return }
        edgeHoverIcon = icon
        edgeHover.run(after: SwitcherIconPager.hoverInterval) { [weak self] in self?.pageIconRow() }
    }

    func hoverSelectIconRowEnded(index: Int) {
        hoverSelectEnded(index: index)
        if edgeHoverIcon == icon(forSelection: index) { cancelEdgeHover() }
    }

    private func pageIconRow() {
        guard sessionActive, preferences.usesIconRow, let hovered = edgeHoverIcon,
              let next = iconRowPager.stepped(hovering: hovered) else { return cancelEdgeHover() }
        // Publish the new hover target first.
        edgeHoverIcon = next.icon
        iconRowPager = next.pager
        select(index: usesWindowRow ? next.icon : appGroups(items: windows)[next.icon].representativeIndex)
        edgeHover.run(after: SwitcherIconPager.repeatInterval) { [weak self] in self?.pageIconRow() }
    }

    private func cancelEdgeHover() {
        edgeHover.cancel()
        edgeHoverIcon = nil
    }

    private func ignoreHoverUntilMoved() {
        session.hoverAnchor = DesktopPort.current.pointer()
        session.hoveredIndex = nil
    }

    private func advanceSelection(by delta: Int, wrapping: Bool = true) {
        cancelEdgeHover()
        guard !windows.isEmpty else { return }
        if stepsByApp {
            selectedIndex = SwitcherSupport.nextAppSelectionIndex(
                items: windows, selectedIndex: selectedIndex, delta: delta, wrapping: wrapping,
                currentSpaceOnly: preferences.currentSpaceOnly)
        } else if wrapping || windows.indices.contains(selectedIndex + delta) {
            selectedIndex = (selectedIndex + delta + windows.count) % windows.count
        }
    }

    private func advanceWindowInSelectedApp(by delta: Int) {
        selectedIndex = SwitcherSupport.nextWindowSelectionIndexWithinApp(items: windows, selectedIndex: selectedIndex,
                                                                          delta: delta)
    }

    /// ↑/↓ move by a row and stay put at the edges. A single icon row has no
    /// other row, so there they walk the selected app's windows.
    private func moveSelection(down: Bool) {
        if !preferences.usesIconRow {
            selectedIndex = SwitcherGrid.index(selectedIndex, of: windows.count, columns: grid.columns,
                                               movingDown: down)
        } else if !iconRowLayout.isWrapped {
            advanceWindowInSelectedApp(by: down ? 1 : -1)
        } else if let next = SwitcherSupport.iconRowSelectionIndex(
            after: selectedIndex, items: windows, windowRow: usesWindowRow, columns: iconRowLayout.columns,
            movingDown: down, currentSpaceOnly: preferences.currentSpaceOnly) {
            selectedIndex = next
        }
    }

    // MARK: - Search and titles

    private var selectedItem: SwitcherItem? { windows.indices.contains(selectedIndex) ? windows[selectedIndex] : nil }

    private func search(_ query: String) {
        searchQuery = query
        applySearch()
    }

    private func applySearch() {
        let selected = selectedItem?.id
        windows = SwitcherSupport.searchResults(session.items, query: searchQuery)
        selectedIndex = windows.firstIndex { $0.id == selected } ?? min(selectedIndex, max(0, windows.count - 1))
        layOut()
        resizePanel()
    }

    private func updateTitles(from current: [SwitcherItem]) {
        guard sessionActive else { return }
        let byID = Dictionary(current.map { ($0.id, $0) }) { _, new in new }
        var changed = false
        for (index, item) in session.items.enumerated() {
            guard let updated = byID[item.id], updated.pid == item.pid, updated.windowOwnerPID == item.windowOwnerPID,
                  updated.title != item.title else { continue }
            session.items[index].title = updated.title
            changed = true
        }
        guard changed else { return }
        let previousIDs = windows.map(\.id)
        applySearch()
        if windows.map(\.id) != previousIDs {
            // A stationary pointer may now be over a different document.
            ignoreHoverUntilMoved()
            cancelEdgeHover()
        }
    }

    // MARK: - Closing and quitting

    /// W and Q act on the selected item, which quit protection's own tap cannot
    /// see: it yields the keyboard for the whole session.
    private func perform(_ action: SwitcherLetterAction) {
        if action == .pinSearch {
            isSearchPinned = true
            layOut()
            return resizePanel()
        }
        guard let item = selectedItem else { return }
        let bundleIdentifier = DesktopPort.current.app(item.pid)?.bundleIdentifier
        guard letterConfirmation.confirms(action, itemID: item.id, bundleIdentifier: bundleIdentifier,
                                          screen: { self.placementScreen }) else { return }
        if action == .closeWindow { closeWindow(item) } else { quit(item.pid) }
    }

    /// Closes a window (⌘Tab → W) and keeps the session open, so the app stays
    /// running and the panel moves on to the next window.
    func closeWindow(_ item: SwitcherItem) {
        guard sessionActive, let windowID = item.windowID, windows.contains(where: { $0.id == item.id }),
              session.closingIDs.insert(item.id).inserted else { return }
        let generation = routing { $0.generation }
        WindowActivator.closeWindowIncludingHiddenState(item) { [weak self] didClose in
            guard let self, isCurrent(generation) else { return }
            guard didClose else { return keep([item.id]) }
            checkClosed(item, windowID: windowID, after: [0.18, 0.35, 0.35][...], generation: generation)
        }
    }

    private func checkClosed(_ item: SwitcherItem, windowID: CGWindowID, after delays: ArraySlice<TimeInterval>,
                             generation: UInt64) {
        // Still there after the retries: the app kept it, so it is a
        // normal entry again and the release may raise it.
        guard let delay = delays.first else { return keep([item.id]) }
        DesktopPort.current.after(delay) { [weak self] in
            // Closing can finish after Escape and another shortcut press.
            guard let self, isCurrent(generation) else { return }
            guard session.items.contains(where: { $0.id == item.id }) else { return keep([item.id]) }
            let listed = WindowEnumerator.listWindows(for: item.pid, maximumCount: 64)
            if listed.contains(where: { $0.windowID == windowID }) {
                checkClosed(item, windowID: windowID, after: delays.dropFirst(), generation: generation)
            } else {
                if session.source?.id == item.id { session.sourceWindowID = nil }
                remove([item.id])
            }
        }
    }

    /// Asks an app to quit (⌘Tab → Q) and keeps the session open — mirroring
    /// the system switcher.
    private func quit(_ pid: pid_t) {
        guard let app = DesktopPort.current.app(pid), app.bundleIdentifier != Defaults.finderBundleIdentifier,
              !session.quittingPIDs.contains(pid), DesktopPort.current.quit(pid) else { return }
        session.quittingPIDs.insert(pid)
        // Only what this quit marked is given back; a window W is closing
        // keeps its own mark.
        let marked = Set(session.items.filter { $0.pid == pid }.map(\.id)).subtracting(session.closingIDs)
        session.closingIDs.formUnion(marked)
        let generation = routing { $0.generation }
        DesktopPort.current.after(0.9) { [weak self] in
            guard let self, isCurrent(generation), session.quittingPIDs.contains(pid) else { return }
            if DesktopPort.current.app(pid) == nil {
                appTerminated(pid)
            } else {
                session.quittingPIDs.remove(pid)
                keep(marked)
            }
        }
    }

    /// Watches for terminations while a session is open, so a quit the app
    /// finishes later still updates the grid.
    private func observeTermination(_ generation: UInt64) {
        stopObserving(&terminationObserver, in: NSWorkspace.shared.notificationCenter)
        terminationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let self, isCurrent(generation),
                  let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            appTerminated(app.processIdentifier)
        }
    }

    func appTerminated(_ pid: pid_t) {
        session.quittingPIDs.remove(pid)
        let gone = Set(session.items.filter { $0.pid == pid }.map(\.id))
        if !gone.isEmpty { remove(gone) }
    }

    /// The items stay listed: nothing is closing them any more.
    private func keep(_ ids: Set<String>) {
        session.closingIDs.subtract(ids)
        commitAfterClose()
    }

    private func remove(_ gone: Set<String>) {
        let index = SwitcherSupport.selectionIndex(selectedIndex, in: windows.map(\.id), without: gone)
        session.closingIDs.subtract(gone)
        session.items.removeAll { gone.contains($0.id) }
        guard !session.items.isEmpty else { return endSession() }
        windows.removeAll { gone.contains($0.id) }
        let listed = Set(session.items.compactMap(\.previewWindowID))
        previews = previews.filter { listed.contains($0.key) }
        selectedIndex = index ?? 0
        layOut()
        resizePanel()
        commitAfterClose()
    }

    private func commitAfterClose() {
        guard session.commitsAfterClose, session.closingIDs.isEmpty else { return }
        session.commitsAfterClose = false
        commitSession()
    }

    // MARK: - Ending a session

    /// Activates the current selection. Also used by the panel on click.
    func commitSession() {
        guard sessionActive else { return }
        // A window that was just closed is still listed for a moment; letting
        // go right after must land on what takes its place, never on it.
        guard session.closingIDs.isEmpty else {
            session.commitsAfterClose = true
            return
        }
        let isFrontAppSession = session.scope == .frontmostApp
        if isFrontAppSession {
            guard origin?.environmentStillCurrent?() != false, let item = selectedItem, origin?.lost(item) != true
            else { return abandonSession() }
        }
        // The current app supplied its own session list; the shared inventory can still be behind.
        let known = inventory?.remembered.items ?? []
        let available = isFrontAppSession ? windows : windows.filter { SwitcherWindowSelection.contains($0, in: known) }
        let gone = Set(windows.map(\.id)).subtracting(available.map(\.id))
        let selection = SwitcherSupport.selectionIndex(selectedIndex, in: windows.map(\.id), without: gone).map {
            available[$0]
        }
        let (source, sourceRequest) = commitSource(for: selection)
        // The app that held the keyboard can be the source even without a listed window.
        let frontmostPID = origin?.pid
        let snapshot = session.windowServerSnapshot
        let quickCommit = routing { $0.quickCommit }
        endSession()
        if let selection, routing({ route in
            guard route.beginQuickActivation(of: selection) else { return false }
            // Publish the target and record the switch together. Waiting for the window
            // server and Accessibility to report it would be slower than a flick of the
            // shortcut, exactly when the toggle has to be right.
            WindowUseTracker.shared.recordSwitch(
                to: selection.windowID, pid: selection.pid, from: source.previousWindowID,
                focusPID: isFrontAppSession ? frontmostPID : nil, sourceRequest: sourceRequest)
            return true
        }) {
            WindowActivator.activate(selection, source: source.activation, handoffSourcePID: frontmostPID,
                                     windowServerSnapshot: snapshot)
        }
        guard let quickCommit, let next = routing({ $0.finishQuickCommit(quickCommit) }) else { return }
        guard let selection else { return discard(next.generation) }
        // The physical focus notification can lag behind our own activation.
        origin = SessionOrigin(generation: next.generation, pid: selection.pid,
                               displayScope: SwitcherPanel.displayScope,
                               announcedWindows: .init(spaceRevision: inventory?.spaceRevision ?? 0, waiting: false,
                                                       focusedWindowID: selection.windowID))
        DesktopPort.current.run(.main) { [weak self] in self?.beginSession(next.generation) }
    }

    /// Where the switch leaves from: the session's source, unless it closed
    /// meanwhile or the inventory found the window that really was in front.
    private func commitSource(for selection: SwitcherItem?)
        -> (source: (previousWindowID: CGWindowID?, activation: WindowActivator.Source?),
            request: WindowFocusHistory.Request?) {
        var source = session.source
        var previousWindowID = session.sourceWindowID
        var request: WindowFocusHistory.Request?
        var awaitsDiscovery = false
        if session.scope == .frontmostApp, let original = source, original.windowID != nil, let origin,
           previousWindowID == nil || origin.lost(original) {
            // Closing the source in the panel can focus a sibling while the user chooses the target.
            let focus = WindowUseTracker.shared.frontAppFocus(for: origin.pid, appPID: original.pid).windowID
            source = session.items.first {
                $0.windowID != nil && $0.windowID == focus && $0.pid == original.pid && !origin.lost($0)
            }
            previousWindowID = source?.windowID
        }
        if let origin, let grouped = origin.groupedSource, let selection, selection.pid != grouped.request.pid {
            if let confirmed = grouped.confirmed, !origin.lost(confirmed),
               previousWindowID != nil || confirmed.id != grouped.representative.id {
                source = confirmed
                previousWindowID = confirmed.windowID
            } else if previousWindowID == nil || origin.lost(grouped.representative) {
                source = nil
                previousWindowID = nil
            } else {
                request = grouped.pendingRequest
                awaitsDiscovery = grouped.awaitsDiscovery
            }
        }
        // Staging a guessed window can change the focus the inventory is about to read.
        let activation = source.map {
            WindowActivator.Source(pid: $0.pid, windowID: $0.isFullscreen || awaitsDiscovery ? nil : $0.windowID,
                                   windowOwnerPID: $0.windowOwnerPID, wasFullscreen: $0.isFullscreen)
        }
        return ((previousWindowID, activation), request)
    }

    /// Its windows changed under it. A released press must not stay owned.
    private func abandonSession() {
        routing { $0.dropQuickCommit() }
        endSession()
    }

    private func endSession() {
        guard sessionActive else { return }
        previewUpdates.cancel()
        stopObserving(&terminationObserver, in: NSWorkspace.shared.notificationCenter)
        letterConfirmation.cancel()
        SwitcherAppIconCache.endSession()
        routing {
            $0.sessionIsOpen = false
            $0.replays.invalidate()
        }
        forgetOrigin()
        pendingShow.cancel()
        cancelEdgeHover()
        panel?.hide()
        secureInputHotKeys.releaseActions()
        session = Session()
        windows = []
        previews = [:]
        selectedIndex = 0
        grid = SwitcherGrid()
        iconRowLayout = SwitcherIconRowLayout()
        iconRowPager = SwitcherIconPager()
        searchQuery = ""
        isSearchPinned = false
    }

    // MARK: - Panel

    private func refreshPreviews(of items: [SwitcherItem], generation: UInt64) {
        guard !preferences.simpleMode, isCurrent(generation) else { return }
        // Closing a window or quitting an app drops its thumbnail, and a capture
        // that arrived just before must not put it back.
        previewUpdates.start(for: items, isListed: { [weak self] windowID in
            guard let self, isCurrent(generation) else { return false }
            return session.items.contains { $0.previewWindowID == windowID }
        }, deliver: { [weak self] in self?.previews.merge($0) { _, new in new } })
    }

    private func showPanel() {
        session.hoverAnchor = DesktopPort.current.pointer()
        panel?.show(panelSize, on: placementFrame, hasShadow: !preferences.usesIconRow)
    }

    /// Re-fits the panel after its content changed mid-session.
    private func resizePanel(animated: Bool = true) {
        panel?.resize(panelSize, on: placementFrame, hasShadow: !preferences.usesIconRow, animated: animated)
    }

    private var showsIconRow: Bool { preferences.usesIconRow && !windows.isEmpty }
    private var usesWindowRow: Bool { preferences.usesWindowRow(in: session.scope) }
    /// Whether the main shortcut steps through apps instead of windows.
    private var stepsByApp: Bool { preferences.usesIconRow && !usesWindowRow && session.scope == .allApps }

    private var panelSize: CGSize {
        let size = showsIconRow
            ? iconRowLayout.panelSize(simpleMode: preferences.simpleMode, windowRow: usesWindowRow) : grid.panelSize
        return CGSize(width: size.width, height: size.height + searchTopInset)
    }

    var searchTopInset: CGFloat {
        SwitcherSearchLayout.topInset(query: searchQuery, isPinned: isSearchPinned,
                                      contentPadding: showsIconRow ? SwitcherIconRowLayout.padding
                                          : SwitcherGrid.padding)
    }

    private var placementScreen: NSScreen? {
        SwitcherPanel.screen(for: preferences.screenPlacement, source: session.source)
    }

    private var placementFrame: CGRect {
        session.screenFrame ?? placementScreen?.visibleFrame ?? NSScreen.pointerVisibleFrame
    }

    private func layOut() {
        guard let screen = placementScreen ?? NSScreen.screens.first else { return }
        session.screenFrame = screen.visibleFrame
        grid = .compute(count: max(windows.count, 1), screenVisibleFrame: screen.visibleFrame,
                        maxColumns: preferences.maxColumns, searchTopInset: searchTopInset)
        layOutIconRow()
    }

    private func layOutIconRow() {
        let groups = usesWindowRow ? [] : appGroups(items: windows)
        let iconCount = usesWindowRow ? windows.count : groups.count
        let layout = SwitcherIconRowLayout.compute(
            iconCount: iconCount, selectedWindowCount: groups.first { $0.pid == selectedItem?.pid }?.windowCount ?? 1,
            maximumWindowCount: groups.map(\.windowCount).max() ?? 1, sessionScope: session.scope,
            screenVisibleFrame: placementFrame, showsShortcutHints: preferences.showsShortcutHints,
            tileWidth: usesWindowRow ? SwitcherIconRowLayout.windowTileWidth : SwitcherIconRowLayout.appTileWidth,
            maxColumns: preferences.maxColumns, searchTopInset: searchTopInset)
        if iconRowLayout != layout { iconRowLayout = layout }
        guard let icon = icon(forSelection: selectedIndex) else { return }
        let pager = SwitcherIconPager(count: iconCount, visible: layout.visibleIconCount, first: iconRowPager.first)
            .revealing(icon)
        if iconRowPager != pager { iconRowPager = pager }
    }

    private func appGroups(items: [SwitcherItem]) -> [SwitcherAppGroup] {
        SwitcherSupport.appGroups(items: items, currentSpaceOnly: preferences.currentSpaceOnly)
    }

    /// The icon of an entry, when the panel shows an icon row.
    private func icon(forSelection index: Int) -> Int? {
        guard preferences.usesIconRow, windows.indices.contains(index) else { return nil }
        return usesWindowRow ? index : appGroups(items: windows).firstIndex { $0.pid == windows[index].pid }
    }
}

private extension CGEvent {
    var keyCode: Int64 { getIntegerValueField(.keyboardEventKeycode) }

    /// What the key types, without control characters.
    var printableText: String? {
        var length = 0
        var characters = [UniChar](repeating: 0, count: 16)
        keyboardGetUnicodeString(maxStringLength: characters.count, actualStringLength: &length,
                                 unicodeString: &characters)
        guard length > 0 else { return nil }
        let unprintable = CharacterSet.controlCharacters.union(.newlines)
        return String(String.UnicodeScalarView(
            String(utf16CodeUnits: characters, count: length).unicodeScalars.filter { !unprintable.contains($0) }))
    }
}
