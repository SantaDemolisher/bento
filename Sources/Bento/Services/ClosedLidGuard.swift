// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Darwin
import Foundation

/// Turns lid sleep back on if Bento dies during a closed-lid session. The
/// setting outlives the app, so a crash with the lid shut would otherwise keep
/// the Mac running in a bag until Bento is opened again.
///
/// A small shell waits on a pipe only Bento holds. A line means sleep is back
/// on and nothing is left to do; the pipe closing without one means Bento is
/// gone. It uses no processor time while it waits.
final class ClosedLidGuard {
    private var pipe: Int32?
    private var child: pid_t = 0
    private let script: String

    init(script: String = ClosedLidGuard.script()) { self.script = script }

    /// The commands are the ones the closed-lid rule already allows. macOS does
    /// not look at the lid again by itself, so a lid still shut asks for sleep,
    /// unless macOS keeps the Mac on for a display.
    static func script(sudo: String = "/usr/bin/sudo", pmset: String = "/usr/bin/pmset",
                       ioreg: String = "/usr/sbin/ioreg", pause: String = "2") -> String {
        """
        read -r done && exit 0
        tries=0
        until '\(sudo)' -n '\(pmset)' disablesleep 0; do
          tries=$((tries + 1)); [ $tries -ge 5 ] && exit 1
          sleep \(pause)
        done
        for check in 1 2 3 4 5; do
          sleep \(pause)
          lid=$('\(ioreg)' -r -d 1 -c IOPMrootDomain)
          case "$lid" in *'"AppleClamshellState" = Yes'*) ;; *) exit 0 ;; esac
          case "$lid" in *'"AppleClamshellCausesSleep" = Yes'*) exec '\(pmset)' sleepnow ;; esac
        done
        """
    }

    func arm() -> Bool {
        guard pipe == nil else { return true }
        var ends: [Int32] = [0, 0]
        guard Darwin.pipe(&ends) == 0 else { return false }
        defer { close(ends[0]) }
        // No other child may hold the pipe open, and a guard that was itself
        // killed must not take Bento down when it is told to stop.
        _ = ends.map { fcntl($0, F_SETFD, FD_CLOEXEC) }
        _ = fcntl(ends[1], F_SETNOSIGPIPE, 1)
        guard let started = try? DetachedProcess.spawn("/bin/sh", ["-c", script], input: ends[0]) else {
            close(ends[1])
            return false
        }
        (pipe, child) = (ends[1], started)
        return true
    }

    /// Lid sleep is on again.
    func disarm() {
        guard let pipe else { return }
        _ = write(pipe, "\n", 1)
        letGo()
    }

    /// Closes the pipe as the end of the process does.
    func letGo() {
        guard let pipe else { return }
        close(pipe)
        self.pipe = nil
        let child = child
        DispatchQueue.global(qos: .utility).async { waitpid(child, nil, 0) }
    }
}
