// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import ApplicationServices
import Foundation

enum AutoQuitWindowEvent: Equatable {
    case windowDestroyed
    case appHidden
    case appDeactivated
    case appActivated
    case mainWindowChanged
    case focusedWindowChanged
    case windowCreated
    case windowDeminiaturized
    case appShown
    case other
}

enum AutoQuitSupport {
    private static let hostBundleIdentifierKey = "CrBundleIdentifier"
    /// Guest-app windows run as generated helper apps outside their container;
    /// these identifiers are the only link back to the app the user excepted.
    private static let guestWindowHostBundleIdentifier = "com.parallels.desktop.console"
    private static let guestWindowBundleIdentifierPrefix = "com.parallels.winapp."

    /// QWERTY W key, a fallback when the event carries no typed character.
    static let commandWKeyCode: Int64 = 13

    static func shouldScheduleWindowCheck(for event: AutoQuitWindowEvent,
                                          hasRecentCloseRequest: Bool) -> Bool {
        switch event {
        case .windowDestroyed:
            return true
        case .appHidden:
            return hasRecentCloseRequest
        default:
            return false
        }
    }

    /// Every found user window needs a registered destroy notification; an app
    /// that has shown no window yet also retries, for apps slow to open one.
    static func needsWindowWatchRetry(registeredWindows: Int,
                                      listedWindows: Int,
                                      foundUserWindow: Bool,
                                      hadPriorWindows: Bool = false) -> Bool {
        if foundUserWindow {
            return registeredWindows < max(listedWindows, 1)
        }
        return !hadPriorWindows && registeredWindows == 0
    }

    /// Whether adding a window notification left the observer watching for it;
    /// already registered counts, since every refresh registers again.
    static func isWindowNotificationRegistered(_ result: AXError) -> Bool {
        result == .success || result == .notificationAlreadyRegistered
    }

    static func shouldQuitAfterWindowCheck(hadWindows: Bool,
                                           appIsTerminated: Bool,
                                           appIsExcepted: Bool,
                                           appIsHidden: Bool,
                                           hiddenByCloseRequest: Bool,
                                           hasKnownMinimizedWindow: Bool,
                                           hasUserFacingWindow: Bool) -> Bool {
        guard hadWindows, !appIsTerminated, !appIsExcepted else { return false }
        if appIsHidden && !hiddenByCloseRequest { return false }
        if hasKnownMinimizedWindow { return false }
        return !hasUserFacingWindow
    }

    /// An exception for an app also covers UI processes bundled inside it.
    static func isExcepted(bundleIdentifier: String?,
                           bundleURL: URL?,
                           exceptions: [String]) -> Bool {
        if let bundleIdentifier, exceptions.contains(bundleIdentifier) { return true }
        if let bundleIdentifier,
           bundleIdentifier.hasPrefix(guestWindowBundleIdentifierPrefix),
           exceptions.contains(guestWindowHostBundleIdentifier) {
            return true
        }
        guard var url = bundleURL?.standardizedFileURL.deletingLastPathComponent() else { return false }

        while url.path != "/" {
            if url.pathExtension.caseInsensitiveCompare("app") == .orderedSame,
               let containingIdentifier = Bundle(url: url)?.bundleIdentifier,
               exceptions.contains(containingIdentifier) {
                return true
            }
            let parent = url.deletingLastPathComponent()
            guard parent != url else { break }
            url = parent
        }
        return false
    }

    /// Apps that declare this host in their metadata depend on it, so the
    /// host must not quit while one runs.
    static func hasDependentApplication(hostBundleIdentifier: String?,
                                        applicationBundleURLs: [URL]) -> Bool {
        guard let hostBundleIdentifier, !hostBundleIdentifier.isEmpty else { return false }
        return applicationBundleURLs.contains { bundleURL in
            Bundle(url: bundleURL)?.object(forInfoDictionaryKey: hostBundleIdentifierKey) as? String
                == hostBundleIdentifier
        }
    }

    /// Exemptions always win over an explicit menu bar app choice. Permission
    /// to quit belongs only to the selected bundle, never to its nested helpers.
    static func isQuitExempt(bundleIdentifier: String?,
                             bundleURL: URL?,
                             isInDock: Bool,
                             exceptions: [String],
                             dockApps: [String]) -> Bool {
        if isExcepted(bundleIdentifier: bundleIdentifier,
                      bundleURL: bundleURL,
                      exceptions: Defaults.mandatoryAutoQuitExceptionBundleIDs + exceptions) {
            return true
        }
        let allowsMenuBarQuit = bundleIdentifier.map { dockApps.contains($0) } ?? false
        return isBackgroundApp(bundleURL: bundleURL,
                               isInDock: isInDock,
                               allowsMenuBarQuit: allowsMenuBarQuit)
    }

    /// Menu bar apps stay exempt unless the user explicitly selected them
    /// (#2516, #1824); background-only apps are always exempt.
    static func isBackgroundApp(bundleURL: URL?,
                                isInDock: Bool,
                                allowsMenuBarQuit: Bool = false) -> Bool {
        guard let bundleURL, let bundle = Bundle(url: bundleURL) else { return false }
        return bundleFlag("LSBackgroundOnly", in: bundle)
            || (bundleFlag("LSUIElement", in: bundle) && (!allowsMenuBarQuit || !isInDock))
    }

    /// The picker offers only apps whose default exemption this choice can lift.
    static func canAllowMenuBarQuit(bundleURL: URL?) -> Bool {
        guard let bundleURL, let bundle = Bundle(url: bundleURL) else { return false }
        return bundleFlag("LSUIElement", in: bundle) && !bundleFlag("LSBackgroundOnly", in: bundle)
    }

    private static func bundleFlag(_ key: String, in bundle: Bundle) -> Bool {
        (bundle.object(forInfoDictionaryKey: key) as? NSNumber)?.boolValue
            ?? (bundle.object(forInfoDictionaryKey: key) as? NSString)?.boolValue
            ?? false
    }

    static func isCommandW(keyCode: Int64, command: Bool, control: Bool) -> Bool {
        keyCode == commandWKeyCode && command && !control
    }

    /// A click AX names as one of these is never a close.
    static func isWindowButtonOtherThanClose(subrole: String?) -> Bool {
        guard let subrole else { return false }
        return [kAXMinimizeButtonSubrole, kAXZoomButtonSubrole, kAXFullScreenButtonSubrole].contains(subrole)
    }

    /// Phone stays a mandatory exception but is hidden when not installed, so
    /// no raw bundle id shows in the list.
    static func shouldDisplayException(bundleID: String, isInstalled: Bool) -> Bool {
        if bundleID == Defaults.phoneBundleIdentifier { return isInstalled }
        return true
    }

    static func visibleExceptions(_ bundleIDs: [String],
                                  isInstalled: (String) -> Bool) -> [String] {
        bundleIDs.filter { shouldDisplayException(bundleID: $0, isInstalled: isInstalled($0)) }
    }

    /// What one window the window server lists says about its app.
    enum WindowServerWindowRole: Equatable {
        /// On screen and visible: the app is still in use.
        case shownOnScreen
        /// A normal window the screen isn't showing; see `offscreenWindowKeepsAppAlive`.
        case normalWindowOffScreen
        /// Says nothing about the app.
        case unrelated
    }

    /// How the window check reads one window of the app or of a helper drawing
    /// for it. Normal windows sit at layer 0; right before a quit, anything else
    /// on screen counts too (floating control bars #2941, slideshows #1721, Open
    /// panels #1869).
    static func windowServerWindowRole(layer: Int,
                                       alpha: Double,
                                       width: Double,
                                       height: Double,
                                       isOnScreen: Bool,
                                       isAppsOwnWindow: Bool,
                                       countsEverythingShown: Bool) -> WindowServerWindowRole {
        guard alpha > 0, width >= 80, height >= 80 else { return .unrelated }
        if isAppsOwnWindow, layer == 0 {
            return isOnScreen ? .shownOnScreen : .normalWindowOffScreen
        }
        // Below layer 0 are the desktop's own levels, never an app in use.
        guard countsEverythingShown, isOnScreen, layer >= 0 else { return .unrelated }
        return .shownOnScreen
    }

    /// Whether an off-screen window still counts: one on another Space does,
    /// one the app hid on the visible Space doesn't (#2696). Unknown Space
    /// membership keeps the app alive; check minimized windows first.
    static func offscreenWindowKeepsAppAlive(windowSpaces: [UInt64]?,
                                             visibleSpaces: Set<UInt64>?) -> Bool {
        guard let windowSpaces else { return true }
        guard !windowSpaces.isEmpty else { return false }
        guard let visibleSpaces, !visibleSpaces.isEmpty else { return true }
        return SpaceHopSupport.isParkedOnHiddenSpace(windowSpaces: windowSpaces,
                                                     visibleSpaces: visibleSpaces)
    }

    /// Whether the window server's list still holds a user window of the app
    /// at `pid`. System lookups come in as closures. Minimized (or unknown)
    /// windows keep the app running, since AX may not see them (#3249).
    static func windowListHasUserWindow(_ windows: [[String: Any]],
                                        pid: pid_t,
                                        countsEverythingShown: Bool,
                                        processDrawsForApp: (pid_t) -> Bool,
                                        windowIsMinimized: (CGWindowID) -> Bool?,
                                        visibleSpaces: () -> Set<UInt64>?,
                                        windowSpaces: (CGWindowID) -> [UInt64]?) -> Bool {
        var shownSpaces: Set<UInt64>?
        var askedForVisibleSpaces = false
        // One answer per process: every window of a process shares it.
        var drawsForApp: [pid_t: Bool] = [:]

        for window in windows {
            guard let ownerPID = (window[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  ownerPID == pid || countsEverythingShown,
                  let layer = (window[kCGWindowLayer as String] as? NSNumber)?.intValue,
                  let bounds = window[kCGWindowBounds as String] as? [String: Any],
                  let width = (bounds["Width"] as? NSNumber)?.doubleValue,
                  let height = (bounds["Height"] as? NSNumber)?.doubleValue else { continue }
            let isOnScreen = (window[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue
                ?? (window[kCGWindowIsOnscreen as String] as? Bool)
                ?? false
            let role = windowServerWindowRole(
                layer: layer,
                alpha: (window[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1,
                width: width,
                height: height,
                isOnScreen: isOnScreen,
                isAppsOwnWindow: ownerPID == pid,
                countsEverythingShown: countsEverythingShown)
            if role == .shownOnScreen {
                if ownerPID == pid { return true }
                if drawsForApp[ownerPID] == nil {
                    drawsForApp[ownerPID] = processDrawsForApp(ownerPID)
                }
                if drawsForApp[ownerPID] == true { return true }
                continue
            }
            guard role == .normalWindowOffScreen,
                  let windowID = (window[kCGWindowNumber as String] as? NSNumber)?.uint32Value else { continue }
            if windowIsMinimized(CGWindowID(windowID)) != false { return true }
            // Asked once, and only when there is an off-screen window to judge.
            if !askedForVisibleSpaces {
                shownSpaces = visibleSpaces()
                askedForVisibleSpaces = true
            }
            if offscreenWindowKeepsAppAlive(
                windowSpaces: windowSpaces(CGWindowID(windowID)),
                visibleSpaces: shownSpaces) {
                return true
            }
        }
        return false
    }
}
