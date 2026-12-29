// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Combine
import CoreGraphics
import UniformTypeIdentifiers

/// Turns the Back and Forward side buttons into the front app's Back and
/// Forward menu commands (see `MouseNavigationKeys`). Apps that handle the
/// buttons themselves get the untouched events, and an app with neither
/// command gets its click back. Requires Accessibility.
final class MouseNavigationService: ObservableObject {
    static let shared = MouseNavigationService()

    @Published private(set) var isRunning = false

    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    /// Buttons whose current Down this tap swallowed.
    private var consumedButtons: Set<Int64> = []
    private var keyboardObserver: NSObjectProtocol?
    /// Resolved outside the tap callback so its hot path only reads memory.
    private var webURLHandlers: Set<String> = []
    private var webHandlerObservers: [NSObjectProtocol] = []
    private var webHandlerRefreshWork: DispatchWorkItem?
    private var webHandlerRefreshGeneration = 0

    private init() {
        // A tap owned by a switched-away login session stalls input.
        SessionActivity.shared.onChange { [weak self] _ in
            self?.syncWithPreferences()
        }
    }

    func syncWithPreferences() {
        let wanted = AppFeature.mouseNavigation.isAvailable
            && UserDefaults.standard.bool(forKey: DefaultsKey.mouseNavigationEnabled)
        if SessionActivitySupport.tapShouldRun(
            featureWanted: wanted,
            accessibilityGranted: AXIsProcessTrusted(),
            sessionIsActive: SessionActivity.shared.isActive
        ) {
            start()
        } else {
            stop()
        }
    }

    func suspend() { stop() }

    private func start() {
        guard tap == nil else {
            isRunning = true
            return
        }
        webURLHandlers = Self.registeredWebURLHandlers()
        let mask = CGEventMask(1 << CGEventType.otherMouseDown.rawValue)
            | CGEventMask(1 << CGEventType.otherMouseUp.rawValue)
            | CGEventMask(1 << CGEventType.otherMouseDragged.rawValue)
        guard let tap = CGEvent.tapCreate(
            tap: .cghidEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, userInfo in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                let service = Unmanaged<MouseNavigationService>.fromOpaque(userInfo).takeUnretainedValue()
                return service.handle(type: type, event: event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            webURLHandlers.removeAll()
            isRunning = false
            return
        }

        self.tap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        observeWebHandlerChanges()
        MouseNavigationKeys.refresh()
        keyboardObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
            object: nil,
            queue: .main
        ) { _ in MouseNavigationKeys.refresh() }
        isRunning = true
    }

    private func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        }
        if let tap {
            CFMachPortInvalidate(tap)
        }
        if let keyboardObserver {
            DistributedNotificationCenter.default().removeObserver(keyboardObserver)
        }
        keyboardObserver = nil
        webHandlerRefreshGeneration += 1
        webHandlerRefreshWork?.cancel()
        webHandlerRefreshWork = nil
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        for observer in webHandlerObservers { workspaceCenter.removeObserver(observer) }
        webHandlerObservers.removeAll()
        MouseNavigationKeys.reset()
        webURLHandlers.removeAll()
        tap = nil
        runLoopSource = nil
        consumedButtons.removeAll()
        isRunning = false
    }

    private func observeWebHandlerChanges() {
        let center = NSWorkspace.shared.notificationCenter
        let names: [Notification.Name] = [
            NSWorkspace.didLaunchApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification,
            NSWorkspace.didActivateApplicationNotification,
            NSWorkspace.didMountNotification,
            NSWorkspace.didUnmountNotification,
        ]
        webHandlerObservers = names.map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                let activatedPID = (notification.userInfo?[NSWorkspace.applicationUserInfoKey]
                    as? NSRunningApplication)?.processIdentifier
                guard MouseNavigationSupport.shouldRefreshWebHandlers(
                    isApplicationActivation: notification.name
                        == NSWorkspace.didActivateApplicationNotification,
                    activatedPID: activatedPID,
                    ownPID: ProcessInfo.processInfo.processIdentifier
                ) else { return }
                self?.scheduleWebHandlerRefresh()
            }
        }
    }

    private func scheduleWebHandlerRefresh() {
        webHandlerRefreshGeneration += 1
        let generation = webHandlerRefreshGeneration
        webHandlerRefreshWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.tap != nil,
                  self.webHandlerRefreshGeneration == generation else { return }
            self.webHandlerRefreshWork = nil
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let handlers = MouseNavigationService.registeredWebURLHandlers()
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.tap != nil,
                          self.webHandlerRefreshGeneration == generation else { return }
                    self.webURLHandlers = handlers
                }
            }
        }
        webHandlerRefreshWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            let wanted = AppFeature.mouseNavigation.isAvailable
                && UserDefaults.standard.bool(forKey: DefaultsKey.mouseNavigationEnabled)
            let shouldRearm = SessionActivitySupport.tapShouldRun(
                featureWanted: wanted,
                accessibilityGranted: AXIsProcessTrusted(),
                sessionIsActive: SessionActivity.shared.isActive
            )
            if shouldRearm, let tap {
                CGEvent.tapEnable(tap: tap, enable: true)
            } else {
                // Never invalidate the port from its own callback.
                DispatchQueue.main.async { [weak self] in
                    self?.stop()
                    self?.syncWithPreferences()
                }
            }
            return Unmanaged.passUnretained(event)
        }
        return handleButton(type: type, event: event)
    }

    private func handleButton(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let buttonNumber = event.getIntegerValueField(.mouseEventButtonNumber)
        guard type == .otherMouseDown || type == .otherMouseUp || type == .otherMouseDragged,
              let direction = MouseNavigationSupport.direction(forButtonNumber: buttonNumber) else {
            return Unmanaged.passUnretained(event)
        }

        // The rest of the gesture follows its Down.
        guard type == .otherMouseDown else {
            let consumed = type == .otherMouseUp
                ? consumedButtons.remove(buttonNumber) != nil : consumedButtons.contains(buttonNumber)
            return consumed ? nil : Unmanaged.passUnretained(event)
        }

        consumedButtons.remove(buttonNumber)
        // Give mapped buttons and ones being recorded to their session taps.
        if RadialMenuSupport.claimsMouseButton(buttonNumber)
            || MouseButtonShortcutSupport.claimsButton(buttonNumber)
            || MouseButtonShortcutService.isCaptureActive {
            return Unmanaged.passUnretained(event)
        }

        // Native side-button handlers, our Settings window and apps on the
        // exception list receive the original click.
        let frontmost = NSWorkspace.shared.frontmostApplication
        if frontmost?.processIdentifier == ProcessInfo.processInfo.processIdentifier
            || MouseNavigationSupport.shouldPassThrough(bundleIdentifier: frontmost?.bundleIdentifier,
                                                        webURLHandlers: webURLHandlers)
            || MouseAppExceptions.shared.excludesActionTarget(.navigation, at: event.location) {
            return Unmanaged.passUnretained(event)
        }
        consumedButtons.insert(buttonNumber)
        // Kept in case the click is handed back.
        let pressedOn = FocusFollowsMouseService.receivingWindow(at: event.location)
        let press = event.copy().map {
            SwallowedPress(down: $0, appPID: frontmost?.processIdentifier, windowID: pressedOn)
        }
        // AX menu traversal runs outside the event-tap callback.
        DispatchQueue.main.async { [weak self] in
            self?.perform(direction, press: press)
        }
        return nil
    }

    private static func registeredWebURLHandlers() -> Set<String> {
        guard let url = URL(string: "https://example.invalid") else { return [] }
        let urlHandlers = Set(NSWorkspace.shared.urlsForApplications(toOpen: url).compactMap {
            Bundle(url: $0)?.bundleIdentifier
        })
        let documentHandlers = Set(NSWorkspace.shared.urlsForApplications(toOpen: UTType.html).compactMap {
            Bundle(url: $0)?.bundleIdentifier
        })
        return MouseNavigationSupport.nativeWebHandlers(
            urlHandlers: urlHandlers, documentHandlers: documentHandlers)
    }

    private enum MenuPressOutcome {
        case pressed
        case pressFailed(MouseNavigationKeys.Shortcut)
        case missed(MouseNavigationMenuMiss)
    }

    /// A swallowed side-button Down, the front app and the window it hit.
    private struct SwallowedPress {
        let down: CGEvent
        let appPID: pid_t?
        let windowID: CGWindowID?
    }

    /// Matches per candidate shortcut, most likely first.
    private struct MenuSearch {
        let shortcuts: [MouseNavigationKeys.Shortcut]
        var visited = 0
        /// Per shortcut, the first item carrying it that read enabled.
        var enabledMatches: [AXUIElement?]
        /// Per shortcut, every item carrying it that read disabled.
        var disabledMatches: [[AXUIElement]]
        /// False once a question timed out or the cap cut the search short.
        var answeredInFull = true

        init(shortcuts: [MouseNavigationKeys.Shortcut]) {
            self.shortcuts = shortcuts
            enabledMatches = Array(repeating: nil, count: shortcuts.count)
            disabledMatches = Array(repeating: [], count: shortcuts.count)
        }

        /// An enabled item under the most likely shortcut cannot be beaten.
        var isSettled: Bool { enabledMatches.isEmpty || enabledMatches[0] != nil }
    }

    private func perform(_ direction: MouseNavigationDirection, press: SwallowedPress?) {
        // Drop the click if another app came forward since the press.
        let app = NSWorkspace.shared.frontmostApplication
        if let pressedFor = press?.appPID, app?.processIdentifier != pressedFor { return }
        switch pressMenuItem(shortcuts: MouseNavigationKeys.candidates(for: direction), in: app) {
        case .pressed:
            return
        case .pressFailed(let shortcut):
            postCommand(shortcut)
        case .missed(let miss):
            // Never post the shortcut blindly: the same keys are editing
            // commands in some apps.
            guard let press, let app, let pointer = CGEvent(source: nil)?.location,
                  MouseNavigationSupport.returnsClick(
                      miss: miss,
                      appStillInFront: NSWorkspace.shared.frontmostApplication?.processIdentifier
                          == app.processIdentifier,
                      pressedOverApp: press.windowID.flatMap(WindowServerSupport.ownerProcessID(ofWindowID:))
                          == app.processIdentifier,
                      pointerOverApp: Self.receivingProcess(at: pointer) == app.processIdentifier)
            else { return }
            handBack(press, at: pointer)
        }
    }

    /// Presses the app's own menu item; posting the shortcut is only a
    /// fallback for an enabled item that refuses AXPress.
    private func pressMenuItem(shortcuts: [MouseNavigationKeys.Shortcut],
                               in app: NSRunningApplication?) -> MenuPressOutcome {
        guard let app else { return .missed(.unanswered) }
        let application = AXUIElementCreateApplication(app.processIdentifier)
        // A busy app must not hold the main thread for AX's default timeout.
        AXUIElementSetMessagingTimeout(application, 0.35)
        var search = MenuSearch(shortcuts: shortcuts)
        if let menuBar: AXUIElement = attribute(kAXMenuBarAttribute, from: application, search: &search) {
            findMenuItems(in: menuBar, depth: 0, search: &search)
        }
        guard let target = MouseNavigationSupport.itemToPress(enabled: search.enabledMatches,
                                                              disabled: search.disabledMatches,
                                                              searchedInFull: search.answeredInFull) else {
            return .missed(MouseNavigationSupport.miss(
                sawDisabledItem: search.disabledMatches.contains { !$0.isEmpty },
                answeredInFull: search.answeredInFull))
        }
        guard AXUIElementPerformAction(target.item, kAXPressAction as CFString) == .success else {
            return target.readEnabled ? .pressFailed(shortcuts[target.shortcut]) : .missed(.disabled)
        }
        return .pressed
    }

    private func findMenuItems(in element: AXUIElement, depth: Int, search: inout MenuSearch) {
        // Depth 3 is a direct item of a top-level menu, where Back and Forward
        // live; the same keys in submenus are editing commands.
        guard depth <= 3, !search.isSettled else { return }
        guard search.visited < 600 else {
            search.answeredInFull = false
            return
        }
        search.visited += 1
        AXUIElementSetMessagingTimeout(element, 0.35)

        let command: String? = attribute(kAXMenuItemCmdCharAttribute, from: element, search: &search)
        let modifiers: NSNumber? = attribute(kAXMenuItemCmdModifiersAttribute, from: element, search: &search)
        let enabled: NSNumber? = attribute(kAXEnabledAttribute, from: element, search: &search)
        for (index, shortcut) in search.shortcuts.enumerated()
        where MouseNavigationSupport.matchesCommand(menuCharacter: command,
                                                    menuModifiers: modifiers?.uint32Value,
                                                    character: shortcut.character,
                                                    modifiers: shortcut.menuModifiers) {
            if enabled?.boolValue != false {
                if search.enabledMatches[index] == nil { search.enabledMatches[index] = element }
            } else {
                search.disabledMatches[index].append(element)
            }
        }

        guard depth < 3 else { return }
        let children: [AXUIElement] = attribute(kAXChildrenAttribute, from: element, search: &search) ?? []
        for child in children {
            findMenuItems(in: child, depth: depth + 1, search: &search)
        }
    }

    private func attribute<T>(_ name: String, from element: AXUIElement, search: inout MenuSearch) -> T? {
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, name as CFString, &value)
        // Anything but a value or a plain "none" leaves the search incomplete.
        switch error {
        case .success, .noValue, .attributeUnsupported: break
        default: search.answeredInFull = false
        }
        guard error == .success else { return nil }
        return value as? T
    }

    private static func receivingProcess(at point: CGPoint) -> pid_t? {
        FocusFollowsMouseService.receivingWindow(at: point)
            .flatMap(WindowServerSupport.ownerProcessID(ofWindowID:))
    }

    /// Replays a swallowed side click as a whole click at the current pointer
    /// (a hold cannot be detected once swallowed); the real release that
    /// follows is swallowed with the rest of the gesture.
    private func handBack(_ press: SwallowedPress, at pointer: CGPoint) {
        let down = press.down
        down.location = pointer
        down.timestamp = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        guard let up = down.copy() else { return }
        up.type = .otherMouseUp
        down.post(tap: .cgSessionEventTap)
        up.post(tap: .cgSessionEventTap)
    }

    private func postCommand(_ shortcut: MouseNavigationKeys.Shortcut) {
        guard let stroke = MouseNavigationKeys.keyStroke(for: shortcut.character) else { return }
        let source = CGEventSource(stateID: .hidSystemState)
        guard let down = CGEvent(keyboardEventSource: source,
                                 virtualKey: stroke.keyCode,
                                 keyDown: true),
              let up = CGEvent(keyboardEventSource: source,
                               virtualKey: stroke.keyCode,
                               keyDown: false) else { return }
        // No keyboardSetUnicodeString: it breaks key-equivalent dispatch.
        let flags: CGEventFlags = stroke.needsShift ? [.maskCommand, .maskShift] : .maskCommand
        down.flags = flags
        up.flags = CGEventSource.flagsState(.hidSystemState)
        down.post(tap: .cgSessionEventTap)
        up.post(tap: .cgSessionEventTap)
    }
}
