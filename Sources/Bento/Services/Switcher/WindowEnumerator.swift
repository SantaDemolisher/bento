// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import ApplicationServices
import CoreGraphics

/// One row of a window server list. Fields the server left out stay nil.
struct WindowServerWindow {
    let id: CGWindowID?
    let ownerPID: pid_t?
    let layer: Int?
    let alpha: Double?
    let isOnScreen: Bool
    let title: String
    let frame: CGRect?

    init(_ info: [String: Any]) {
        func number(_ key: CFString) -> NSNumber? { info[key as String] as? NSNumber }
        id = number(kCGWindowNumber)?.uint32Value
        ownerPID = number(kCGWindowOwnerPID)?.int32Value
        layer = number(kCGWindowLayer)?.intValue
        alpha = number(kCGWindowAlpha)?.doubleValue
        isOnScreen = number(kCGWindowIsOnscreen)?.boolValue ?? false
        title = info[kCGWindowName as String] as? String ?? ""
        frame = (info[kCGWindowBounds as String] as? [String: Any]).flatMap {
            CGRect(dictionaryRepresentation: $0 as CFDictionary)
        }
    }

    static func onScreen() -> [WindowServerWindow] {
        DesktopPort.current.windows([.optionOnScreenOnly, .excludeDesktopElements])
    }
}

/// Builds the list of switchable windows from the window server and
/// Accessibility.
enum WindowEnumerator {
    struct WindowList {
        var items: [SwitcherItem] = []
        /// Unfiltered source context keeps activation and panel placement tied
        /// to the foreground window even when it belongs to another display.
        var sourceItems: [SwitcherItem] = []
        var activationSnapshot: SwitcherWindowServerSnapshot?
        var capturedVisibleSpaces: Set<UInt64>?
        var bundleIdentifiers: [pid_t: String] = [:]
        var nativeFullscreenWindowIDs: Set<CGWindowID> = []
        var observedWindowIDs: Set<CGWindowID> = []
        var rejectedWindowIDs: Set<CGWindowID> = []
        var focusedWindowIDsByOwner: [pid_t: CGWindowID] = [:]
        var accessibilityElements: [CGWindowID: AXUIElement] = [:]
    }

    struct AppSnapshot: Sendable {
        let pid: pid_t
        var bundleIdentifier: String?
        var localizedName: String?
        var isRegular = true
        var isHidden = false
        var bundlePath: String?
        var executablePath: String?
    }

    struct Snapshot: Sendable {
        let accessibilityGranted: Bool
        var runningApps: [AppSnapshot]
        var ownWindowTitles: [CGWindowID: String] = [:]
        var screenFrames: [CGRect] = []
        var displayIDsByUUID: [String: CGDirectDisplayID] = [:]

        func fillsScreen(_ frame: CGRect?) -> Bool {
            guard let frame else { return false }
            return screenFrames.contains { abs(frame.width - $0.width) <= 2 && abs(frame.height - $0.height) <= 2 }
        }

        /// The first window of an embedded process has no remembered item identifying its host yet.
        func appPID(forWindowOwner owner: pid_t) -> pid_t? {
            guard let app = runningApps.first(where: { $0.pid == owner }) ?? DesktopPort.current.app(owner)
            else { return nil }
            return app.isRegular ? owner : EmbeddedHosts(runningApps).pid(for: app)
        }
    }

    /// Finds the regular app that contains an accessory helper's bundle.
    struct EmbeddedHosts {
        private let hosts: [(pid: pid_t, prefix: String)]

        init(_ apps: [AppSnapshot]) {
            hosts = apps.filter { $0.isRegular && $0.pid > 0 }.compactMap { app in
                app.bundlePath.map { (app.pid, URL(fileURLWithPath: $0).standardizedFileURL.path + "/") }
            }
        }

        func pid(for helper: AppSnapshot) -> pid_t? {
            guard let path = helper.bundlePath.map({ URL(fileURLWithPath: $0).standardizedFileURL.path })
            else { return nil }
            return hosts.filter { path.hasPrefix($0.prefix) }.max { $0.prefix.count < $1.prefix.count }?.pid
        }
    }

    static func ownWindowID(for window: NSWindow) -> CGWindowID? {
        guard window.styleMask.contains(.titled), window.canBecomeKey,
              window.isVisible || window.isMiniaturized else { return nil }
        let number = window.windowNumber
        return number > 0 ? CGWindowID(exactly: number) : nil
    }

    /// Copies all AppKit-owned enumeration inputs into values that can safely
    /// cross to the serial enumeration queue.
    static func snapshot(includingRunningApps: Bool = true) -> Snapshot {
        dispatchPrecondition(condition: .onQueue(.main))
        let ownWindows = NSApp.windows.compactMap { window in
            ownWindowID(for: window).map { ($0, window.title.isEmpty ? AppInfo.name : window.title) }
        }
        return Snapshot(accessibilityGranted: AccessibilityPort.current.isGranted(),
                        runningApps: includingRunningApps ? DesktopPort.current.runningApps() : [],
                        ownWindowTitles: Dictionary(ownWindows) { first, _ in first },
                        screenFrames: NSScreen.screens.map(\.frame),
                        displayIDsByUUID: SpaceWindowBridge.displayIDsByUUID())
    }

    // MARK: - Lists

    /// Every window and app the switcher could offer, before its settings
    /// narrow the list for one session.
    static func rememberSwitcherWindows(snapshot: Snapshot, filterPID: pid_t? = nil, forFrontAppSession: Bool = false,
                                        isCancelled: @escaping () -> Bool) -> WindowList {
        WindowWalk(snapshot: snapshot, filterPID: filterPID, windowlessApps: .all,
                   forFrontAppSession: forFrontAppSession, isCancelled: isCancelled).list()
    }

    /// The Command Bar shares the window walk and its settings, except that an
    /// app hidden from ⌘Tab must remain searchable there.
    static func listWindowsForCommandBar(snapshot: Snapshot) -> [SwitcherItem] {
        let preferences = SwitcherPreferences.current
        let list = WindowWalk(snapshot: snapshot, windowlessApps: preferences.windowlessApps,
                              currentSpaceOnly: preferences.currentSpaceOnly).list()
        return SwitcherWindowSelection.arrange(list.items, frontToBack: list.items.compactMap(\.windowID)).items
    }

    /// Dock Preview has its own scope; Dock click actions keep the default
    /// all-desktop list and never inherit either preview or switcher settings.
    static func listWindowsForDockPreview(for pid: pid_t, maximumCount: Int = 12) -> [SwitcherItem] {
        listWindows(for: pid, maximumCount: maximumCount,
                    currentSpaceOnly: UserDefaults.standard.bool(forKey: DefaultsKey.dockPreviewCurrentSpaceOnly))
    }

    /// A desktop can change after enumeration, including between pinned refreshes.
    static func dockPreviewMayActivate(_ item: SwitcherItem) -> Bool {
        guard UserDefaults.standard.bool(forKey: DefaultsKey.dockPreviewCurrentSpaceOnly),
              let windowID = item.windowID else { return true }
        return !SpaceWindowBridge.isParkedOnHiddenSpace(windowID)
    }

    /// The snapshot must be taken on main before a caller moves this walk off-main.
    static func listWindows(for pid: pid_t, maximumCount: Int = 12, currentSpaceOnly: Bool = false,
                            snapshot: Snapshot = snapshot()) -> [SwitcherItem] {
        // An entry for the app itself belongs to the switcher alone.
        let list = WindowWalk(snapshot: snapshot, filterPID: pid, windowlessApps: .off,
                              currentSpaceOnly: currentSpaceOnly).list()
        return Array(list.items.prefix(maximumCount))
    }

    /// Orders windows by how recently the user used them, so the entry next to
    /// the current one is the window they came from — another app's window, or
    /// another window of the same app, whichever was really used last.
    static func orderByUse(_ windows: [SwitcherItem], frontToBack: [CGWindowID]) -> [SwitcherItem] {
        let entries = windows.map { WindowUseOrder.Entry(windowID: $0.windowID, pid: $0.pid) }
        return WindowUseTracker.shared.order(entries, frontToBack: frontToBack).map { windows[$0] }
    }

    static func frameIsSwitchable(_ frame: CGRect) -> Bool { frame.width >= 80 && frame.height >= 60 }
}

extension WindowEnumerator.AppSnapshot {
    init?(_ app: NSRunningApplication) {
        guard !app.isTerminated else { return nil }
        self.init(pid: app.processIdentifier, bundleIdentifier: app.bundleIdentifier, localizedName: app.localizedName,
                  isRegular: app.activationPolicy == .regular, isHidden: app.isHidden,
                  bundlePath: app.bundleURL?.path, executablePath: app.executableURL?.path)
    }

    /// Programs hosted by a compatibility layer (bottles) run in bare loader
    /// processes: no bundle, sometimes not even a regular activation policy,
    /// and Accessibility describes their windows with no standard subrole.
    var isCompatibilityLayer: Bool {
        SwitcherSupport.isCompatibilityLayerApp(bundleIdentifier: bundleIdentifier, executablePath: executablePath,
                                                localizedName: localizedName)
    }
}
