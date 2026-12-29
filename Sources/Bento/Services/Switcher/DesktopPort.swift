// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import Carbon.HIToolbox

/// What the switcher asks macOS outside Accessibility: the window server's
/// lists, Spaces and tags, the running apps, and delayed work on main. Tests
/// swap in a simulated desktop.
///
/// The private symbols are resolved at runtime, so a macOS that drops one
/// degrades to the previous behavior (windows on other Spaces stay invisible
/// and unreachable) instead of failing to launch.
struct DesktopPort {
    static var current = DesktopPort()

    // MARK: Windows

    var windowList: (CGWindowListOption, CGWindowID) -> [[String: Any]]? = {
        CGWindowListCopyWindowInfo($0, $1) as? [[String: Any]]
    }
    func windows(_ options: CGWindowListOption) -> [WindowServerWindow] {
        (windowList(options, kCGNullWindowID) ?? []).map(WindowServerWindow.init)
    }
    /// The public C API stores integer IDs in pointer slots, not CFNumbers;
    /// Swift therefore marks it unavailable. Never bridge the array to NSArray.
    var windowIDs: () -> CFArray? = {
        createWindowList?(CGWindowListOption.optionAll.rawValue, kCGNullWindowID)?.takeRetainedValue()
    }
    var describe: (CFArray) -> [[String: Any]] = {
        CGWindowListCreateDescriptionFromArray($0) as? [[String: Any]] ?? []
    }
    var isOrderedIn: (CGWindowID) -> Bool? = { windowID in
        guard connection != 0, let windowIsOrderedIn else { return nil }
        var ordered: UInt8 = 0
        return windowIsOrderedIn(connection, windowID, &ordered) == .success ? ordered != 0 : nil
    }

    // MARK: Spaces

    var canResolveSpaces = connection != 0 && copySpacesForWindows != nil
    var spaces: (CGWindowID) -> [UInt64]? = { windowID in
        guard connection != 0 else { return nil }
        let everySpace: Int32 = 0x7
        return (copySpacesForWindows?(connection, everySpace, [NSNumber(value: windowID)] as CFArray)?
            .takeRetainedValue() as? [NSNumber])?.map(\.uint64Value)
    }
    var displayIDsByUUID: () -> [String: CGDirectDisplayID] = {
        var map: [String: CGDirectDisplayID] = ["Main": CGMainDisplayID()]
        for screen in NSScreen.screens {
            guard let uuid = CGDisplayCreateUUIDFromDisplayID(screen.displayID)?.takeRetainedValue() else { continue }
            map[CFUUIDCreateString(nil, uuid) as String] = screen.displayID
        }
        return map
    }
    var displaySpaces: () -> [[String: Any]]? = {
        guard connection != 0 else { return nil }
        return copyManagedDisplaySpaces?(connection)?.takeRetainedValue() as? [[String: Any]]
    }
    var moveToSpace: ((CGWindowID, UInt64) -> Void)? = moveWindowsToManagedSpace.map { move in
        { move(connection, [NSNumber(value: $0)] as CFArray, $1) }
    }

    // MARK: Tags

    /// The tags and parent of each window that still exists, or nil when the
    /// batched query is unavailable.
    var details: ([CGWindowID]) -> [CGWindowID: (tags: UInt64, parent: CGWindowID)]? = queryWindows
    /// The per-window read, for systems before the batched query.
    var singleWindowTags: (CGWindowID) -> UInt64? = { windowID in
        guard connection != 0, let getWindowTags else { return nil }
        var tags = [UInt32](repeating: 0, count: 2)
        guard getWindowTags(connection, windowID, &tags, MemoryLayout<UnsafeRawPointer>.size * 8) == .success
        else { return nil }
        return UInt64(tags[0]) | UInt64(tags[1]) << 32
    }

    // MARK: Apps and focus

    var app: (pid_t) -> WindowEnumerator.AppSnapshot? = {
        NSRunningApplication(processIdentifier: $0).flatMap(WindowEnumerator.AppSnapshot.init)
    }
    var runningApps: () -> [WindowEnumerator.AppSnapshot] = {
        NSWorkspace.shared.runningApplications.compactMap(WindowEnumerator.AppSnapshot.init)
    }
    var frontmostPID: () -> pid_t? = { NSWorkspace.shared.frontmostApplication?.processIdentifier }
    /// Missing when the symbol is, so callers can take their older path.
    var process: ((pid_t) -> ProcessSerialNumber?)? = processForPID.map { lookUp in
        { pid in
            var psn = ProcessSerialNumber()
            return lookUp(pid, &psn) == noErr ? psn : nil
        }
    }
    var setFront: ((ProcessSerialNumber, CGWindowID, UInt32) -> Bool)? = setFrontProcess.map { setFront in
        { psn, windowID, options in
            var psn = psn
            return setFront(&psn, windowID, options) == .success
        }
    }
    var post: ((ProcessSerialNumber, [UInt8]) -> Bool)? = postEventRecord.map { post in
        { psn, record in
            var psn = psn, record = record
            return post(&psn, &record) == .success
        }
    }

    enum AppRequest: Equatable {
        case unhide, hide
        case activate(allWindows: Bool)
        /// Launch Services' reopen, which makes an app without windows show one.
        case reopen
    }

    var request: (pid_t, AppRequest) -> Void = { pid, request in
        guard let app = NSRunningApplication(processIdentifier: pid) else { return }
        switch request {
        case .unhide: app.unhide()
        case .hide: app.hide()
        case .activate(let allWindows):
            let options: NSApplication.ActivationOptions = allWindows ? [.activateAllWindows] : []
            ActivationHandoff.yield(to: app)
            if !app.activate(from: .current, options: options) { app.activate(options: options) }
        case .reopen:
            guard let bundleURL = app.bundleURL else { return }
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            configuration.addsToRecentItems = false
            configuration.promptsUserIfNeeded = false
            NSWorkspace.shared.openApplication(at: bundleURL, configuration: configuration)
        }
    }
    /// Whether the app accepted the request; it may still ask to save first.
    var quit: (pid_t) -> Bool = { NSRunningApplication(processIdentifier: $0)?.terminate() ?? false }
    /// Tells Auto Quit that Bento itself is about to close a window of the app.
    var willClose: (pid_t) -> Void = { AutoQuitService.shared.recordProgrammaticCloseRequest(pid: $0) }
    /// Calls the handler on main for each app that comes forward, until the
    /// returned closure runs.
    var observeActivations: (@escaping (pid_t) -> Void) -> () -> Void = {
        DesktopPort.observeApps(NSWorkspace.didActivateApplicationNotification, $0)
    }
    /// The same for each app that quits.
    var observeExits: (@escaping (pid_t) -> Void) -> () -> Void = {
        DesktopPort.observeApps(NSWorkspace.didTerminateApplicationNotification, $0)
    }

    private static func observeApps(_ name: Notification.Name, _ handler: @escaping (pid_t) -> Void) -> () -> Void {
        let center = NSWorkspace.shared.notificationCenter
        let observer = center.addObserver(forName: name, object: nil, queue: .main) { note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            handler(app.processIdentifier)
        }
        return { center.removeObserver(observer) }
    }

    // MARK: Pointer and keyboard

    /// AppKit's screen frame and CoreGraphics' bounds of each display.
    var displays: () -> [(id: CGDirectDisplayID, frame: NSRect, bounds: CGRect)] = {
        NSScreen.screens.map { ($0.displayID, $0.frame, CGDisplayBounds($0.displayID)) }
    }
    var pointer: () -> NSPoint = { NSEvent.mouseLocation }
    var globalPointer: () -> CGPoint? = { CGEvent(source: nil)?.location }
    var movePointer: (CGPoint) -> Void = { CGWarpMouseCursorPosition($0) }
    var shortcut: (SpaceWindowBridge.SpaceAction) -> SpaceWindowBridge.SpaceShortcut? = SpaceWindowBridge.spaceShortcut
    var press: (SpaceWindowBridge.SpaceShortcut) -> Void = SpaceWindowBridge.pressSpaceShortcut

    var isSecureInput: () -> Bool = { IsSecureEventInputEnabled() }
    var heldModifiers: () -> CGEventFlags = { CGEventSource.flagsState(.combinedSessionState) }

    // MARK: Work

    /// The switch itself runs on main. Reads of and writes to other processes
    /// can wait on them, so each kind has a lane that keeps its order.
    enum Lane { case main, reads, writes, inventory, discovery, frontApp, titles, warming }
    var run: (Lane, @escaping () -> Void) -> Void = { lane, work in
        switch lane {
        case .main: DispatchQueue.main.async(execute: work)
        case .reads: readLane.async(execute: work)
        case .writes: writeLane.async(execute: work)
        case .inventory: inventoryLane.async(execute: work)
        case .discovery: discoveryLane.async(execute: work)
        case .frontApp: frontAppLane.async(execute: work)
        case .titles: titleLane.async(execute: work)
        case .warming: warmLane.async(execute: work)
        }
    }
    var after: (TimeInterval, @escaping () -> Void) -> Void = {
        DispatchQueue.main.asyncAfter(deadline: .now() + $0, execute: $1)
    }

    private static let readLane = DispatchQueue(label: "com.sachinmitra.bento.switcher-activation-observation",
                                                qos: .userInitiated)
    private static let writeLane = DispatchQueue(label: "com.sachinmitra.bento.switcher-activation-ax",
                                                 qos: .userInitiated)
    private static let inventoryLane = DispatchQueue(label: "com.sachinmitra.bento.switcher.inventory",
                                                     qos: .userInitiated)
    private static let discoveryLane = DispatchQueue(label: "com.sachinmitra.bento.switcher.discovery", qos: .utility)
    private static let frontAppLane = DispatchQueue(label: "com.sachinmitra.bento.switcher.front-app",
                                                    qos: .userInitiated)
    private static let titleLane = DispatchQueue(label: "com.sachinmitra.bento.switcher.titles", qos: .utility)
    private static let warmLane = DispatchQueue(label: "com.sachinmitra.bento.preview.warm-enumeration", qos: .utility)

    // MARK: Symbols

    static func load<Function>(_ name: String) -> Function? {
        dlsym(UnsafeMutableRawPointer(bitPattern: -2) /* RTLD_DEFAULT */, name).map {
            unsafeBitCast($0, to: Function.self)
        }
    }

    typealias Connection = UInt32
    static let connection: Connection = {
        let main: (@convention(c) () -> Connection)? = load("CGSMainConnectionID")
        return main?() ?? 0
    }()

    private static let createWindowList:
        (@convention(c) (UInt32, CGWindowID) -> Unmanaged<CFArray>?)? = load("CGWindowListCreate")
    private static let windowIsOrderedIn:
        (@convention(c) (Connection, CGWindowID, UnsafeMutablePointer<UInt8>) -> CGError)?
            = load("CGSWindowIsOrderedIn")
    private static let copySpacesForWindows:
        (@convention(c) (Connection, Int32, CFArray) -> Unmanaged<CFArray>?)? = load("CGSCopySpacesForWindows")
    private static let copyManagedDisplaySpaces:
        (@convention(c) (Connection) -> Unmanaged<CFArray>?)? = load("CGSCopyManagedDisplaySpaces")
    private static let moveWindowsToManagedSpace:
        (@convention(c) (Connection, CFArray, UInt64) -> Void)? = load("CGSMoveWindowsToManagedSpace")
    private static let getWindowTags:
        (@convention(c) (Connection, CGWindowID, UnsafeMutablePointer<UInt32>, Int) -> CGError)?
            = load("CGSGetWindowTags")
    private static let processForPID:
        (@convention(c) (pid_t, UnsafeMutablePointer<ProcessSerialNumber>) -> OSStatus)? = load("GetProcessForPID")
    private static let setFrontProcess:
        (@convention(c) (UnsafeMutablePointer<ProcessSerialNumber>, CGWindowID, UInt32) -> CGError)?
        = load("_SLPSSetFrontProcessWithOptions")
    private static let postEventRecord:
        (@convention(c) (UnsafeMutablePointer<ProcessSerialNumber>, UnsafeMutablePointer<UInt8>) -> CGError)?
        = load("SLPSPostEventRecordTo")

    // The last argument is a set of options, not a window count.
    private static let queryWindowList:
        (@convention(c) (Connection, CFArray, UInt64) -> Unmanaged<CFTypeRef>?)? = load("SLSWindowQueryWindows")
    private static let copyQueryResult:
        (@convention(c) (CFTypeRef) -> Unmanaged<CFTypeRef>?)? = load("SLSWindowQueryResultCopyWindows")
    private static let advance: (@convention(c) (CFTypeRef) -> Bool)? = load("SLSWindowIteratorAdvance")
    private static let iteratorWindowID: (@convention(c) (CFTypeRef) -> UInt32)? = load("SLSWindowIteratorGetWindowID")
    private static let iteratorTags: (@convention(c) (CFTypeRef) -> UInt64)? = load("SLSWindowIteratorGetTags")
    private static let iteratorParent: (@convention(c) (CFTypeRef) -> UInt32)? = load("SLSWindowIteratorGetParentID")

    private static func queryWindows(_ windowIDs: [CGWindowID]) -> [CGWindowID: (tags: UInt64, parent: CGWindowID)]? {
        guard connection != 0, let queryWindowList, let copyQueryResult, let advance, let iteratorWindowID,
              let iteratorTags else { return nil }
        // An empty list would answer with unrelated windows.
        guard !windowIDs.isEmpty else { return [:] }
        guard let query = queryWindowList(connection, windowIDs.map { NSNumber(value: $0) } as CFArray, 0)?
            .takeRetainedValue(), let iterator = copyQueryResult(query)?.takeRetainedValue() else { return nil }
        var details: [CGWindowID: (tags: UInt64, parent: CGWindowID)] = [:]
        while advance(iterator) {
            details[iteratorWindowID(iterator)] = (iteratorTags(iterator), iteratorParent?(iterator) ?? kCGNullWindowID)
        }
        return details
    }
}
