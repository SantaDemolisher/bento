// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import CoreGraphics
import Foundation

enum DockClickAction: Equatable {
    case minimize
    case restore
    case hide
    case cycleWindows
    case passThrough
}

/// What a click should do given the app's last handled click.
enum DockClickRepeatDecision: Equatable {
    /// Inside the double-click gap: do nothing, or an accidental double-click
    /// would toggle twice and look like the click bounced.
    case swallow
    /// The opposite of the last action, from our own record: mid-animation AX
    /// state is ambiguous and would re-fire the same action.
    case toggle(DockClickAction)
    /// No recent action: derive from the app's actual window state.
    case deriveFromState
}

/// One running process behind a Dock tile, reduced to what pairing a tile with
/// an instance needs.
struct DockAppInstance: Equatable {
    let pid: pid_t
    /// Seconds since the reference date, or nil (sorts oldest, keeping a stable slot).
    let launchTime: TimeInterval?
}

/// A Dock tile and the process it was paired with.
struct DockTilePairing<Tile> {
    let tile: Tile
    let pid: pid_t
    /// The process's start time, so a pid the system later hands to another
    /// instance does not inherit the tile.
    let launchTime: TimeInterval?
}

extension DockTilePairing: Equatable where Tile: Equatable {}

enum DockClickSupport {
    /// Local and published builds are never targets of each other's tap.
    static func isOwnBundleIdentifier(_ bundleIdentifier: String?) -> Bool {
        bundleIdentifier == "com.sachinmitra.bento"
            || bundleIdentifier == "com.sachinmitra.bento.dev"
    }

    /// The Option-Command-M chord is not unique to Minimize All. Only the
    /// standard menu action identifier proves that pressing it is safe.
    static func isVerifiedMinimizeAll(commandCharacter: String?,
                                      modifiers: Int?,
                                      identifier: String?) -> Bool {
        commandCharacter?.uppercased() == "M"
            && modifiers == 2
            && identifier == "miniaturizeAll:"
    }

    /// Clicks closer together than this count as one intent.
    static let repeatClickGap: TimeInterval = 0.25

    /// After a handled click, how long a follow-up click keeps toggling from
    /// our own record instead of trusting the still-settling AX state.
    static let toggleIntentWindow: TimeInterval = 1.5

    /// How far the cursor may wander during a press and still count as a
    /// click; past this the press is a Dock icon drag.
    static let dragSlop: CGFloat = 6

    static func isDragMovement(from origin: CGPoint, to point: CGPoint) -> Bool {
        let dx = point.x - origin.x, dy = point.y - origin.y
        return (dx * dx + dy * dy).squareRoot() > dragSlop
    }

    /// Delay before sweeping up windows Minimize All left behind, once the
    /// batched animation has settled.
    static let minimizeSweepDelay: TimeInterval = 0.9

    /// How long after a Minimize All menu press the per-window check runs, for
    /// apps that report success but leave their windows up.
    static let minimizeMenuVerifyDelay: TimeInterval = 0.35

    /// Delay before re-asserting a restore on windows whose minimize was still
    /// in flight when the restore clicked in.
    static let restoreSweepDelay: TimeInterval = 0.6

    /// The order a restore walks a minimized batch: indices into `ids`, first
    /// restored to last, duplicates dropped. The window frontmost in the captured
    /// `frontToBack` comes last so it lands on top without a re-raise (#357);
    /// without a capture, `preferredFront` is moved to the end.
    static func restoreSequence(ids: [CGWindowID?],
                                frontToBack: [CGWindowID],
                                preferredFront: CGWindowID? = nil) -> [Int] {
        var seen = Set<CGWindowID>()
        var candidates: [Int] = []
        for (index, id) in ids.enumerated() {
            if let id {
                guard !seen.contains(id) else { continue }
                seen.insert(id)
            }
            candidates.append(index)
        }

        guard !frontToBack.isEmpty else {
            guard let preferredFront,
                  let frontSlot = candidates.firstIndex(where: { ids[$0] == preferredFront })
            else { return candidates }
            candidates.append(candidates.remove(at: frontSlot))
            return candidates
        }

        // Windows missing from the captured order count as rearmost.
        func depth(_ index: Int) -> Int {
            guard let id = ids[index], let depth = frontToBack.firstIndex(of: id)
            else { return frontToBack.count }
            return depth
        }
        return candidates.sorted { first, second in
            let firstDepth = depth(first), secondDepth = depth(second)
            if firstDepth != secondDepth { return firstDepth > secondDepth }
            return first < second
        }
    }

    /// Whether a captured minimize still speaks for the app: at least one
    /// window it named is still down. Restoring another way leaves it stale.
    static func capturedMinimizeStillHolds(captured: [CGWindowID],
                                           stillMinimized: Set<CGWindowID>) -> Bool {
        captured.contains { stillMinimized.contains($0) }
    }

    static func repeatDecision(lastAction: DockClickAction?,
                               elapsed: TimeInterval?) -> DockClickRepeatDecision {
        guard let lastAction, let elapsed, elapsed < toggleIntentWindow else { return .deriveFromState }
        if elapsed < repeatClickGap { return .swallow }
        switch lastAction {
        case .minimize: return .toggle(.restore)
        case .restore: return .toggle(.minimize)
        case .hide, .cycleWindows, .passThrough: return .deriveFromState
        }
    }

    /// Whether the app counts as having windows to minimize. AX-blind apps
    /// (Java/Eclipse, issue #200) list no windows while the window server shows
    /// them; Minimize All needs no per-window AX, so it still engages.
    static func effectiveHasUnminimized(unminimizedCount: Int,
                                        minimizedCount: Int,
                                        windowServerSeesWindows: Bool) -> Bool {
        unminimizedCount > 0 || (minimizedCount == 0 && windowServerSeesWindows)
    }

    /// Which of the app's windows a cycling click rotates through, as indices
    /// into `windowIDs`, front to back. Only windows on the current Space count;
    /// both the decision and the raise use this list (issue #1204).
    static func cycleCandidateIndices(windowIDs: [CGWindowID?],
                                      onScreenFrontToBack: [CGWindowID]) -> [Int] {
        var depths: [(index: Int, depth: Int)] = []
        for (index, id) in windowIDs.enumerated() {
            guard let id, let depth = onScreenFrontToBack.firstIndex(of: id) else { continue }
            depths.append((index, depth))
        }
        return depths.sorted { $0.depth < $1.depth }.map(\.index)
    }

    /// Dock click actions for the active app. Restore only reclaims what this
    /// feature minimized (`ownsMinimize`); modifier clicks keep the Dock's own
    /// behaviour, and fullscreen windows only allow the app-level hide.
    static func action(appIsFrontmost: Bool,
                       hasUnminimizedWindows: Bool,
                       hasMinimizedWindows: Bool,
                       hasFullscreenWindows: Bool,
                       hasModifiers: Bool,
                       minimizeEnabled: Bool = true,
                       hideEnabled: Bool = false,
                       cycleWindowsEnabled: Bool = false,
                       cycleCandidateCount: Int = 0,
                       ownsMinimize: Bool = false) -> DockClickAction {
        guard !hasModifiers else { return .passThrough }
        if cycleWindowsEnabled, appIsFrontmost, !hasFullscreenWindows, cycleCandidateCount > 1 {
            return .cycleWindows
        }
        // A frontmost app with no windows (Finder after a desktop click) leaves
        // the click to the Dock, which opens a new window.
        if hideEnabled, appIsFrontmost, hasUnminimizedWindows || hasMinimizedWindows { return .hide }
        guard !hasFullscreenWindows else { return .passThrough }
        if minimizeEnabled, appIsFrontmost, hasUnminimizedWindows { return .minimize }
        if minimizeEnabled, ownsMinimize, !hasUnminimizedWindows, hasMinimizedWindows { return .restore }
        return .passThrough
    }

    /// Cheap geometric gate before any AX hit-test, in top-left coordinates.
    /// With a reserved Dock strip the click must land inside it; otherwise
    /// (auto-hide, Dock on another display) a generous edge band applies.
    static func dockStripContains(_ point: CGPoint,
                                  screenFrame: CGRect,
                                  visibleFrame: CGRect,
                                  fallbackMargin: CGFloat = 120) -> Bool {
        // Edge coordinates can land fractionally outside the screen.
        guard screenFrame.insetBy(dx: -8, dy: -8).contains(point) else { return false }

        let bottomGap = screenFrame.maxY - visibleFrame.maxY
        let leftGap = visibleFrame.minX - screenFrame.minX
        let rightGap = screenFrame.maxX - visibleFrame.maxX
        let reserved: CGFloat = 8

        if bottomGap > reserved || leftGap > reserved || rightGap > reserved {
            if bottomGap > reserved, point.y >= visibleFrame.maxY - 2 { return true }
            if leftGap > reserved, point.x <= visibleFrame.minX + 2 { return true }
            if rightGap > reserved, point.x >= visibleFrame.maxX - 2 { return true }
            return false
        }

        return point.y >= screenFrame.maxY - fallbackMargin
            || point.x <= screenFrame.minX + fallbackMargin
            || point.x >= screenFrame.maxX - fallbackMargin
    }

    /// A visible Dock strip must contain the point. Covering windows may pass
    /// input through, so only then does an AX hit-test decide.
    static func dockOwnsPoint(_ point: CGPoint,
                              windows: [MouseAppExceptionSupport.Window],
                              dockProcessID: pid_t,
                              dockLayer: Int,
                              ownProcessID: pid_t,
                              accessibilityHitProcessID: () -> pid_t?) -> Bool {
        var isCovered = false
        for window in windows where window.alpha > 0 {
            let isDockStrip = window.processID == dockProcessID && window.layer == dockLayer
            let contains = isDockStrip
                ? window.frame.insetBy(dx: -8, dy: -8).contains(point)
                : window.frame.contains(point)
            guard contains else { continue }
            if window.processID == ownProcessID { continue }
            if isDockStrip {
                return !isCovered || accessibilityHitProcessID() == dockProcessID
            }
            isCovered = true
        }
        return false
    }

    /// Which instance each Dock tile of a bundle stands for.
    ///
    /// Apps running as several processes get a tile each, and nothing on a tile
    /// names its process. The Dock adds tiles in launch order and keeps each
    /// tile bound to its process when dragged (a dragged tile is a new element).
    /// So existing pairings hold while tile and process both exist; what is left
    /// pairs by launch order (ties on pid), but only from a complete read with
    /// matching counts. An unpaired tile's click is left to the Dock.
    static func pairTiles<Tile: Equatable>(_ tiles: [Tile],
                                           instances: [DockAppInstance],
                                           previous: [DockTilePairing<Tile>],
                                           complete: Bool = true) -> [DockTilePairing<Tile>] {
        var pairings: [DockTilePairing<Tile>] = []
        for pairing in previous
        where instances.contains(where: { $0.pid == pairing.pid && $0.launchTime == pairing.launchTime })
            && tiles.contains(pairing.tile)
            && !pairings.contains(where: { $0.pid == pairing.pid || $0.tile == pairing.tile }) {
            pairings.append(pairing)
        }
        guard canPairByOrder(tileCount: tiles.count, instanceCount: instances.count, complete: complete)
        else { return pairings }
        let freeTiles = tiles.filter { tile in !pairings.contains { $0.tile == tile } }
        let freeInstances = instances
            .filter { instance in !pairings.contains { $0.pid == instance.pid } }
            .sorted { first, second in
                let firstTime = first.launchTime ?? -.infinity
                let secondTime = second.launchTime ?? -.infinity
                if firstTime != secondTime { return firstTime < secondTime }
                return first.pid < second.pid
            }
        for (tile, instance) in zip(freeTiles, freeInstances) {
            pairings.append(DockTilePairing(tile: tile, pid: instance.pid, launchTime: instance.launchTime))
        }
        return pairings
    }

    /// Whether a read is whole and settled enough to pair new tiles by order.
    static func canPairByOrder(tileCount: Int, instanceCount: Int, complete: Bool) -> Bool {
        complete && tileCount == instanceCount
    }

    /// Whether the one running instance stands behind this tile: a tile reading
    /// not running only loses it when another tile of the app reads running.
    static func soleInstanceIsBehindTile(tileReadsRunning: Bool,
                                         anotherTileReadsRunning: () -> Bool) -> Bool {
        tileReadsRunning || !anotherTileReadsRunning()
    }

    /// When an instance started, as seconds since the reference date. Kernel
    /// start time first: Launch Services dates only the apps it opened.
    static func launchTime(processStartMicroseconds: UInt64?, launchDate: Date?) -> TimeInterval? {
        if let processStartMicroseconds {
            return Date(timeIntervalSince1970: Double(processStartMicroseconds) / 1_000_000)
                .timeIntervalSinceReferenceDate
        }
        return launchDate?.timeIntervalSinceReferenceDate
    }
}
