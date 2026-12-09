// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import CoreFoundation
import Foundation

enum SpacesOrderTests {
    /// A Dock that only exists in memory.
    final class FakeDock {
        var value: SpacesRearrangeSetting
        var writable = true
        var writeAppliesOnFailure = false
        var unreadableAfterWriteFailure = false
        var readable = true
        var restartSucceeds = true
        /// The running Dock's process; a restart that succeeds replaces it.
        var dockPID: pid_t? = 500
        var events: [String] = []
        var reads = 0
        /// The user's own change in System Settings, landing right after the
        /// first read, on the same thread as that read.
        var changeAfterFirstRead: SpacesRearrangeSetting?
        /// The saved marker at the first call that could change the setting.
        var markerAtFirstCall: String?
        /// The owed restart the hold had saved, at each write.
        var owedAtWrites: [String?] = []
        /// One signal per recorded event, for the syncs that run on the
        /// hold's own queue.
        let signals = DispatchSemaphore(value: 0)
        private var sawFirstCall = false
        private let defaults: UserDefaults

        init(_ value: SpacesRearrangeSetting, defaults: UserDefaults) {
            self.value = value
            self.defaults = defaults
        }

        private func record(_ event: String) {
            if !sawFirstCall {
                sawFirstCall = true
                markerAtFirstCall = defaults.string(forKey: DefaultsKey.spacesOrderRestore)
            }
            events.append(event)
            signals.signal()
        }

        var system: SpacesOrderSystem {
            SpacesOrderSystem(
                read: {
                    let current: SpacesRearrangeSetting = self.readable ? self.value : .unreadable
                    if self.reads == 0, let change = self.changeAfterFirstRead { self.value = change }
                    self.reads += 1
                    return current
                },
                write: { rearranging in
                    self.record("write(\(rearranging.map { String($0) } ?? "nil"))")
                    self.owedAtWrites.append(self.defaults.string(forKey: DefaultsKey.spacesOrderRestartPending))
                    if self.writable || self.writeAppliesOnFailure {
                        self.value = rearranging.map { $0 ? .on : .off } ?? .absent
                    }
                    if !self.writable, self.unreadableAfterWriteFailure { self.readable = false }
                    return self.writable
                },
                restartDock: {
                    self.record("restart")
                    if self.restartSucceeds { self.dockPID = (self.dockPID ?? 0) + 1 }
                    return self.restartSucceeds
                },
                dockPID: { self.dockPID }
            )
        }
    }

    static func run(_ suite: TestSuite) {
        let name = "com.sachinmitra.bento.tests.spaces-order.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let marker = DefaultsKey.spacesOrderRestore
        let restartPending = DefaultsKey.spacesOrderRestartPending
        let enabled = DefaultsKey.spacesOrderEnabled
        let available = AppFeature.spacesOrder.availabilityKey
        let absent = SpacesOrderSupport.restoreAbsent
        let on = SpacesOrderSupport.restoreOn
        let off = SpacesOrderSupport.restoreOff

        // The toggle is published on main.
        func finishLetGo(_ result: Bool) -> Bool {
            let deadline = Date().addingTimeInterval(3)
            while defaults.bool(forKey: enabled), Date() < deadline {
                RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
            }
            return result
        }
        func make(_ value: SpacesRearrangeSetting, marker saved: String? = nil,
                  owed: String? = nil) -> (SpacesOrderHold, FakeDock) {
            defaults.set(saved, forKey: marker)
            defaults.set(owed, forKey: restartPending)
            let dock = FakeDock(value, defaults: defaults)
            return (SpacesOrderHold(defaults: defaults, system: dock.system), dock)
        }
        func owed() -> String? { defaults.string(forKey: restartPending) }

        // MARK: Reading the preference

        suite.expect(SpacesOrderSupport.setting(raw: nil, isForced: false) == .absent
                     && SpacesOrderSupport.setting(raw: true, isForced: false) == .on
                     && SpacesOrderSupport.setting(raw: false, isForced: false) == .off
                     && SpacesOrderSupport.setting(raw: NSNumber(value: 0), isForced: false) == .off
                     && SpacesOrderSupport.setting(raw: kCFBooleanFalse as CFTypeRef, isForced: false) == .off
                     && SpacesOrderSupport.setting(raw: kCFBooleanTrue as CFTypeRef, isForced: false) == .on,
                     "a missing key reads as the default and Booleans read as on or off")
        suite.expect(SpacesOrderSupport.setting(raw: "NO", isForced: false) == .unsupported
                     && SpacesOrderSupport.setting(raw: NSNumber(value: 2), isForced: false) == .unsupported
                     && SpacesOrderSupport.setting(raw: NSNumber(value: 0.5), isForced: false) == .unsupported
                     && SpacesOrderSupport.setting(raw: true, isForced: true) == .unsupported
                     && SpacesOrderSupport.setting(raw: nil, isForced: true) == .unsupported,
                     "a managed value or one that is not a Boolean is never treated as the user's own")
        suite.expect(SpacesOrderSupport.owedRestartPID("500") == 500
                     && SpacesOrderSupport.owedRestartPID("500 fixed absent off") == 500
                     && SpacesOrderSupport.owedRestartPID("0") == nil && SpacesOrderSupport.owedRestartPID("dock") == nil
                     && SpacesOrderSupport.owedRestartPID(nil) == nil,
                     "an owed restart names its Dock process, including one saved by 3.6.8")

        // MARK: Planning

        let step = SpacesOrderSupport.step
        suite.expect(step(true, .off, absent) == .none && step(true, .off, off) == .none
                     && step(true, .unsupported, nil) == .none && step(true, .unsupported, on) == .none,
                     "a setting already off or managed is left alone, so launch never restarts the Dock")
        suite.expect(step(true, .off, nil) == .remember,
                     "rearranging found already off is remembered as held, with nothing to put back")
        suite.expect(step(true, .on, off) == .letGo && step(true, .absent, off) == .letGo,
                     "rearranging turned back on over a hold that found it off lets go like any other")
        suite.expect(step(false, .off, off) == .forget && step(false, .on, off) == .forget
                     && step(false, .absent, off) == .forget && step(false, .unsupported, off) == .forget,
                     "a hold that found rearranging off never turns it on when it lets go")
        suite.expect(step(true, .absent, nil) == .hold(marker: absent)
                     && step(true, .on, nil) == .hold(marker: on),
                     "turning the feature on saves exactly the state it found")
        suite.expect(step(true, .absent, on) == .letGo && step(true, .on, absent) == .letGo
                     && step(true, .on, on) == .letGo && step(true, .absent, absent) == .letGo,
                     "rearranging turned back on while the feature held it off is the user's choice, never undone")
        suite.expect([SpacesRearrangeSetting.absent, .on, .off, .unsupported].allSatisfy {
                         step(false, $0, nil) == .none
                     },
                     "without a marker nothing is restored, so an original off setting stays off")
        suite.expect(step(false, .off, absent) == .release(removeKey: true)
                     && step(false, .off, on) == .release(removeKey: false),
                     "turning the feature off returns to a missing key or an explicit on")
        suite.expect(step(false, .absent, absent) == .forget && step(false, .on, absent) == .forget
                     && step(false, .on, on) == .forget && step(false, .unsupported, on) == .forget,
                     "a setting the user already changed is never undone")

        // MARK: Turning rearranging off

        var (hold, dock) = make(.absent)
        suite.expect(hold.reconcile(wanted: true) && dock.events == ["write(false)", "restart"]
                     && dock.value == .off && defaults.string(forKey: marker) == absent && owed() == nil,
                     "a persisted write turns rearranging off with one Dock restart")
        suite.expect(dock.markerAtFirstCall == absent && dock.owedAtWrites == ["500"],
                     "the state to put back and the owed restart are saved before the system setting changes")
        (hold, dock) = make(.on)
        suite.expect(hold.reconcile(wanted: true) && defaults.string(forKey: marker) == on,
                     "an explicit on is remembered as on")
        (hold, dock) = make(.off)
        suite.expect(hold.reconcile(wanted: true) && dock.events.isEmpty
                     && defaults.string(forKey: marker) == off,
                     "a user who already keeps a fixed order gets no Dock change, only a marker that the feature holds it")
        (hold, dock) = make(.off, marker: absent)
        suite.expect(hold.reconcile(wanted: true) && dock.events.isEmpty
                     && defaults.string(forKey: marker) == absent,
                     "a relaunch with the setting already applied never touches or restarts the Dock")

        (hold, dock) = make(.absent)
        dock.writable = false
        suite.expect(!hold.reconcile(wanted: true) && dock.events == ["write(false)"]
                     && defaults.object(forKey: marker) == nil && owed() == nil,
                     "a hold that changed nothing removes the marker it created and never restarts the Dock")
        (hold, dock) = make(.absent)
        dock.restartSucceeds = false
        suite.expect(!hold.reconcile(wanted: true) && dock.value == .off
                     && defaults.string(forKey: marker) == absent && owed() == "500",
                     "a written preference whose restart failed keeps its marker and the owed restart")
        dock.events = []
        suite.expect(!hold.reconcile(wanted: true) && dock.events == ["restart"] && owed() == "500",
                     "the next sync retries a failed restart instead of trusting the written preference")
        dock.restartSucceeds = true
        dock.events = []
        suite.expect(hold.reconcile(wanted: true) && dock.events == ["restart"]
                     && dock.value == .off && defaults.string(forKey: marker) == absent && owed() == nil,
                     "a restart that finally runs finishes the hold and keeps what to put back")

        // A failed write can have landed even when its synchronization reports failure.
        (hold, dock) = make(.on)
        dock.writable = false
        dock.writeAppliesOnFailure = true
        suite.expect(!hold.reconcile(wanted: true) && dock.value == .off
                     && defaults.string(forKey: marker) == on && owed() == "500",
                     "a partially applied hold keeps recovery when write reports failure")
        dock.writable = true
        suite.expect(hold.restoreForRemoval() && dock.value == .on
                     && defaults.object(forKey: marker) == nil && owed() == nil,
                     "removal restores a hold whose write reported failure after changing the value")
        (hold, dock) = make(.on)
        dock.writable = false
        dock.writeAppliesOnFailure = true
        dock.unreadableAfterWriteFailure = true
        suite.expect(!hold.reconcile(wanted: true) && defaults.string(forKey: marker) == on && owed() == "500",
                     "an unreadable result after a failed write keeps both recovery records")
        suite.expect(!hold.restoreForRemoval() && defaults.string(forKey: marker) == on && owed() == "500",
                     "removal cannot forget recovery while the system preference cannot be read")
        dock.readable = true
        dock.writable = true
        let recovered = SpacesOrderHold(defaults: defaults, system: dock.system)
        suite.expect(recovered.restoreForRemoval() && dock.value == .on
                     && defaults.object(forKey: marker) == nil && owed() == nil,
                     "a new service restores the recorded partial write once the preference is readable")

        // MARK: Putting the user's setting back

        (hold, dock) = make(.off, marker: "unknown")
        suite.expect(hold.restoreForRemoval() && dock.value == .off && dock.events.isEmpty
                     && defaults.object(forKey: marker) == nil,
                     "a malformed saved marker cannot turn on rearranging during removal")
        (hold, dock) = make(.off, marker: "unknown")
        suite.expect(hold.reconcile(wanted: true) && dock.events.isEmpty
                     && defaults.string(forKey: marker) == off,
                     "a malformed saved marker is replaced with the valid state found at launch")
        (hold, dock) = make(.off, marker: absent)
        suite.expect(hold.reconcile(wanted: false) && dock.events == ["write(nil)", "restart"]
                     && dock.value == .absent && defaults.object(forKey: marker) == nil,
                     "a setting that started missing is removed and loaded with one restart")
        (hold, dock) = make(.off, marker: on)
        suite.expect(hold.reconcile(wanted: false) && dock.events == ["write(true)", "restart"]
                     && dock.value == .on && defaults.object(forKey: marker) == nil,
                     "a setting that started on is turned back on and left explicit")
        (hold, dock) = make(.off, marker: absent)
        dock.writable = false
        suite.expect(!hold.reconcile(wanted: false) && dock.value == .off
                     && defaults.string(forKey: marker) == absent,
                     "a failed restore keeps its marker so the next sync tries again")
        dock.writable = true
        suite.expect(hold.reconcile(wanted: false) && dock.value == .absent
                     && defaults.object(forKey: marker) == nil,
                     "the next sync finishes an interrupted restore")
        (hold, dock) = make(.off, marker: absent)
        dock.restartSucceeds = false
        suite.expect(!hold.reconcile(wanted: false) && dock.value == .absent
                     && defaults.object(forKey: marker) == nil && owed() == "500",
                     "a restored preference whose restart failed owes the user nothing more, only the Dock its restart")
        dock.restartSucceeds = true
        dock.events = []
        suite.expect(hold.reconcile(wanted: false) && dock.events == ["restart"] && owed() == nil,
                     "a restart that finally runs finishes the restore")
        (hold, dock) = make(.off, marker: absent, owed: "500 fixed absent off")
        suite.expect(hold.reconcile(wanted: false) && dock.events == ["write(nil)", "restart"] && owed() == nil,
                     "a restore stopped before its write is written again at the next launch")
        (hold, dock) = make(.absent, owed: "500 fixed absent")
        suite.expect(hold.reconcile(wanted: false) && dock.events == ["restart"] && owed() == nil,
                     "a restore stopped after its write restarts the Dock instead of forgetting it")
        (hold, dock) = make(.off, marker: absent, owed: "499")
        suite.expect(hold.reconcile(wanted: true) && dock.events.isEmpty && owed() == nil,
                     "a Dock that restarted since has read the preference, so no restart is owed")
        (hold, dock) = make(.on, marker: on)
        suite.expect(hold.reconcile(wanted: false) && dock.events.isEmpty && dock.value == .on
                     && defaults.object(forKey: marker) == nil,
                     "rearranging the user turned back on themselves is kept and the marker forgotten")
        (hold, dock) = make(.absent, marker: on)
        suite.expect(hold.reconcile(wanted: false) && dock.events.isEmpty && dock.value == .absent,
                     "a key the user removed themselves is never written back")
        for start in [SpacesRearrangeSetting.off, .on] {
            (hold, dock) = make(start, marker: off)
            suite.expect(hold.restoreForRemoval() && dock.events.isEmpty && dock.value == start
                         && defaults.object(forKey: marker) == nil,
                         "removal over a hold that found rearranging off leaves the setting alone (reads: \(start))")
        }
        (hold, dock) = make(.off)
        suite.expect(hold.restoreForRemoval() && dock.events.isEmpty,
                     "removal with nothing owed succeeds without touching the Dock")
        (hold, dock) = make(.off, marker: absent)
        dock.restartSucceeds = false
        suite.expect(!hold.restoreForRemoval() && !hold.restoreForRemoval() && owed() == "500",
                     "a removal whose restart keeps failing never reports the restore as done")
        dock.restartSucceeds = true
        suite.expect(hold.restoreForRemoval() && owed() == nil && dock.value == .absent,
                     "a removal finishes once the owed restart runs")

        // MARK: Rearranging turned back on in System Settings

        defaults.set(true, forKey: available)
        for check in ["watch", "sync"] {
            defaults.set(true, forKey: enabled)
            (hold, dock) = make(.absent)
            dock.restartSucceeds = false
            _ = hold.reconcile(wanted: true)
            dock.value = .on
            dock.events = []
            let letGo = finishLetGo(check == "watch" ? hold.letGoIfRearrangingReturned() : hold.reconcile(wanted: true))
            suite.expect(letGo && dock.events.isEmpty && dock.value == .on && owed() == nil
                         && defaults.object(forKey: marker) == nil && !defaults.bool(forKey: enabled),
                         "a change made in System Settings lets go instead of holding again (\(check))")
            let relaunched = SpacesOrderHold(defaults: defaults, system: dock.system)
            suite.expect(relaunched.reconcile(wanted: defaults.bool(forKey: enabled)) && dock.events.isEmpty
                         && dock.value == .on,
                         "the next launch never turns rearranging off over that choice (\(check))")
        }
        defaults.set(true, forKey: enabled)
        (hold, dock) = make(.off, marker: absent)
        suite.expect(!hold.letGoIfRearrangingReturned() && dock.events.isEmpty
                     && defaults.string(forKey: marker) == absent,
                     "the check leaves a setting still held off alone")
        (hold, dock) = make(.absent)
        suite.expect(!hold.letGoIfRearrangingReturned() && dock.events.isEmpty,
                     "the check never turns rearranging off itself, so a hold is left to its own sync")
        defaults.set(false, forKey: available)
        (hold, dock) = make(.on, marker: absent)
        suite.expect(!hold.letGoIfRearrangingReturned() && defaults.string(forKey: marker) == absent,
                     "an uninstalled feature is left to its own sync, which restores or forgets")

        // The sync starts the watch, so the check needs no caller of its own.
        defaults.set(true, forKey: available)
        defaults.set(true, forKey: enabled)
        (hold, dock) = make(.off, marker: absent)
        dock.changeAfterFirstRead = .on
        hold.syncWithPreferences()
        let noticeDeadline = Date().addingTimeInterval(3)
        while defaults.bool(forKey: enabled) || defaults.object(forKey: marker) != nil, Date() < noticeDeadline {
            NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.activeSpaceDidChangeNotification,
                                                       object: nil)
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02))
        }
        suite.expect(defaults.object(forKey: marker) == nil && !defaults.bool(forKey: enabled)
                     && dock.events.isEmpty && dock.value == .on && dock.reads >= 2,
                     "a Space change after rearranging is turned back on turns the feature off")

        // MARK: Managed settings

        for wanted in [true, false] {
            (hold, dock) = make(.unsupported)
            suite.expect(hold.reconcile(wanted: wanted) && dock.events.isEmpty
                         && defaults.object(forKey: marker) == nil,
                         "a managed setting is never changed and never marked (wanted: \(wanted))")
        }

        // MARK: Following the toggle and the hub

        // A feature's keys survive its removal from the hub, so the toggle
        // alone must never keep rearranging off.
        func waitForMarker(_ expected: String?) -> Bool {
            let deadline = Date().addingTimeInterval(3)
            while defaults.string(forKey: marker) != expected, Date() < deadline { usleep(10_000) }
            return defaults.string(forKey: marker) == expected
        }
        defaults.set(true, forKey: enabled)
        defaults.set(true, forKey: available)
        (hold, dock) = make(.absent)
        hold.syncWithPreferences()
        suite.expect(dock.signals.wait(timeout: .now() + 3) == .success
                     && dock.signals.wait(timeout: .now() + 3) == .success
                     && dock.events == ["write(false)", "restart"] && defaults.string(forKey: marker) == absent,
                     "an installed feature with its toggle on keeps Spaces in place")
        defaults.set(false, forKey: available)
        (hold, dock) = make(.off, marker: absent)
        hold.syncWithPreferences()
        suite.expect(dock.signals.wait(timeout: .now() + 3) == .success
                     && dock.signals.wait(timeout: .now() + 3) == .success
                     && waitForMarker(nil)
                     && dock.events == ["write(nil)", "restart"],
                     "uninstalling the feature restores the setting even with its toggle still on")
        defaults.removeObject(forKey: enabled)
        defaults.removeObject(forKey: available)

        // MARK: Catalog

        let feature = AppFeature.spacesOrder
        suite.expect(feature.group == .windowsDock && feature.enabledKeys == [DefaultsKey.spacesOrderEnabled]
                     && feature.permissions.isEmpty && feature.energyProfile == .idle && !feature.isBeta,
                     "fixed Space order is an idle feature in the window and Dock group that needs no permission")
        suite.expect(feature.settingsDestination == FeatureSettingsDestination(.dock, sectionAnchor: .spacesOrder)
                     && SettingsSectionAnchor.spacesOrder.page == .dock
                     && FeatureVisibilitySupport.features(for: .dock).contains(.spacesOrder),
                     "fixed Space order has its own card on the Dock page")
        suite.expect(FeaturePreset.allCases.allSatisfy {
                         !$0.features.contains(.spacesOrder)
                             && !$0.enableKeys.contains(DefaultsKey.spacesOrderEnabled)
                     },
                     "no preset installs or turns on a feature that can restart the Dock")
        suite.expect(SettingsBackupSupport.machineStateKeys.isSuperset(of: [marker, restartPending])
                     && SettingsBackupSupport.exportKeys().isDisjoint(with: [marker, restartPending]),
                     "the restore marker and an owed restart belong to this Mac and never travel in a backup")
    }
}
