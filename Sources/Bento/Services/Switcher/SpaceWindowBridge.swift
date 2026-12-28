// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit

/// Window-server queries and requests around Spaces, window tags and focus.
enum SpaceWindowBridge {
    static func allWindowIDs() -> Set<CGWindowID>? {
        guard let list = DesktopPort.current.windowIDs(), CFArrayGetCount(list) > 0 else { return nil }
        var ids: Set<CGWindowID> = []
        for index in 0..<CFArrayGetCount(list) {
            guard let id = CGWindowID(exactly: UInt(bitPattern: CFArrayGetValueAtIndex(list, index))),
                  id != kCGNullWindowID else { return nil }
            ids.insert(id)
        }
        return ids
    }

    /// Unlike on-screen visibility, ordering survives a move to another desktop.
    static func isWindowOrderedIn(_ windowID: CGWindowID) -> Bool? { DesktopPort.current.isOrderedIn(windowID) }

    // MARK: - Space membership

    /// Whether `spaces(of:)` can actually answer in this session.
    static var canResolveSpaces: Bool { DesktopPort.current.canResolveSpaces }

    /// Every Space (user desktops and fullscreen Spaces alike) containing the
    /// window. Empty for leftover surfaces, and when the query is unavailable.
    static func spaces(of windowID: CGWindowID) -> [UInt64] { resolvedSpaces(of: windowID) ?? [] }

    /// An empty answer confirms a surface belongs to no Space.
    static func resolvedSpaces(of windowID: CGWindowID) -> [UInt64]? { DesktopPort.current.spaces(windowID) }

    // MARK: - Display topology

    struct Topology {
        struct DisplayInfo {
            let displayID: CGDirectDisplayID?
            let spaces: [UInt64]
            let fullscreenSpaces: Set<UInt64>
            let currentSpace: UInt64?
        }

        /// With separate Spaces, only the island's display controls visibility.
        func isFullscreen(on displayID: CGDirectDisplayID, separateSpaces: Bool) -> Bool {
            let candidates = separateSpaces ? displays.filter { $0.displayID == displayID } : displays
            return candidates.contains { display in
                display.currentSpace.map { display.fullscreenSpaces.contains($0) } == true
            }
        }

        /// Displays in order.
        let displays: [DisplayInfo]
        /// Space ids in left-to-right order, one row per display.
        var orderedSpacesPerDisplay: [[UInt64]] { displays.map(\.spaces) }
        /// The Space currently showing on each display.
        var visibleSpaces: Set<UInt64> { Set(displays.compactMap(\.currentSpace)) }
        /// Native fullscreen Spaces.
        var fullscreenSpaces: Set<UInt64> {
            displays.reduce(into: []) { $0.formUnion($1.fullscreenSpaces) }
        }
    }

    /// Captures AppKit's display identity while the caller is on main.
    static func displayIDsByUUID() -> [String: CGDirectDisplayID] {
        var map: [String: CGDirectDisplayID] = ["Main": CGMainDisplayID()]
        for screen in NSScreen.screens {
            guard let uuid = CGDisplayCreateUUIDFromDisplayID(screen.displayID)?.takeRetainedValue() else { continue }
            map[CFUUIDCreateString(nil, uuid) as String] = screen.displayID
        }
        return map
    }

    /// Off main, pass the display mapping captured on main.
    static func topology(displayIDsByUUID: [String: CGDirectDisplayID] = displayIDsByUUID()) -> Topology? {
        func id(_ space: [String: Any]?) -> UInt64? { (space?["id64"] as? NSNumber)?.uint64Value }
        let displays = (DesktopPort.current.displaySpaces() ?? []).compactMap { display -> Topology.DisplayInfo? in
            let rows = display["Spaces"] as? [[String: Any]] ?? []
            let spaces = rows.compactMap(id)
            guard !spaces.isEmpty else { return nil }
            let fullscreen = rows.filter { ($0["type"] as? NSNumber)?.intValue == 4 }
            return .init(displayID: (display["Display Identifier"] as? String).flatMap { displayIDsByUUID[$0] },
                         spaces: spaces, fullscreenSpaces: Set(fullscreen.compactMap(id)),
                         currentSpace: id(display["Current Space"] as? [String: Any]))
        }
        return displays.isEmpty ? nil : Topology(displays: displays)
    }

    /// The Space showing on the display under `pointer`, an AppKit screen
    /// point.
    static func visibleSpace(near pointer: CGPoint) -> UInt64? {
        guard let topology = topology() else { return nil }
        let screen = NSScreen.screens.first { NSMouseInRect(pointer, $0.frame, false) } ?? NSScreen.main
        if let number = (screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?
            .uint32Value,
           let display = topology.displays.first(where: { $0.displayID == number }) {
            return display.currentSpace
        }
        // Only shared Spaces have one destination for every display.
        return NSScreen.screensHaveSeparateSpaces ? nil : topology.displays.first?.currentSpace
    }

    /// Brings one window onto the Space the pointer's display is showing.
    @discardableResult
    static func moveToVisibleSpace(_ windowID: CGWindowID, near pointer: CGPoint) -> Bool {
        guard let move = DesktopPort.current.moveToSpace, let destination = visibleSpace(near: pointer)
        else { return false }
        if !spaces(of: windowID).contains(destination) { move(windowID, destination) }
        return true
    }

    /// Whether the window sits on at least one Space and none of them is
    /// visible.
    static func isParkedOnHiddenSpace(_ windowID: CGWindowID, visibleSpaces: Set<UInt64>? = nil) -> Bool {
        guard let visible = visibleSpaces ?? topology()?.visibleSpaces else { return false }
        return SpaceHopSupport.isParkedOnHiddenSpace(windowSpaces: spaces(of: windowID),
                                                     visibleSpaces: visible)
    }

    // MARK: - Window tags

    /// False when the window server cannot answer, preserving the existing
    /// cross-Space behavior instead of hiding a legitimate window on a guess.
    static func isExcludedFromWindowCycle(_ windowID: CGWindowID) -> Bool {
        // The batched query was measured on macOS 27 only.
        guard let tags = knownTags(of: windowID) ?? DesktopPort.current.singleWindowTags(windowID)
        else { return false }
        return SpaceHopSupport.isExcludedFromWindowCycle(windowTags: tags)
    }

    /// The windows among `windowIDs` that the window server hid along with
    /// their app.
    static func windowsHiddenWithApp(among windowIDs: [CGWindowID]) -> Set<CGWindowID>? {
        guard #available(macOS 26.0, *), let details = DesktopPort.current.details(windowIDs) else { return nil }
        return SpaceHopSupport.windowsHiddenWithApp(windowTags: details.mapValues(\.tags))
    }

    /// Whether the window server holds the window minimized in the Dock, even
    /// for an app Accessibility cannot read. False once the window is gone.
    static func isMinimized(_ windowID: CGWindowID) -> Bool? {
        guard #available(macOS 26.0, *), let details = DesktopPort.current.details([windowID]) else { return nil }
        return details[windowID] == nil ? false : minimizedState(of: windowID, in: details)
    }

    /// The same, but nil for a window that is gone.
    static func minimizedState(of windowID: CGWindowID) -> Bool? {
        guard #available(macOS 26.0, *), let details = DesktopPort.current.details([windowID]) else { return nil }
        return minimizedState(of: windowID, in: details)
    }

    private static func minimizedState(of windowID: CGWindowID,
                                       in details: [CGWindowID: (tags: UInt64, parent: CGWindowID)]) -> Bool? {
        guard let tags = details[windowID]?.tags, tags != 0 else { return nil }
        return SpaceHopSupport.isMinimized(windowTags: tags)
    }

    private static func knownTags(of windowID: CGWindowID) -> UInt64? {
        DesktopPort.current.details([windowID])?[windowID].flatMap { $0.tags == 0 ? nil : $0.tags }
    }

    /// The window `windowID` is attached to as a child window, such as the
    /// browser window under its address bar suggestions or the window a
    /// popover hangs from.
    static func parentWindowID(of windowID: CGWindowID) -> CGWindowID? {
        DesktopPort.current.details([windowID])?[windowID].flatMap { $0.parent == kCGNullWindowID ? nil : $0.parent }
    }

    // MARK: - Fronting a specific window

    /// Asks the window server to bring the process forward with this exact
    /// window as the one that comes up front, marked as user-initiated.
    @discardableResult
    static func frontWindow(_ windowID: CGWindowID, ownerPID: pid_t) -> Bool {
        let desktop = DesktopPort.current
        let app = desktop.app(ownerPID)
        // Wine forwards a press to a game that captures the mouse even when the
        // point is outside the window.
        let usesClick = !SwitcherSupport.isCompatibilityLayerApp(
            bundleIdentifier: nil, executablePath: app?.executablePath, localizedName: app?.localizedName)
        guard !usesClick || desktop.post != nil, let psn = desktop.process?(ownerPID) else { return false }
        let userGenerated: UInt32 = 0x200
        guard desktop.setFront?(psn, windowID, userGenerated) == true else { return false }
        guard usesClick else { return true }
        var record = eventRecord(for: windowID)
        record[0x3a] = 0x10
        // Window-relative location, far past the bottom-right of any window.
        withUnsafeBytes(of: CGPoint(x: 300_000, y: 300_000)) { record.replaceSubrange(0x20..<0x20 + $0.count, with: $0) }
        record[0x08] = 0x01 // left mouse down alone makes the window key
        return desktop.post?(psn, record) == true
    }

    /// Hands the keyboard to a window and leaves the stacking order alone,
    /// with the focus handoff window managers use for this.
    static func focusWithoutRaise(_ windowID: CGWindowID, ownerPID: pid_t,
                                  replacing focusedWindowID: CGWindowID?,
                                  while isCurrent: @escaping () -> Bool,
                                  completion: @escaping (Bool) -> Void) {
        let desktop = DesktopPort.current
        // The no-raise activation is optional.
        guard isCurrent(), desktop.process != nil, desktop.post != nil else { return completion(false) }
        guard let focusedWindowID else { return completion(makeKeyWithoutRaise(windowID, ownerPID: ownerPID)) }
        guard postFocusRecord(focusedWindowID, ownerPID: ownerPID, gained: false) else { return completion(false) }
        desktop.after(0.04) {
            let succeeded = isCurrent() && makeKeyWithoutRaise(windowID, ownerPID: ownerPID)
            if !succeeded, FocusFollowsMouseSupport.shouldRestoreFocus(
                to: focusedWindowID,
                reportedFocusedWindowID: WindowActivator.focusedWindowID(for: ownerPID),
                appIsFrontmost: DesktopPort.current.frontmostPID() == ownerPID) {
                postFocusRecord(focusedWindowID, ownerPID: ownerPID, gained: true)
            }
            completion(succeeded)
        }
    }

    /// Tries activation without ordering windows, then sends the focus record
    /// even when that activation is unavailable or refused.
    private static func makeKeyWithoutRaise(_ windowID: CGWindowID, ownerPID: pid_t) -> Bool {
        let desktop = DesktopPort.current
        if let setFront = desktop.setFront, let psn = desktop.process?(ownerPID) {
            let noWindows: UInt32 = 0x400 // kCPSNoWindows
            _ = setFront(psn, windowID, noWindows)
        }
        return postFocusRecord(windowID, ownerPID: ownerPID, gained: true)
    }

    @discardableResult
    private static func postFocusRecord(_ windowID: CGWindowID, ownerPID: pid_t, gained: Bool) -> Bool {
        guard let psn = DesktopPort.current.process?(ownerPID) else { return false }
        var record = eventRecord(for: windowID)
        record[0x08] = 0x0d
        record[0x8a] = gained ? 0x01 : 0x02
        return DesktopPort.current.post?(psn, record) == true
    }

    private static func eventRecord(for windowID: CGWindowID) -> [UInt8] {
        var record = [UInt8](repeating: 0, count: 0x100)
        record[0x04] = 0xf8 // declared record length
        withUnsafeBytes(of: windowID) { record.replaceSubrange(0x3c..<0x3c + $0.count, with: $0) }
        return record
    }

    // MARK: - The user's Mission Control shortcuts

    private static let symbolicHotKeyValue:
        (@convention(c) (Int32, UnsafeMutablePointer<UInt32>, UnsafeMutablePointer<UInt32>,
                         UnsafeMutablePointer<UInt32>) -> CGError)? = DesktopPort.load("CGSGetSymbolicHotKeyValue")
    private static let symbolicHotKeyEnabled:
        (@convention(c) (Int32) -> Bool)? = DesktopPort.load("CGSIsSymbolicHotKeyEnabled")

    /// System symbolic hotkey ids for "Mission Control", "Application
    /// windows", and "Move left/right a space".
    enum SpaceAction: Int32 {
        case missionControl = 32
        case appExpose = 33
        case left = 79
        case right = 81
    }

    struct SpaceShortcut {
        let keyCode: CGKeyCode
        let flags: CGEventFlags
    }

    /// The key combination the system itself has registered for the action,
    /// honoring user remaps.
    static func spaceShortcut(_ action: SpaceAction) -> SpaceShortcut? {
        guard let symbolicHotKeyValue, symbolicHotKeyEnabled?(action.rawValue) == true else { return nil }
        var options: UInt32 = 0
        var keyCode: UInt32 = 0
        var modifiers: UInt32 = 0
        guard symbolicHotKeyValue(action.rawValue, &options, &keyCode, &modifiers) == .success, keyCode != 0
        else { return nil }
        return SpaceShortcut(keyCode: CGKeyCode(keyCode),
                             flags: SpaceHopSupport.eventFlags(fromCarbonModifiers: modifiers))
    }

    /// Replays one press of a Spaces shortcut.
    static func pressSpaceShortcut(_ shortcut: SpaceShortcut) {
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: shortcut.keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: shortcut.keyCode, keyDown: false)
        else { return }
        for event in [down, up] {
            event.flags = shortcut.flags
            event.post(tap: .cghidEventTap)
        }
    }
}
