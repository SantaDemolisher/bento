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

    private let hotkey = QuickToolHotkey(id: 0x4143_4c4b)
    private var hotkeyHeld = false
    private var tap: CFMachPort?
    private var tapSource: CFRunLoopSource?
    private var clickTask: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []

    static let shortcut = GlobalShortcut(keyCode: Int64(kVK_ANSI_K),
                                         modifiers: [.command, .option, .control])

    private init() {
        hotkey.onPress = { [weak self] in
            guard let self, !self.hotkeyHeld else { return }
            self.hotkeyHeld = true
            self.toggle()
        }
        hotkey.onRelease = { [weak self] in self?.hotkeyHeld = false }
    }

    var shortcutLabel: String { Self.shortcut.displayString }

    func syncWithPreferences() {
        let enabled = AppFeature.autoClicker.isAvailable
        if !enabled { stop() }
        hotkeyHeld = false
        hotkeyReady = enabled && hotkey.sync(enabled: true, shortcut: Self.shortcut,
                                             storageKey: DefaultsKey.autoClickerHotkey)
        if !enabled { hotkey.unregister() }
    }

    func toggle() {
        if state == .idle { start() } else { stop() }
    }

    func start() {
        guard AppFeature.autoClicker.isAvailable, state == .idle, !ShortcutCapture.isCapturing else { return }
        guard AXIsProcessTrusted(), CGPreflightPostEventAccess(), installEscapeTap() else {
            status = "Allow Accessibility and Input Monitoring before starting."
            return
        }
        let configuration = AutoClickerConfiguration.decode(
            UserDefaults.standard.data(forKey: DefaultsKey.autoClickerConfiguration))
        let fixed = configuration.position == .captureOnStart ? CGEvent(source: nil)?.location : nil
        guard configuration.position == .cursor || fixed != nil else {
            stop(message: "The pointer position wasn't available.")
            return
        }
        status = nil
        count = 0
        state = configuration.startDelaySeconds > 0 ? .countdown : .clicking
        observeSession()
        clickTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(configuration.startDelaySeconds))
                guard let self, !Task.isCancelled else { return }
                self.state = .clicking
                let start = ProcessInfo.processInfo.systemUptime
                while !Task.isCancelled {
                    let elapsed = ProcessInfo.processInfo.systemUptime - start
                    if configuration.limitReached(clicks: self.count, elapsed: elapsed) {
                        self.stop(message: "Click limit reached.")
                        return
                    }
                    guard AppFeature.autoClicker.isAvailable, AXIsProcessTrusted(),
                          let tap = self.tap, CGEvent.tapIsEnabled(tap: tap),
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

    func stop(message: String? = nil) {
        clickTask?.cancel()
        clickTask = nil
        if let tapSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), tapSource, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        tapSource = nil
        tap = nil
        for observer in observers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observers.removeAll()
        state = .idle
        status = message
    }

    private func installEscapeTap() -> Bool {
        let callback: CGEventTapCallBack = { _, type, event, _ in
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput
                || (type == .keyDown && event.getIntegerValueField(.keyboardEventKeycode) == kVK_Escape) {
                Task { @MainActor in AutoClickerService.shared.stop(message: "Emergency stop.") }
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

    private func observeSession() {
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { _ in
                Task { @MainActor in AutoClickerService.shared.stop(message: "Clicking stopped when the session changed.") }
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
