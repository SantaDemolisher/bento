// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit

/// Bridges private WindowServer notifications to switcher events on main.
final class SwitcherWindowEvents {
    static var shared = SwitcherWindowEvents()

    enum Event: Equatable {
        case changed(CGWindowID)
        case destroyed(CGWindowID)
        case focused(CGWindowID)
        case membershipChanged
        case spacesChanged
    }

    // Private API signatures and subscription semantics:
    // https://github.com/lwouis/alt-tab-macos/blob/ec4f94a8b98a5b9df152af64f74aa4f9f811dd18/src/macos/api-wrappers/SkyLight.framework.swift#L197-L229
    typealias NotificationCallback
        = @convention(c) (UInt32, UnsafeMutableRawPointer?, Int, UnsafeMutableRawPointer?, UInt32) -> Void
    typealias RegisterNotification
        = @convention(c) (UInt32, NotificationCallback, UInt32, UnsafeMutableRawPointer?) -> CGError
    typealias RequestWindowNotifications
        = @convention(c) (UInt32, UnsafeMutablePointer<CGWindowID>?, Int32) -> CGError

    // Event IDs: https://github.com/lwouis/alt-tab-macos/blob/ec4f94a8b98a5b9df152af64f74aa4f9f811dd18/src/windowserver/WsEventRouting.swift#L8-L21
    private enum Notification: UInt32, CaseIterable {
        case windowCreated = 811
        case windowDestroyed = 804
        case windowMoved = 806
        case windowResized = 807
        case windowOrderedIn = 815
        case windowOrderedOut = 816
        case windowFocused = 808
        case windowAddedToSpace = 1325
        case windowRemovedFromSpace = 1326
        case spaceCurrentChanged = 1329
        case activeSpaceChanged = 1401
    }
    private let registerNotification: RegisterNotification?
    private let requestWindowNotifications: RequestWindowNotifications?
    private var registered = Set<Notification>()
    private var watched: Set<CGWindowID>?
    /// WindowServer can deliver on a worker queue while the feature stops on main.
    private let lock = NSLock()
    private var handler: ((Event) -> Void)?
    private(set) var session: UUID?

    init(register: RegisterNotification? = DesktopPort.load("SLSRegisterConnectionNotifyProc"),
         request: RequestWindowNotifications? = DesktopPort.load("SLSRequestNotificationsForWindows")) {
        registerNotification = register
        requestWindowNotifications = request
    }

    private static let notificationCallback: NotificationCallback = { event, data, length, _, _ in
        let owner = SwitcherWindowEvents.shared
        guard let session = owner.lock.withLock({ owner.session }),
              let decoded = decode(event, data, length) else { return }
        DispatchQueue.main.async {
            if owner.session == session { owner.handler?(decoded) }
        }
    }

    /// WindowServer calls off-main; copies the window ID before its payload expires.
    static func decode(_ event: UInt32, _ data: UnsafeMutableRawPointer?, _ length: Int) -> Event? {
        var windowID: CGWindowID = 0
        if let data, length >= MemoryLayout<CGWindowID>.size {
            memcpy(&windowID, data, MemoryLayout<CGWindowID>.size)
        }
        return switch Notification(rawValue: event) {
        case nil: nil
        case .windowDestroyed: .destroyed(windowID)
        case .windowFocused: .focused(windowID)
        case .windowAddedToSpace, .windowRemovedFromSpace: .membershipChanged
        case .spaceCurrentChanged, .activeSpaceChanged: .spacesChanged
        case .windowCreated, .windowMoved, .windowResized, .windowOrderedIn, .windowOrderedOut: .changed(windowID)
        }
    }

    /// False when some event cannot be delivered, so the caller has to poll.
    func start(handler: @escaping (Event) -> Void) -> Bool {
        self.handler = handler
        lock.withLock { session = UUID() }
        guard DesktopPort.connection != 0, let registerNotification, requestWindowNotifications != nil
        else { return false }
        for notification in Notification.allCases where !registered.contains(notification) {
            let result = registerNotification(DesktopPort.connection, Self.notificationCallback,
                                              notification.rawValue, nil)
            if result == .success {
                registered.insert(notification)
            }
        }
        return registered.count == Notification.allCases.count
    }

    @discardableResult
    func watch(_ windowIDs: Set<CGWindowID>) -> Bool {
        if watched == windowIDs { return true }
        var windows = Array(windowIDs)
        let accepted = requestWindowNotifications?(DesktopPort.connection, &windows, Int32(windows.count)) == .success
        watched = accepted ? windowIDs : nil
        return accepted
    }

    func stop() {
        lock.withLock { session = nil }
        watch([])
        handler = nil
    }
}
