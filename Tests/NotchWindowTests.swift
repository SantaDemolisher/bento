// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
@testable import Bento

/// The island's window and what moves it: hovering, notices, displays and
/// Mission Control, on the real service and the real window host.
enum NotchWindowTests {
    private static let hovers: [String: Any] = [DefaultsKey.notchOpenOnHover: true]
    private static let notice = NotchNotice(event: .clipboard, title: "Copied", detail: "Text",
                                            symbol: "doc.on.clipboard")

    static func run(_ suite: TestSuite) {
        NotchDesktop.use(hovers) { hoverChecks(suite, $0) }
        NotchDesktop.use([DefaultsKey.clipboardHistoryEnabled: true]) { noticeChecks(suite, $0) }
        NotchDesktop.use([DefaultsKey.notchAgentsEnabled: true, DefaultsKey.notchKeyboardLight: true]) { waitingChecks(suite, $0) }
        NotchDesktop.use([DefaultsKey.notchCoversMenus: false]) { menuChecks(suite, $0) }
        NotchDesktop.use([DefaultsKey.notchDisplay: NotchDisplay.pointer.rawValue]) { displayChecks(suite, $0) }
        NotchDesktop.use { motionChecks(suite, $0) }
        NotchDesktop.use { hideChecks(suite, $0) }
        NotchDesktop.use { frameChecks(suite, $0) }
        NotchDesktop.use { overviewChecks(suite, $0) }
        NotchDesktop.use { lifeChecks(suite, $0) }
    }

    private static func hoverChecks(_ suite: TestSuite, _ mac: NotchDesktop) {
        mac.start()
        mac.movePointer(to: mac.overIsland)
        mac.advance(0.2)
        suite.expect(!mac.service.expanded, "the island waits out the hover delay")
        mac.movePointer(to: CGPoint(x: mac.overIsland.x + 3, y: mac.overIsland.y))
        mac.service.hover(true)
        mac.advance(0.06)
        suite.expect(mac.service.expanded, "moving over it does not start that wait again")
        suite.expect(!mac.panel.isKeyWindow, "an island opened by hover leaves the keyboard where it was")
        mac.finishMotion()
        mac.movePointer(to: mac.away)
        mac.advance(NotchSupport.closeDelay() - 0.02)
        suite.expect(mac.service.expanded, "leaving waits out the close delay")
        mac.movePointer(to: mac.overIsland)
        mac.advance(1)
        suite.expect(mac.service.expanded, "coming back in time keeps it open")
        mac.movePointer(to: mac.away)
        mac.advance(NotchSupport.closeDelay() + 0.02)
        suite.expect(!mac.service.expanded, "staying out closes it")
        mac.finishMotion()

        mac.movePointer(to: mac.overIsland)
        mac.movePointer(to: mac.away)
        mac.advance(1)
        suite.expect(!mac.service.expanded, "passing over it opens nothing")
        mac.buttons = 1
        mac.movePointer(to: mac.overIsland)
        mac.advance(1)
        suite.expect(!mac.service.expanded, "a drag passing over it opens nothing")
        mac.buttons = 0
        mac.movePointer(to: mac.away)
        mac.movePointer(to: mac.overIsland)
        mac.advance(1)
        mac.service.collapse()
        mac.finishMotion()
        mac.service.hover(true)
        mac.advance(1)
        suite.expect(!mac.service.expanded, "closed under the pointer, it stays closed until the pointer leaves")
    }

    private static func noticeChecks(_ suite: TestSuite, _ mac: NotchDesktop) {
        mac.start()
        let resting = mac.host.targetSize
        suite.expect(mac.service.show(notice) && mac.service.notice == notice, "a notice shows over the closed island")
        suite.expect(mac.host.targetSize.width > resting.width && mac.motion != nil, "which grows around it, in motion")
        mac.finishMotion()
        mac.advance(0.5)
        suite.expect(mac.service.notice != nil, "it stays for its time")
        mac.advance(6)
        suite.expect(mac.service.notice == nil, "and then goes")
        mac.finishMotion()
        mac.advance(1)
        suite.expect(mac.service.departingNotice == nil && mac.host.targetSize == resting && mac.panel.isVisible,
                     "leaving the island at rest as it was")
    }

    /// An agent's news that comes while something more urgent is up.
    private static func waitingChecks(_ suite: TestSuite, _ mac: NotchDesktop) {
        mac.start()
        let service = mac.service!
        let limit = NotchNotice(event: .agents, title: "Limit", detail: "90%", symbol: "gauge")
        /// What shows after `event` was kept up for `seconds`, renewed twice a second as dictation does.
        func shown(after event: NotchEvent, _ seconds: Int) -> NotchEvent? {
            let urgent = NotchNotice(event: event, title: "", detail: "Now", symbol: "mic.fill")
            service.show(urgent)
            let refused = !service.show(limit)
            suite.expect(refused && service.notice == urgent, "\(event) is not covered by an agent's news")
            for _ in 0..<seconds * 2 {
                mac.advance(0.5)
                service.show(urgent)
            }
            mac.advance(NotchEvent.microphone.duration + NotchMotion.departureHidden + 0.05)
            defer { mac.advance(20) }
            return service.notice?.event
        }
        suite.expect(shown(after: .microphone, 40) == .agents, "a warning waits for a long dictation to end")
        suite.expect(shown(after: .keyboardLight, 4) == .agents && shown(after: .keyboardLight, 15) == nil,
                     "behind anything else it is dropped once it is old")
        service.show(NotchNotice(event: .microphone, title: "", detail: "Now", symbol: "mic.fill"))
        service.show(limit)
        service.stop()
        mac.start()
        mac.advance(5)
        suite.expect(service.notice == nil, "turning the island off forgets what was waiting")
    }

    private static func menuChecks(_ suite: TestSuite, _ mac: NotchDesktop) {
        mac.screens = [NotchDesktop.monitor]
        mac.start()
        suite.expect(mac.measured == [mac.menuOwner] && mac.service.geometry.compactSideRoom == 300,
                     "the island measures the app whose menus are on the bar, not an accessory app with focus")
        (mac.menuRoom, mac.menuOwner) = (120, 77_777)
        mac.advance(1.01)
        suite.expect(mac.measured.last == 77_777 && mac.service.geometry.compactSideRoom == 120, "again each second")
        mac.holdsMenus = true
        mac.advance(1.2)
        suite.expect(mac.service.geometry.compactSideRoom == 120,
                     "an app slow to answer keeps its last room for a moment")
        mac.advance(0.2)
        suite.expect(mac.service.geometry.compactSideRoom == nil, "then the wings give way to menus nobody can measure")
        mac.service.open()
        mac.heldMenus.last?(50)
        suite.expect(!mac.heldMenus.isEmpty && mac.service.geometry.compactSideRoom != 50,
                     "an answer nobody waits for any more is dropped")
    }

    private static func displayChecks(_ suite: TestSuite, _ mac: NotchDesktop) {
        mac.screens = [NotchDesktop.laptop, NotchDesktop.monitor]
        mac.start()
        suite.expect(mac.service.geometry.screen == NotchDesktop.laptop.frame,
                     "the island starts on the pointer's display")
        mac.windowLog = []
        let far = CGPoint(x: 2400, y: 500)
        mac.movePointer(to: far)
        mac.advance(0.1)
        mac.movePointer(to: mac.away)
        mac.advance(1)
        suite.expect(mac.service.geometry.screen == NotchDesktop.laptop.frame && mac.windowLog.isEmpty,
                     "a pointer only passing over another display moves nothing")
        mac.movePointer(to: far)
        mac.advance(0.3)
        suite.expect(mac.service.geometry.screen == NotchDesktop.monitor.frame && mac.panel.isVisible,
                     "resting there brings the island over")
        let out = mac.windowLog.firstIndex(of: "out"), moved = mac.windowLog.firstIndex(of: "frame")
        let back = mac.windowLog.lastIndex(of: "front")
        suite.expect(out != nil && moved != nil && back != nil && out! < moved! && moved! < back!,
                     "it leaves the screen before its frame crosses over, and returns after: \(mac.windowLog)")
        mac.screens = [NotchDesktop.laptop]
        mac.movePointer(to: mac.away)
        NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: nil)
        mac.advance(0.2)
        suite.expect(mac.service.geometry.screen == NotchDesktop.laptop.frame && mac.panel.isVisible,
                     "unplugging that display brings the island home")
    }

    private static func motionChecks(_ suite: TestSuite, _ mac: NotchDesktop) {
        mac.start()
        let resting = mac.panel.frame
        mac.service.open()
        let reserved = mac.panel.frame, size = mac.host.targetSize
        suite.expect(reserved.width > size.width && reserved.height >= size.height && reserved.contains(resting),
                     "an opening island reserves room for its swing once")
        suite.expect(reserved.maxY == mac.screens[0].frame.maxY, "hanging from the top of its display")
        var settled = 0
        mac.host.whenSettled { settled += 1 }
        mac.settle()
        suite.expect(settled == 0, "what waits for it to settle waits for the motion")
        guard let first = mac.motion else { return suite.expect(false, "an opening island moves") }
        mac.service.collapse()
        mac.host.animationDidStop(first, finished: false)
        suite.expect(mac.motion != nil && mac.panel.frame.contains(reserved),
                     "the end of a motion already replaced settles nothing, and the room it had stays")
        mac.finishMotion()
        suite.expect(settled == 1 && mac.motion == nil && mac.panel.frame == resting,
                     "once settled, the window fits the island again")
        mac.host.whenSettled { settled += 1 }
        mac.settle()
        suite.expect(settled == 2, "a settled island is not waited for")

        mac.reduceMotion = true
        mac.service.open()
        suite.expect(mac.motion == nil && mac.host.targetSize == size && mac.panel.frame.height < reserved.height,
                     "with Reduce Motion it takes its new size at once")
    }

    private static func hideChecks(_ suite: TestSuite, _ mac: NotchDesktop) {
        mac.start()
        let host = mac.host, geometry = mac.service.geometry, size = host.targetSize
        mac.windowLog = []
        host.hide(animated: true)
        suite.expect(mac.panel.isVisible && mac.panel.ignoresMouseEvents,
                     "a leaving island lets clicks through at once")
        let leaving = mac.motion
        host.hide(animated: true)
        suite.expect(leaving != nil && mac.motion === leaving, "asked to leave again, it carries on")
        host.setMouseEventsIgnored(false)
        suite.expect(mac.panel.ignoresMouseEvents, "whatever is asked of it on the way out")
        mac.finishMotion()
        suite.expect(!mac.panel.isVisible && mac.windowLog.filter { $0 == "out" }.count == 1,
                     "it is ordered out once it has left")
        host.hide(animated: true)
        suite.expect(mac.motion == nil, "a hidden island has nothing to hide")
        host.present(size: size, geometry: geometry, animated: true, revealFromHidden: true)
        suite.expect(!mac.panel.ignoresMouseEvents && mac.motion != nil,
                     "coming back it takes clicks, growing from nothing")
        mac.panel.orderFrontRegardless()
        mac.finishMotion()
        host.hide(animated: false)
        suite.expect(!mac.panel.isVisible && mac.motion == nil, "without motion it goes at once")
        host.present(size: size, geometry: geometry, animated: false)
        mac.panel.orderFrontRegardless()
        host.hide(animated: true)
        host.present(size: size, geometry: geometry, animated: true)
        mac.finishMotion()
        suite.expect(mac.panel.isVisible && !mac.panel.ignoresMouseEvents, "asked back while leaving, it stays")
    }

    private static func frameChecks(_ suite: TestSuite, _ mac: NotchDesktop) {
        mac.start()
        let host = mac.host, geometry = mac.service.geometry, size = host.targetSize
        let wide = CGSize(width: size.width + 200, height: size.height + 60)
        mac.windowLog = []
        let probes = mac.probeReads
        host.present(size: wide, geometry: geometry, animated: false)
        suite.expect(mac.windowLog == ["frame"] && mac.probeReads == probes,
                     "on the desktop a frame changes in place, unprobed: \(mac.windowLog)")
        mac.windowLog = []
        mac.panel.acceptsKeyFocus = true
        mac.panel.makeKey()
        (mac.overview, mac.animatesFrames) = (true, true)
        host.present(size: size, geometry: geometry, animated: false)
        let steps = mac.windowLog.filter { !$0.hasPrefix("alpha") && !$0.hasPrefix("mouse") }
        suite.expect(steps == ["key", "out", "frame", "front", "key"],
                     "under Mission Control the window steps out around it and gets the keyboard back: \(steps)")
        (mac.overview, mac.animatesFrames) = (false, false)
        mac.advance(1)

        var again = true
        mac.panel.onFrame = {
            guard again else { return }
            again = false
            host.present(size: wide, geometry: geometry, animated: false)
        }
        host.present(size: CGSize(width: size.width + 80, height: size.height), geometry: geometry, animated: true)
        suite.expect(!again && host.targetSize == wide && mac.motion == nil && mac.panel.frame.width >= wide.width,
                     "a newer size reported while the frame changes wins")
        mac.panel.onFrame = {}
    }

    private static func overviewChecks(_ suite: TestSuite, _ mac: NotchDesktop) {
        mac.start()
        func polling() -> Timer? { mac.runningTimers.first { [0.25, 0.08].contains($0.timeInterval) } }
        let idle = polling()
        mac.host.setMouseEventsIgnored(false)
        let (reads, probes) = (mac.overviewReads, mac.probeReads)
        mac.advance(1.01)
        suite.expect(idle?.timeInterval == 0.25 && polling() === idle,
                     "a resting island looks for Mission Control four times a second")
        suite.expect((3...4).contains(mac.overviewReads - reads) && mac.probeReads == probes, "without probing for it")
        mac.overview = true
        mac.advance(0.26)
        suite.expect(polling()?.timeInterval == 0.08 && idle?.isValid == false && mac.probeReads == probes + 1,
                     "an overview it finds is watched faster, and probed at once")
        mac.advance(0.4)
        suite.expect(mac.probeReads == probes + 1 && mac.panel.alphaValue == 1, "then probed only every half second")
        mac.animatesFrames = true
        mac.advance(0.6)
        suite.expect(mac.panel.alphaValue == 0 && mac.panel.ignoresMouseEvents && mac.host.isConcealedForMissionControl,
                     "Mission Control conceals the island")
        suite.expect(!mac.host.contains(mac.overIsland) && !mac.host.containsHover(mac.overIsland),
                     "which is nowhere under the pointer")
        mac.host.setMouseEventsIgnored(false)
        suite.expect(mac.panel.ignoresMouseEvents, "and takes no clicks")
        (mac.overview, mac.animatesFrames) = (false, false)
        let before = mac.probeReads
        for _ in 0..<50 where mac.probeReads < before + 2 { mac.advance(0.02) }
        suite.expect(mac.host.isConcealedForMissionControl, "two readings of the desktop are not enough")
        for _ in 0..<50 where mac.probeReads < before + 3 { mac.advance(0.02) }
        suite.expect(!mac.host.isConcealedForMissionControl && mac.panel.alphaValue == 1
                         && !mac.panel.ignoresMouseEvents,
                     "the third brings the island back")
        mac.advance(0.1)
        suite.expect(polling()?.timeInterval == 0.25, "and the slower watch with it")
        let restored = polling()
        mac.host.hide(animated: false)
        suite.expect(polling() == nil && restored?.isValid == false, "a hidden island stops watching")
        (mac.overview, mac.animatesFrames) = (true, true)
        suite.expect(mac.host.blocksHoverReveal(), "but looks once more before a hover reveals it")
        suite.expect(polling()?.timeInterval == 0.08, "and then waits for the desktop to return")
        mac.overview = false
        let looks = mac.overviewReads
        for _ in 0..<2 { _ = mac.host.isConcealedForMissionControl }
        suite.expect(mac.overviewReads <= looks + 1, "without looking again at every question")
    }

    private static func lifeChecks(_ suite: TestSuite, _ mac: NotchDesktop) {
        mac.start()
        suite.expect(mac.service.running && mac.panel.isVisible, "switched on, the island shows")
        suite.expect(mac.told.contains("downloads.sync") && mac.told.contains("levels.sync"),
                     "and its neighbours start")
        mac.told = []
        let panel = mac.panel
        mac.workspace.post(name: NSWorkspace.willSleepNotification, object: nil)
        mac.settle()
        suite.expect(mac.service.windowHost == nil && !panel.isVisible && mac.service.running,
                     "sleep takes its window away")
        suite.expect(["music.stop", "downloads.stop", "camera.stop", "timer.suspend"].allSatisfy(mac.told.contains),
                     "and stops them: \(mac.told)")
        mac.workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
        mac.settle()
        suite.expect(mac.service.windowHost != nil && mac.panel.isVisible, "waking brings it back")
        mac.set(DefaultsKey.notchEnabled, false)
        suite.expect(!mac.service.running && mac.service.windowHost == nil && mac.monitorCount == 0
                         && mac.runningTimers.isEmpty,
                     "switched off, nothing of it is left watching")
        mac.told = []
        mac.set(DefaultsKey.notchTimerEnabled, false)
        suite.expect(mac.told.isEmpty, "and a later change starts nothing")
    }
}
