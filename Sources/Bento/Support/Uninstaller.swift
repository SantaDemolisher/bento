// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation
import ServiceManagement

/// `Bento --uninstall`: detaches the app from the system before its bundle is
/// removed from Terminal (fan helper, login item, sleep, Space rearranging).
/// Must run from the installed bundle, since `SMAppService.mainApp` is scoped
/// to the running app's bundle identifier.
enum Uninstaller {
    static func runAndExit() -> Never {
        // The fan helper daemon is registered separately from the login item.
        let detached = FanControlService.restoreAndUnregisterForRemoval()
        print(detached
              ? "UNINSTALL: fan helper daemon unregistered"
              : "UNINSTALL: fan helper daemon still registered")
        // No NSApp yet, so no password dialog: report only.
        if UserDefaults.standard.bool(forKey: DefaultsKey.sleepDisabledFlag) {
            let probe = Shell.run("/usr/bin/pmset", ["-g"])
            let restored = Sudoers.pmsetDisableSleep(false)
                || (probe.status == 0
                    && !SudoersSupport.sleepDisabled(inPmsetOutput: probe.output))
            print(restored
                  ? "UNINSTALL: normal sleep restored"
                  : "UNINSTALL: sleep is still disabled")
        }
        if SpacesOrderHold.hasPendingRestore {
            print(SpacesOrderHold.restoreForRemoval()
                  ? "UNINSTALL: Space rearranging restored"
                  : "UNINSTALL: Space arrangement restoration could not be confirmed")
        }
        do {
            try SMAppService.mainApp.unregister()
            print("UNINSTALL: login item unregistered")
        } catch {
            print("UNINSTALL: login item was not registered")
        }
        // Only a daemon left behind is a failure the caller cannot check itself.
        exit(detached ? EXIT_SUCCESS : EXIT_FAILURE)
    }
}
