// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import SwiftUI

/// Everything the island asks of macOS that a test has to answer for it.
///
/// One line per closure: Tests/generate_sources.py reads them to put the
/// system calls back into the bodies older suites still copy.
struct NotchPort {
    /// Replaced in tests.
    static var current = NotchPort()

    // Time. Work items and timers keep their own cancellation.
    var now = { Date() }
    var uptime = { ProcessInfo.processInfo.systemUptime }
    var mediaTime = { CACurrentMediaTime() }
    var after: (TimeInterval, DispatchWorkItem) -> Void = {
        DispatchQueue.main.asyncAfter(deadline: .now() + $0, execute: $1)
    }
    var soon: (DispatchWorkItem) -> Void = { DispatchQueue.main.async(execute: $0) }
    var start: (Timer) -> Void = { RunLoop.main.add($0, forMode: .common) }

    // The pointer and the keyboard.
    var pointer = { NSEvent.mouseLocation }
    var buttons = { NSEvent.pressedMouseButtons }
    var globalMonitor: (NSEvent.EventTypeMask, @escaping (NSEvent) -> Void) -> Any? = NSEvent.addGlobalMonitorForEvents
    var localMonitor: (NSEvent.EventTypeMask, @escaping (NSEvent) -> NSEvent?) -> Any?
        = NSEvent.addLocalMonitorForEvents
    var removeMonitor: (Any) -> Void = NSEvent.removeMonitor
    var haptic = { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default) }

    // Displays and what covers them.
    var screens = { NSScreen.screens }
    var menuBarScreen = { NSScreen.withMenuBar }
    var screenUnderPointer = { NSScreen.withMouse }
    var separateSpaces = { NSScreen.screensHaveSeparateSpaces }
    var isBuiltIn: (CGDirectDisplayID) -> Bool = { CGDisplayIsBuiltin($0) != 0 }
    var topology = { SpaceWindowBridge.topology() }
    var coveredDisplays = { NotchAppFullscreen.coveredDisplays() }
    var onScreenWindows = { NotchAppFullscreen.onScreenWindows() }
    var overviewIsVisible: (CGRect) -> Bool = NotchFrameProbe.overviewIsVisible
    var serverAnimates: (NotchFrameProbe, NSWindow.Level, CGRect) -> Bool = {
        $0.serverAnimatesFrames(level: $1, screen: $2)
    }

    // The person's settings and other apps.
    var reduceMotion = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    var trusted = { AXIsProcessTrusted() }
    var onConsole = { SessionActivity.shared.isActive }
    var locked = { (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false }
    var workspaceCenter = { NSWorkspace.shared.notificationCenter }
    var distributedCenter: () -> NotificationCenter = { DistributedNotificationCenter.default() }
    var frontmostPID = { NSWorkspace.shared.frontmostApplication?.processIdentifier }
    var frontmostBundleID = { NSWorkspace.shared.frontmostApplication?.bundleIdentifier }
    var menuBarOwner = {
        NSWorkspace.shared.menuBarOwningApplication?.processIdentifier ?? (NSApp.isActive ? getpid() : nil)
    }
    /// Reads another app's menus, which can hang with that app; answers on main.
    var measureMenus: (pid_t, NotchGeometry, CGFloat, Int, @escaping (CGFloat?) -> Void) -> Void = measureMenusAside
    var isOverStatusItem: (NSPoint) -> Bool = { (NSApp.delegate as? AppDelegate)?.isOverStatusItem($0) == true }
    var assistiveKeyboardOwns: (NSPoint) -> Bool = AssistiveKeyboard.ownsCocoaPoint
    var inputWindowOwns: (NSPoint) -> Bool = TextInputWindows.ownsCocoaPoint

    // Windows, and what is drawn in them.
    var makePanel: (CGRect) -> NotchPanel = {
        NotchPanel(contentRect: $0, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    }
    var makeOverlaySpace: () -> NotchOverlaySpace? = { NotchOverlaySpace() }
    /// Its delegate hears when the motion ends, which an unseen window never plays out.
    var play: (CAAnimation, CALayer, String) -> Void = { $1.add($0, forKey: $2) }
    var content: (AnyView) -> AnyView = { $0 }

    private static let menuQueue = DispatchQueue(label: "com.sachinmitra.bento.notch-menu-space", qos: .utility)

    private static func measureMenusAside(pid: pid_t, geometry: NotchGeometry, primaryTop: CGFloat, ownWindow: Int,
                                          answer: @escaping (CGFloat?) -> Void) {
        menuQueue.async {
            let room = NotchMenuBarSpace.measure(pid: pid, geometry: geometry, primaryTop: primaryTop,
                                                 ownWindow: ownWindow)
            DispatchQueue.main.async { answer(room) }
        }
    }
}

/// The delays the island is waiting out, one of each kind.
final class NotchWaits {
    enum Wait { case nextMascotVisit, mascotBridge, mascotReaction }

    private var pending: [Wait: DispatchWorkItem] = [:]

    /// Takes the place of an earlier wait of the same kind.
    func start(_ wait: Wait, after delay: TimeInterval, _ work: @escaping () -> Void) {
        cancel(wait)
        let item = DispatchWorkItem { [weak self] in
            self?.pending[wait] = nil
            work()
        }
        pending[wait] = item
        NotchPort.current.after(delay, item)
    }

    func cancel(_ wait: Wait) { pending.removeValue(forKey: wait)?.cancel() }
    func isPending(_ wait: Wait) -> Bool { pending[wait] != nil }
}
