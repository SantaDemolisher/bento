// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import CoreGraphics

/// Exercise the production toggle without changing any real window or setting.
enum WindowStageManagerMaximizerTests {
    struct Screen { var windowLayoutVisibleFrame: CGRect }
    enum NSScreen {
        static func flipped(_ rect: CGRect) -> CGRect {
            CGRect(x: rect.minX, y: 900 - rect.maxY, width: rect.width, height: rect.height)
        }
    }
    struct Window { unowned let host: Fixture; var axFrame: CGRect? { host.current } }
    struct ClickTarget { let window: Window; let windowID: CGWindowID = 1 }

    class Fixture {
        var originalFrames: [CGWindowID: CGRect] = [:]
        var maximizedFrames: [CGWindowID: CGRect] = [:]
        var pendingFrames: [CGWindowID: CGRect] = [:]
        let frameTolerance: CGFloat = 4
        var current = CGRect(origin: CGPoint(x: 250, y: 180), size: CGSize(width: 600, height: 450))
        var screen = Screen(windowLayoutVisibleFrame: CGRect(x: 75, y: 0, width: 1365, height: 875))
        var acceptsChange = true
        var animates = false
        var finishAnimation: (() -> Void)?
        func bestScreen(for frame: CGRect) -> Screen? { screen }
        func changeFrame(to frame: CGRect, of target: ClickTarget,
                         completion: @escaping (Bool) -> Void) -> Bool {
            guard acceptsChange else { return false }
            if animates {
                pendingFrames[target.windowID] = frame
                finishAnimation = { [weak self] in
                    self?.pendingFrames[target.windowID] = nil
                    self?.current = frame
                    completion(true)
                }
                current = current.interpolated(to: frame, progress: 0.5)
            } else {
                current = frame
                completion(true)
            }
            return true
        }
    }

    static func run(_ suite: TestSuite) {
        let host = Host()
        let original = host.current
        let target = ClickTarget(window: Window(host: host))
        suite.expect(host.toggle(target) && host.current.origin == CGPoint(x: 75, y: 25)
                && host.current.size == CGSize(width: 1365, height: 875),
                     "the green button uses the Stage Manager layout frame in AX coordinates")
        host.screen.windowLayoutVisibleFrame = CGRect(x: 136, y: 0, width: 1304, height: 875)
        suite.expect(host.toggle(target) && host.current == original
                && host.originalFrames.isEmpty && host.maximizedFrames.isEmpty,
                     "the second green click restores the original after a previously covered strip becomes measurable")
        suite.expect(host.toggle(target) && host.current.origin.x == 136,
                     "the next maximize uses the newly measured strip")
        host.screen.windowLayoutVisibleFrame = CGRect(x: 0, y: 0, width: 1440, height: 875)
        suite.expect(host.toggle(target) && host.current == original,
                     "turning Stage Manager off between green clicks still restores the original")
        let manual = CGRect(origin: CGPoint(x: 400, y: 200), size: CGSize(width: 500, height: 400))
        _ = host.toggle(target)
        host.current = manual
        suite.expect(host.toggle(target) && host.originalFrames[target.windowID] == manual
                && host.toggle(target) && host.current == manual,
                     "a manual resize starts a new maximize/restore pair")
        host.acceptsChange = false
        suite.expect(!host.toggle(target) && host.originalFrames.isEmpty && host.maximizedFrames.isEmpty,
                     "a rejected maximize leaves no stale restore state")

        let rapid = Host()
        rapid.animates = true
        let rapidTarget = ClickTarget(window: Window(host: rapid))
        let rapidOriginal = rapid.current
        suite.expect(rapid.toggle(rapidTarget) && rapid.current != rapid.pendingFrames[rapidTarget.windowID]
                && rapid.toggle(rapidTarget) && rapid.pendingFrames[rapidTarget.windowID] == rapidOriginal,
                     "clicking during maximize reverses to the original frame")
        suite.expect(rapid.toggle(rapidTarget) && rapid.pendingFrames[rapidTarget.windowID] == rapid.maximizedFrames[rapidTarget.windowID]
                && rapid.originalFrames[rapidTarget.windowID] == rapidOriginal,
                     "clicking during restore resumes maximize without replacing the original frame")
        rapid.finishAnimation?()
        suite.expect(rapid.toggle(rapidTarget), "a completed maximize can still be restored")
        rapid.finishAnimation?()
        suite.expect(rapid.current == rapidOriginal && rapid.originalFrames.isEmpty && rapid.pendingFrames.isEmpty,
                     "rapid reversals restore the original geometry and clear the animation state")
    }
}
