// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import Darwin
import Foundation
import os

/// How the Dock arranges Spaces, as its `mru-spaces` preference reads.
enum SpacesRearrangeSetting: Equatable {
    case absent, on, off
    /// Forced by a management profile or stored as something other than a
    /// Boolean. The feature never writes over it.
    case unsupported
    /// Synchronization failed, so the stored value is not known yet.
    case unreadable
}

/// The decisions behind keeping Spaces in a fixed order, kept apart from the
/// system calls so every case can be walked without touching the Dock.
enum SpacesOrderSupport {
    static let dockDomain = "com.apple.dock"
    static let preferenceKey = "mru-spaces"
    /// Marker values: the state to put back when the feature lets go.
    static let restoreAbsent = "absent"
    static let restoreOn = "on"
    /// Rearranging was already off when the feature turned on, so nothing is
    /// put back. The marker still shows that the feature holds it.
    static let restoreOff = "off"

    static func setting(raw: Any?, isForced: Bool) -> SpacesRearrangeSetting {
        if isForced { return .unsupported }
        guard let raw else { return .absent }
        guard let number = raw as? NSNumber else { return .unsupported }
        switch number.doubleValue {
        case 0: return .off
        case 1: return .on
        default: return .unsupported
        }
    }

    static func isRestoreMarker(_ value: String?) -> Bool {
        value == restoreAbsent || value == restoreOn || value == restoreOff
    }

    enum Step: Equatable {
        /// Nothing to change.
        case none
        /// Save `marker`, then turn rearranging off.
        case hold(marker: String)
        /// Rearranging is already off: save `restoreOff` without touching the
        /// Dock, so turning it back on later still lets go.
        case remember
        /// Turn rearranging back on, removing the key when it was missing
        /// before, then clear the marker.
        case release(removeKey: Bool)
        /// The user already turned rearranging back on themselves: clear the
        /// marker and leave their choice alone.
        case forget
        /// The user turned rearranging back on while the feature held it off:
        /// clear the marker and turn the feature off, so their choice stands.
        case letGo
    }

    /// The Dock process that still has to restart to read a written
    /// preference. Older builds saved more fields after the process id.
    static func owedRestartPID(_ saved: String?) -> pid_t? {
        guard let token = saved?.split(separator: " ").first, let pid = pid_t(token), pid > 0 else { return nil }
        return pid
    }

    /// One step toward the wanted state.
    static func step(wanted: Bool, current: SpacesRearrangeSetting, marker: String?) -> Step {
        guard current != .unreadable else { return .none }
        if wanted {
            switch current {
            case .off: return marker == nil ? .remember : .none
            case .unsupported, .unreadable: return .none
            case .absent, .on:
                guard marker == nil else { return .letGo }
                return .hold(marker: current == .absent ? restoreAbsent : restoreOn)
            }
        }
        guard let marker else { return .none }
        // Rearranging was already off when the feature turned on, so whatever
        // it reads now is the user's own.
        guard marker != restoreOff else { return .forget }
        return current == .off ? .release(removeKey: marker == restoreAbsent) : .forget
    }
}

/// Every system touch point, injected.
struct SpacesOrderSystem {
    /// The current `mru-spaces` state.
    var read: () -> SpacesRearrangeSetting
    /// Writes `mru-spaces` to the preference file; nil removes the key.
    var write: (Bool?) -> Bool
    /// Restarts the Dock so it reads a written preference.
    var restartDock: () -> Bool
    /// The running Dock's process, nil when none runs. A restart replaces it.
    var dockPID: () -> pid_t?
}

extension SpacesOrderSystem {
    static let live = SpacesOrderSystem(
        read: {
            let key = SpacesOrderSupport.preferenceKey as CFString
            let domain = SpacesOrderSupport.dockDomain as CFString
            guard CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
            else { return .unreadable }
            let raw = CFPreferencesCopyValue(key, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
            return SpacesOrderSupport.setting(raw: raw,
                                              isForced: CFPreferencesAppValueIsForced(key, domain))
        },
        write: { value in
            let domain = SpacesOrderSupport.dockDomain as CFString
            CFPreferencesSetValue(SpacesOrderSupport.preferenceKey as CFString,
                                  value.map { NSNumber(value: $0) },
                                  domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
            return CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        },
        // A terminated Dock counts as an unexpected exit, so the system
        // starts it again at once; a clean quit would leave it closed.
        restartDock: { Shell.run("/usr/bin/killall", ["Dock"]).status == 0 },
        // The preference domain is the Dock's bundle identifier.
        dockPID: {
            NSRunningApplication.runningApplications(withBundleIdentifier: SpacesOrderSupport.dockDomain)
                .first?.processIdentifier
        }
    )
}

/// Keeps Spaces in a fixed order by turning off the Dock's rearranging by
/// recent use, and puts the user's own setting back when the feature lets go.
final class SpacesOrderHold {
    static let shared = SpacesOrderHold(defaults: .standard, system: .live)

    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "bento",
                                    category: "spaces-order")
    private let defaults: UserDefaults
    private let system: SpacesOrderSystem
    /// Serial, so preference writes and a restart never overlap.
    private let queue = DispatchQueue(label: "com.sachinmitra.bento.spaces-order")
    private let queueKey = DispatchSpecificKey<Bool>()
    /// Observers for the moments a change made in System Settings shows up:
    /// a Space change and the app coming forward. Touched only on `queue`.
    private var watchTokens: [(center: NotificationCenter, token: NSObjectProtocol)] = []

    init(defaults: UserDefaults, system: SpacesOrderSystem) {
        self.defaults = defaults
        self.system = system
        queue.setSpecific(key: queueKey, value: true)
    }

    private func onQueue<T>(_ work: () -> T) -> T {
        if DispatchQueue.getSpecific(key: queueKey) == true { return work() }
        return queue.sync(execute: work)
    }

    deinit {
        watchTokens.forEach { $0.center.removeObserver($0.token) }
    }

    /// True while the feature holds the setting or the Dock still owes the
    /// restart that reads a written one.
    static var hasPendingRestore: Bool { isOwed(in: .standard) }

    private static func isOwed(in defaults: UserDefaults) -> Bool {
        defaults.object(forKey: DefaultsKey.spacesOrderRestore) != nil
            || defaults.object(forKey: DefaultsKey.spacesOrderRestartPending) != nil
    }

    private var isWanted: Bool {
        AppFeature.spacesOrder.isAvailable(in: defaults)
            && defaults.bool(forKey: DefaultsKey.spacesOrderEnabled)
    }

    /// Follows the toggle and the hub's availability.
    func syncWithPreferences() {
        queue.async { [self] in
            // Read on the queue, so the latest toggle wins over queued syncs.
            let wanted = isWanted
            if !reconcileOnQueue(wanted: wanted) {
                Self.log.error("Space rearranging did not change (fixed order wanted: \(wanted, privacy: .public))")
            }
            watch(isWanted)
        }
    }

    /// Lets go when the user has turned rearranging back on while the feature
    /// held it off.
    @discardableResult
    func letGoIfRearrangingReturned() -> Bool {
        onQueue {
            let marker = defaults.string(forKey: DefaultsKey.spacesOrderRestore)
            guard isWanted, SpacesOrderSupport.isRestoreMarker(marker),
                  SpacesOrderSupport.step(wanted: true, current: system.read(), marker: marker) == .letGo
            else { return false }
            letGo()
            return true
        }
    }

    private func watch(_ enabled: Bool) {
        guard enabled == watchTokens.isEmpty else { return }
        guard enabled else {
            watchTokens.forEach { $0.center.removeObserver($0.token) }
            watchTokens = []
            return
        }
        let moments: [(NotificationCenter, Notification.Name)] = [
            (NSWorkspace.shared.notificationCenter, NSWorkspace.activeSpaceDidChangeNotification),
            (NotificationCenter.default, NSApplication.didBecomeActiveNotification),
        ]
        watchTokens = moments.map { center, name in
            (center: center, token: center.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                self?.queue.async { [weak self] in
                    guard let self, !self.watchTokens.isEmpty else { return }
                    self.letGoIfRearrangingReturned()
                }
            })
        }
    }

    /// A marker left behind while the feature is uninstalled, for instance by
    /// a crash during its removal from the hub, is settled at launch.
    static func recoverIfNeeded() {
        guard hasPendingRestore, !AppFeature.spacesOrder.isAvailable else { return }
        shared.syncWithPreferences()
    }

    /// Puts the user's setting back before the app's preferences are deleted,
    /// waiting for the change. False when rearranging is still off.
    static func restoreForRemoval() -> Bool {
        shared.restoreForRemoval()
    }

    /// Puts this hold's owed setting back, waiting for the change.
    func restoreForRemoval() -> Bool {
        // Runs behind any queued sync, so a marker it writes is put back too.
        onQueue {
            guard Self.isOwed(in: defaults) else { return true }
            return reconcileOnQueue(wanted: false)
        }
    }

    /// Takes one step toward the wanted state.
    @discardableResult
    func reconcile(wanted: Bool) -> Bool {
        onQueue { reconcileOnQueue(wanted: wanted) }
    }

    private func reconcileOnQueue(wanted: Bool) -> Bool {
        let current = system.read()
        guard current != .unreadable else { return false }
        var marker = defaults.string(forKey: DefaultsKey.spacesOrderRestore)
        // An unknown marker carries no evidence of what to put back.
        if defaults.object(forKey: DefaultsKey.spacesOrderRestore) != nil,
           !SpacesOrderSupport.isRestoreMarker(marker) {
            clearMarker()
            marker = nil
        }
        // A restart is owed only while the Dock that missed the write still runs.
        let owedPID = SpacesOrderSupport.owedRestartPID(
            defaults.string(forKey: DefaultsKey.spacesOrderRestartPending))
        if defaults.object(forKey: DefaultsKey.spacesOrderRestartPending) != nil,
           owedPID == nil || owedPID != system.dockPID() {
            saveRestartOwed(nil)
        }
        switch SpacesOrderSupport.step(wanted: wanted, current: current, marker: marker) {
        case .none:
            break
        case .hold(let restore):
            // Saved before the system setting changes, so a crash in between
            // still knows what to put back.
            guard saveMarker(restore) else { return false }
            let result = write(rearranging: false, removeKey: false, current: current)
            if !result.done, result.unchanged { clearMarker() }
            return result.done
        case .remember:
            guard saveMarker(SpacesOrderSupport.restoreOff) else { return false }
        case .release(let removeKey):
            let result = write(rearranging: true, removeKey: removeKey, current: current)
            // Once the user's setting is back in the preference nothing more is
            // owed to them, so a later change of theirs stands.
            if result.landed { clearMarker() }
            return result.done
        case .forget:
            // The setting is the user's own, which the Dock already applies.
            clearMarker()
            saveRestartOwed(nil)
        case .letGo:
            letGo()
        }
        if defaults.object(forKey: DefaultsKey.spacesOrderRestartPending) != nil {
            return restartDock()
        }
        return true
    }

    /// Turns the feature off to match the user's own choice, which the Dock
    /// already applies.
    private func letGo() {
        clearMarker()
        saveRestartOwed(nil)
        watch(false)
        DispatchQueue.main.async { [defaults] in
            defaults.set(false, forKey: DefaultsKey.spacesOrderEnabled)
            Self.log.info("Space rearranging was turned back on outside Bento; fixed order turned off")
        }
    }

    /// Writes the preference, then restarts the Dock so it reads it.
    private func write(rearranging: Bool, removeKey: Bool,
                       current: SpacesRearrangeSetting) -> (done: Bool, landed: Bool, unchanged: Bool) {
        // Saved before the write, so an interrupted restart is retried.
        guard saveRestartOwed(system.dockPID()) else { return (false, false, true) }
        guard system.write(removeKey ? nil : rearranging) else {
            // A false synchronization result does not undo SetValue.
            let after = system.read()
            if after == current { saveRestartOwed(nil) }
            let target: SpacesRearrangeSetting = removeKey ? .absent : (rearranging ? .on : .off)
            return (false, after == target, after == current)
        }
        return (restartDock(), true, false)
    }

    private func restartDock() -> Bool {
        guard system.restartDock() else { return false }
        saveRestartOwed(nil)
        return true
    }

    private func saveMarker(_ value: String) -> Bool {
        defaults.set(value, forKey: DefaultsKey.spacesOrderRestore)
        return defaults.synchronize()
    }

    private func clearMarker() {
        defaults.removeObject(forKey: DefaultsKey.spacesOrderRestore)
        defaults.synchronize()
    }

    @discardableResult
    private func saveRestartOwed(_ dockPID: pid_t?) -> Bool {
        if let dockPID {
            defaults.set(String(dockPID), forKey: DefaultsKey.spacesOrderRestartPending)
        } else {
            defaults.removeObject(forKey: DefaultsKey.spacesOrderRestartPending)
        }
        return defaults.synchronize()
    }
}
