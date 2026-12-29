// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import CoreGraphics
@testable import Bento

/// Takes the place of `EventTap` in fixtures, so no test gets between the
/// owner's hands and their Mac. Taps line up in `chain` the way Quartz orders
/// them, and a test sends events through it.
final class EventTapStandIn {
    typealias Handler = EventTap.Handler
    typealias Request = (location: CGEventTapLocation, place: CGEventTapPlacement,
                         options: CGEventTapOptions, mask: CGEventMask)

    static var mayRun = true
    static var refuses = false
    /// Runs what the real tap hands to the main queue.
    static var onMain: (@escaping () -> Void) -> Void = { $0() }
    /// Every tap asked for, refused ones too.
    private(set) static var requests: [Request] = []
    private(set) static var chain: [EventTapStandIn] = []

    let request: Request
    let proxy: CGEventTapProxy? = nil
    var isEnabled = true
    private(set) var resumeCount = 0
    private let resumes: () -> Bool
    private let lost: () -> Void
    private let handler: Handler

    static func mask(_ types: [CGEventType]) -> CGEventMask { EventTap.mask(types) }

    static func reset() {
        chain.removeAll()
        requests.removeAll()
        refuses = false
        mayRun = true
        onMain = { $0() }
    }

    /// What is left of an event for the app it was meant for.
    @discardableResult
    static func send(_ event: CGEvent) -> CGEvent? {
        var current = event
        for tap in chain where tap.isEnabled && tap.request.mask & EventTap.mask([event.type]) != 0 {
            guard let next = tap.handler(current.type, current)?.takeUnretainedValue() else { return nil }
            if tap.request.options != .listenOnly { current = next }
        }
        return current
    }

    init?(_ events: CGEventMask, at location: CGEventTapLocation = .cgSessionEventTap,
          place: CGEventTapPlacement = .headInsertEventTap, options: CGEventTapOptions = .defaultTap,
          on thread: InputThread = .main, resumes: @escaping () -> Bool = { EventTapStandIn.mayRun },
          lost: @escaping () -> Void = {}, handler: @escaping Handler) {
        request = (location, place, options, events)
        self.resumes = resumes
        self.lost = lost
        self.handler = handler
        Self.requests.append(request)
        guard !Self.refuses else { return nil }
        // HID comes before session; a place at the head only counts among the
        // taps of the same location.
        let index = Self.chain.firstIndex {
            $0.request.location.rawValue > location.rawValue
                || ($0.request.location == location && place == .headInsertEventTap)
        } ?? Self.chain.count
        Self.chain.insert(self, at: index)
    }

    convenience init?(_ events: [CGEventType], at location: CGEventTapLocation = .cgSessionEventTap,
                      place: CGEventTapPlacement = .headInsertEventTap, options: CGEventTapOptions = .defaultTap,
                      on thread: InputThread = .main, resumes: @escaping () -> Bool = { EventTapStandIn.mayRun },
                      lost: @escaping () -> Void = {}, handler: @escaping Handler) {
        self.init(EventTap.mask(events), at: location, place: place, options: options, on: thread,
                  resumes: resumes, lost: lost, handler: handler)
    }

    var isStopped: Bool { !Self.chain.contains { $0 === self } }

    func resume() {
        guard !isStopped else { return }
        isEnabled = true
        resumeCount += 1
    }

    func stop() {
        isEnabled = false
        Self.chain.removeAll { $0 === self }
    }

    /// macOS turns the tap off, as it does when a handler takes too long.
    func turnOff() {
        isEnabled = false
        guard !resumes() else { return resume() }
        Self.onMain { [self] in
            if !isStopped { lost() }
        }
    }
}
