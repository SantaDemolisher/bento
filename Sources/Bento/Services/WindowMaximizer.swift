// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import ApplicationServices
import Combine
import CoreGraphics

/// Makes the green traffic-light button maximize in the current Space instead
/// of entering macOS fullscreen.
final class WindowMaximizer: ObservableObject {
    static let shared = WindowMaximizer()

    @Published private(set) var isRunning = false

    private var tap: EventTap?
    private var pendingClick: ClickTarget?
    private var originalFrames: [CGWindowID: CGRect] = [:]
    private var maximizedFrames: [CGWindowID: CGRect] = [:]
    private var pendingFrames: [CGWindowID: CGRect] = [:]
    private var frameAnimations: [CGWindowID: Timer] = [:]
    private var assistiveModeSuspensions: [CGWindowID: EnhancedUserInterfaceSuspension] = [:]

    private let clickTolerance: CGFloat = 8
    private let frameTolerance: CGFloat = 4
    private let zoomAnimationDuration: TimeInterval = 0.22

    private init() {
        SessionActivity.shared.onChange { [weak self] _ in self?.syncWithPreferences() }
    }

    func syncWithPreferences() {
        let wanted = AppFeature.windowMaximizer.isAvailable
            && UserDefaults.standard.bool(forKey: DefaultsKey.windowMaximizeEnabled)
        wanted && EventTap.mayRun ? start() : stop()
    }

    func stop() {
        tap?.stop()
        tap = nil
        pendingClick = nil
        for timer in frameAnimations.values { timer.invalidate() }
        frameAnimations.removeAll()
        for suspension in assistiveModeSuspensions.values { suspension.resume() }
        assistiveModeSuspensions.removeAll()
        originalFrames.removeAll()
        maximizedFrames.removeAll()
        pendingFrames.removeAll()
        isRunning = false
    }

    private func start() {
        if let tap { return tap.resume() }
        tap = EventTap([.leftMouseDown, .leftMouseUp], lost: syncWithPreferences, handler: handle)
        isRunning = tap != nil
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        // Never touch Accessibility from inside the tap when it is not granted:
        // a revoked permission (System Settings, or the app's own "Clear all
        // permissions") would make the AX hit-test below hang and freeze input.
        guard AXIsProcessTrusted() else { return Unmanaged.passUnretained(event) }

        switch type {
        case .leftMouseDown:
            guard event.flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift]).isEmpty,
                  let target = target(at: event.location)
            else {
                pendingClick = nil
                return Unmanaged.passUnretained(event)
            }
            pendingClick = target
            return nil

        case .leftMouseUp:
            guard let target = pendingClick else { return Unmanaged.passUnretained(event) }
            pendingClick = nil
            if target.acceptsMouseUp(at: event.location, tolerance: clickTolerance) {
                if let fresh = self.target(at: event.location),
                   fresh.windowID == target.windowID {
                    if !toggle(fresh) {
                        pressNativeButtonIfSafe(fresh)
                    }
                } else {
                    pressNativeButtonIfSafe(target)
                }
            }
            return nil

        default:
            return Unmanaged.passUnretained(event)
        }
    }

    private func target(at point: CGPoint) -> ClickTarget? {
        guard let candidate = WindowServerTrafficLightHitTest.candidate(at: point, button: .zoom),
              !isExcluded(pid: candidate.pid),
              let window = windowUnder(point),
              window.axPID == candidate.pid,
              window.axBool("AXFullScreen") != true,
              let buttonFrame = greenButtonFrame(in: window, containing: point),
              let windowID = AXWindowResolver.windowID(for: window),
              let frame = window.axFrame
        else { return nil }

        return ClickTarget(window: window,
                           button: buttonFrame.button,
                           windowID: windowID,
                           frame: frame,
                           buttonFrame: buttonFrame.frame,
                           allowsNativeFallback: buttonFrame.allowsNativeFallback)
    }

    /// The list is read here rather than cached: this only runs for a press on
    /// a green button, and a restored backup needs no reload to take effect.
    private func isExcluded(pid: pid_t) -> Bool {
        let excluded = UserDefaults.standard.stringArray(forKey: DefaultsKey.windowMaximizeExcludedApps) ?? []
        guard !excluded.isEmpty else { return false }
        return WindowMaximizerSupport.excludes(
            bundleIdentifier: NSRunningApplication(processIdentifier: pid)?.bundleIdentifier,
            excludedBundleIdentifiers: excluded)
    }

    @discardableResult
    private func toggle(_ target: ClickTarget) -> Bool {
        guard let current = target.window.axFrame,
              let screen = bestScreen(for: current)
        else { return false }

        let maximized = NSScreen.flipped(screen.windowLayoutVisibleFrame)
        let savedOriginal = originalFrames[target.windowID]
        let savedMaximized = maximizedFrames[target.windowID]
        let pending = pendingFrames[target.windowID]
        // Revealing the strip may change its measured width before the second
        // click.
        let previousMaximized = savedMaximized ?? maximized
        let shouldRestore = pending.map { $0 == previousMaximized }
            ?? (current.isClose(to: previousMaximized, tolerance: frameTolerance)
                || current.isClose(to: maximized, tolerance: frameTolerance))
        if shouldRestore, let original = savedOriginal,
           original.size.width > 80,
           original.size.height > 80 {
            return changeFrame(to: original, of: target) { [weak self] success in
                if success {
                    self?.originalFrames.removeValue(forKey: target.windowID)
                    self?.maximizedFrames.removeValue(forKey: target.windowID)
                }
            }
        } else {
            originalFrames[target.windowID] = pending != nil && pending == savedOriginal
                ? savedOriginal : current
            maximizedFrames[target.windowID] = maximized
            if changeFrame(to: maximized, of: target, completion: { [weak self] success in
                if !success {
                    self?.originalFrames.removeValue(forKey: target.windowID)
                    self?.maximizedFrames.removeValue(forKey: target.windowID)
                }
            }) {
                return true
            }
            originalFrames[target.windowID] = savedOriginal
            maximizedFrames[target.windowID] = savedMaximized
            return false
        }
    }

    // The suspension lives in a dictionary rather than in the completion so a
    // superseding click or a stop() mid animation, which drop the completion,
    // cannot leave the app's assistive mode switched off.
    private func changeFrame(to frame: CGRect,
                             of target: ClickTarget,
                             completion: @escaping (Bool) -> Void) -> Bool {
        guard let start = target.window.axFrame, target.window.axCanSet(kAXPositionAttribute),
              target.window.axCanSet(kAXSizeAttribute) else { return false }
        frameAnimations.removeValue(forKey: target.windowID)?.invalidate()
        assistiveModeSuspensions.removeValue(forKey: target.windowID)?.resume()
        assistiveModeSuspensions[target.windowID] = EnhancedUserInterfaceSuspension.suspend(forAppOf: target.window)
        pendingFrames[target.windowID] = frame
        DeskService.shared.personMoved(target.windowID) // Bento: desks
        animateFrame(frame, from: start, on: target.window, windowID: target.windowID) { [weak self] success in
            self?.pendingFrames.removeValue(forKey: target.windowID)
            self?.assistiveModeSuspensions.removeValue(forKey: target.windowID)?.resume()
            DeskService.shared.personMoved(target.windowID) // Bento: desks
            completion(success)
        }
        return true
    }

    private func animateFrame(_ targetFrame: CGRect,
                              from start: CGRect,
                              on window: AXUIElement,
                              windowID: CGWindowID,
                              completion: @escaping (Bool) -> Void) {
        let startedAt = Date()
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] timer in
            guard let self else {
                timer.invalidate()
                return
            }

            let elapsed = Date().timeIntervalSince(startedAt)
            let progress = min(1, elapsed / self.zoomAnimationDuration)
            let eased = CGFloat(1 - pow(1 - progress, 3))
            _ = self.applyFrame(start.interpolated(to: targetFrame, progress: eased), on: window)

            guard progress >= 1 else { return }
            timer.invalidate()
            self.frameAnimations[windowID] = nil
            self.settleFrame(targetFrame, on: window, windowID: windowID,
                             fallback: start, attempt: 0, completion: completion)
        }
        timer.tolerance = 0.004
        frameAnimations[windowID] = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func windowUnder(_ point: CGPoint) -> AXUIElement? {
        guard let element = AXUIElement.under(point) else { return nil }
        element.axTimeout(0.35)
        let window = element.axEnclosingWindow
        window?.axTimeout(0.35)
        return window
    }

    private func greenButtonFrame(in window: AXUIElement, containing point: CGPoint) -> ButtonFrame? {
        for entry in [
            (attribute: kAXZoomButtonAttribute, allowsNativeFallback: true),
            (attribute: kAXFullScreenButtonAttribute, allowsNativeFallback: false)
        ] {
            guard let button = window.axElement(entry.attribute),
                  button.axBool(kAXEnabledAttribute) != false,
                  let frame = button.axFrame,
                  frame.insetBy(dx: -3, dy: -3).contains(point)
            else { continue }
            return ButtonFrame(button: button,
                               frame: frame,
                               allowsNativeFallback: entry.allowsNativeFallback)
        }
        return nil
    }

    // Some apps commit Accessibility size changes with a short delay, so reading
    // the frame right after setting it can still return the old value.
    private func settleFrame(_ target: CGRect,
                             on window: AXUIElement,
                             windowID: CGWindowID,
                             fallback: CGRect,
                             attempt: Int,
                             completion: @escaping (Bool) -> Void) {
        guard applyFrame(target, on: window) else {
            restoreFrame(fallback, on: window)
            completion(false)
            return
        }
        if let actual = window.axFrame,
           WindowMaximizerSupport.overshoots(actual.size, target: target.size) {
            let approach = WindowMaximizerSupport.approachOrigin(for: target.origin, tolerance: frameTolerance)
            _ = applyFrame(CGRect(origin: approach, size: target.size), on: window)
            _ = applyFrame(target, on: window)
        }
        if let actual = window.axFrame, actual.isClose(to: target, tolerance: frameTolerance) {
            completion(true)
            return
        }
        guard attempt < 2 else {
            restoreFrame(fallback, on: window)
            completion(false)
            return
        }
        let timer = Timer(timeInterval: 0.15, repeats: false) { [weak self] _ in
            guard let self else {
                completion(false)
                return
            }
            self.frameAnimations[windowID] = nil
            if let actual = window.axFrame, actual.isClose(to: target, tolerance: self.frameTolerance) {
                completion(true)
            } else {
                self.settleFrame(target, on: window, windowID: windowID,
                                 fallback: fallback, attempt: attempt + 1, completion: completion)
            }
        }
        frameAnimations[windowID] = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func applyFrame(_ frame: CGRect, on window: AXUIElement) -> Bool {
        let positioned = window.axMove(to: frame.origin)
        let sized = window.axResize(to: frame.size)
        let repositioned = positioned && window.axMove(to: frame.origin)
        return positioned && sized && repositioned
    }

    private func restoreFrame(_ frame: CGRect, on window: AXUIElement) {
        window.axMove(to: frame.origin)
        window.axResize(to: frame.size)
        window.axMove(to: frame.origin)
    }

    private func pressNativeButtonIfSafe(_ target: ClickTarget) {
        guard target.allowsNativeFallback else { return }
        target.button.axPerform(kAXPressAction)
    }

    private func bestScreen(for frame: CGRect) -> NSScreen? {
        let screens = NSScreen.screens
        return WindowLayoutGeometry.bestDisplayIndex(for: NSScreen.flipped(frame), frames: screens.map(\.frame))
            .map { screens[$0] }
    }
}

private struct ClickTarget {
    let window: AXUIElement
    let button: AXUIElement
    let windowID: CGWindowID
    let frame: CGRect
    let buttonFrame: CGRect
    let allowsNativeFallback: Bool

    func acceptsMouseUp(at point: CGPoint, tolerance: CGFloat) -> Bool {
        buttonFrame.insetBy(dx: -tolerance, dy: -tolerance).contains(point)
    }
}

private struct ButtonFrame {
    let button: AXUIElement
    let frame: CGRect
    let allowsNativeFallback: Bool
}
