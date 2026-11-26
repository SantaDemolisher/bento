// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Carbon.HIToolbox

@MainActor
final class AutoClickerService: ObservableObject {
    static let shared = AutoClickerService()

    enum State: Equatable {
        case idle, countdown, clicking
    }

    @Published private(set) var state = State.idle
    @Published private(set) var count = 0
    @Published private(set) var status: String?
    @Published private(set) var hotkeyReady = false
    @Published private(set) var shortcutLabel = GlobalShortcut.autoClickerDefault.displayString
    @Published private(set) var countdownSeconds = 0

    private let hotkey = QuickToolHotkey(id: 0x4143_4c4b)
    private var hotkeyHeld = false
    private var tap: CFMachPort?
    private var tapSource: CFRunLoopSource?
    private var clickTask: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []

    private init() {
        hotkey.onPress = { [weak self] in
            guard let self, !self.hotkeyHeld else { return }
            self.hotkeyHeld = true
            self.toggle()
        }
        hotkey.onRelease = { [weak self] in self?.hotkeyHeld = false }
    }

    func syncWithPreferences() {
        let role = GlobalShortcutRole.autoClicker
        let enabled = AppFeature.autoClicker.isAvailable
        if !enabled { stop() }
        hotkeyHeld = false
        guard enabled, let shortcut = role.assignedShortcut(),
              !shortcut.conflictsWithSystemShortcut || SystemShortcutTakeover.isTakenOver(role.storageKey)
        else {
            hotkey.unregister()
            hotkeyReady = false
            return
        }
        shortcutLabel = shortcut.displayString
        hotkeyReady = hotkey.sync(enabled: true, shortcut: shortcut, storageKey: role.storageKey)
    }

    func toggle() {
        if state == .idle { start() } else { stop() }
    }

    func start() {
        guard AppFeature.autoClicker.isAvailable, state == .idle, !ShortcutCapture.isCapturing else { return }
        guard SessionActivity.shared.isActive else { return }
        guard AXIsProcessTrusted(), CGPreflightPostEventAccess() else {
            stop(message: "Allow Accessibility before starting.")
            return
        }
        guard !IsSecureEventInputEnabled() else {
            stop(message: "Leave the secure input field before starting.")
            return
        }
        guard CGPreflightListenEventAccess(), installEscapeTap() else {
            stop(message: "Enable Input Monitoring so Esc can stop a run.")
            return
        }
        let configuration = AutoClickerConfiguration.decode(
            UserDefaults.standard.data(forKey: DefaultsKey.autoClickerConfiguration))
        status = nil
        count = 0
        countdownSeconds = configuration.startDelaySeconds
        state = countdownSeconds > 0 ? .countdown : .clicking
        observeSession()
        clickTask = Task { [weak self] in
            do {
                guard let self else { return }
                while self.countdownSeconds > 0 {
                    try await Task.sleep(for: .seconds(1))
                    try Task.checkCancellation()
                    guard self.canContinue else {
                        self.stop(message: "Clicking stopped because the emergency shortcut was unavailable.")
                        return
                    }
                    self.countdownSeconds -= 1
                }
                try Task.checkCancellation()
                let fixed = configuration.position == .captureOnStart ? CGEvent(source: nil)?.location : nil
                guard configuration.position == .cursor || fixed != nil else {
                    self.stop(message: "The pointer position wasn't available.")
                    return
                }
                self.state = .clicking
                let start = ProcessInfo.processInfo.systemUptime
                while !Task.isCancelled {
                    let elapsed = ProcessInfo.processInfo.systemUptime - start
                    if configuration.limitReached(clicks: self.count, elapsed: elapsed) {
                        self.stop(message: "Click limit reached.")
                        return
                    }
                    guard self.canContinue,
                          let point = fixed ?? CGEvent(source: nil)?.location,
                          Self.post(configuration.click, at: point) else {
                        self.stop(message: "Clicking stopped because input was unavailable.")
                        return
                    }
                    self.count += 1
                    if configuration.limitReached(clicks: self.count, elapsed: elapsed) {
                        self.stop(message: "Click limit reached.")
                        return
                    }
                    let remaining = configuration.timeLimitSeconds == 0
                        ? Double.infinity : Double(configuration.timeLimitSeconds) - elapsed
                    try await Task.sleep(for: .seconds(min(Double(configuration.intervalMS) / 1000, remaining)))
                }
            } catch is CancellationError {
                // stop() already updated the controls.
            } catch {
                self?.stop(message: "Clicking stopped.")
            }
        }
    }

    private var canContinue: Bool {
        AppFeature.autoClicker.isAvailable && SessionActivity.shared.isActive
            && AXIsProcessTrusted() && !IsSecureEventInputEnabled()
            && tap.map { CGEvent.tapIsEnabled(tap: $0) } == true
    }

    func stop(message: String? = nil) {
        clickTask?.cancel()
        clickTask = nil
        if let tapSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), tapSource, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        tapSource = nil
        tap = nil
        for observer in observers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observers.removeAll()
        countdownSeconds = 0
        state = .idle
        status = message
    }

    private func installEscapeTap() -> Bool {
        let callback: CGEventTapCallBack = { _, type, event, _ in
            let key = type == .keyDown ? event.getIntegerValueField(.keyboardEventKeycode) : 0
            if let reason = AutoClickerEmergencyStop(event: type, keyCode: key) {
                // Cancel future clicks here and invalidate the port after its callback returns.
                MainActor.assumeIsolated { AutoClickerService.shared.handleEmergencyStop(reason) }
            }
            return Unmanaged.passUnretained(event)
        }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                          options: .listenOnly,
                                          eventsOfInterest: 1 << CGEventType.keyDown.rawValue,
                                          callback: callback, userInfo: nil),
              let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else { return false }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        self.tapSource = source
        return CGEvent.tapIsEnabled(tap: tap)
    }

    private func handleEmergencyStop(_ reason: AutoClickerEmergencyStop) {
        clickTask?.cancel()
        guard let tap else { return }
        DispatchQueue.main.async { [weak self] in
            guard self?.tap === tap else { return }
            self?.stop(message: reason.message)
        }
    }

    private func observeSession() {
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.stop(message: "Clicking stopped when the session changed.")
                }
            })
        }
    }

    private static func post(_ click: AutoClickerConfiguration.Click, at point: CGPoint) -> Bool {
        let types: (CGEventType, CGEventType, CGMouseButton)
        switch click {
        case .left, .double: types = (.leftMouseDown, .leftMouseUp, .left)
        case .right: types = (.rightMouseDown, .rightMouseUp, .right)
        case .middle: types = (.otherMouseDown, .otherMouseUp, .center)
        }
        let clicks = click == .double ? 2 : 1
        for number in 1...clicks {
            guard let down = CGEvent(mouseEventSource: nil, mouseType: types.0, mouseCursorPosition: point, mouseButton: types.2),
                  let up = CGEvent(mouseEventSource: nil, mouseType: types.1, mouseCursorPosition: point, mouseButton: types.2)
            else { return false }
            for event in [down, up] {
                event.setIntegerValueField(.mouseEventClickState, value: Int64(number))
                event.post(tap: .cghidEventTap)
            }
        }
        return true
    }
}
