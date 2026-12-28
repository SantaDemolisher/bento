// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import SwiftUI
@testable import Bento

/// A strip of 100 pt entries in a window that is never shown.
private final class StripModel: ObservableObject {
    @Published var items: [Int] = []
    @Published var target: Int?
    @Published var width: CGFloat = 350
}

private struct Strip: View {
    @ObservedObject var model: StripModel
    let animates: Bool

    var body: some View {
        RevealingScrollView(axis: .horizontal, target: model.target, items: model.items, animates: animates) {
            HStack(spacing: 10) {
                ForEach(model.items, id: \.self) { Color.clear.frame(width: 100, height: 40).id($0) }
            }
        }
        .frame(width: model.width, height: 40)
    }
}

enum SwitcherStripTests {
    static func run(_ suite: TestSuite) {
        MainActor.assumeIsolated {
            for animates in [false, true] { revealChecks(suite, animates: animates) }
        }
    }

    @MainActor private static func revealChecks(_ suite: TestSuite, animates: Bool) {
        let model = StripModel()
        (model.items, model.target) = (Array(0..<8), 7)
        let hosting = NSHostingView(rootView: Strip(model: model, animates: animates))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 800, height: 100), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        defer { window.close() }
        func scrollView(in view: NSView) -> NSScrollView? {
            view as? NSScrollView ?? view.subviews.lazy.compactMap(scrollView).first
        }
        func showsTarget() -> Bool {
            guard let clip = scrollView(in: hosting)?.contentView.bounds, abs(clip.width - model.width) < 1,
                  let index = model.items.firstIndex(where: { $0 == model.target }) else { return false }
            let start = CGFloat(index) * 110
            return clip.minX <= start + 0.5 && clip.maxX >= start + 99.5
        }
        let steps: [(String, () -> Void)] = [
            ("opening on the last entry", {}),
            ("the first entry", { model.target = 0 }),
            ("the last entry", { model.target = 7 }),
            ("a search that keeps the entry but moves it", { model.items = [1, 2, 7] }),
            ("the whole list again", { model.items = Array(0..<8) }),
            ("another entry at the same place in a new list", {
                (model.items, model.target) = (Array(20..<28), 27)
            }),
            ("a narrower screen", { model.width = 150 }),
            ("the entry after a closed one", { (model.items, model.target) = (Array(20..<27), 26) }),
            ("a wider screen", { model.width = 300 }),
        ]
        for (name, change) in steps {
            change()
            let deadline = Date().addingTimeInterval(1)
            repeat {
                hosting.layoutSubtreeIfNeeded()
                RunLoop.current.run(until: Date().addingTimeInterval(0.01))
            } while !showsTarget() && Date() < deadline
            suite.expect(showsTarget() && !window.isVisible,
                         "the selection stays in view, \(animates ? "" : "not ")animated: \(name)")
        }
    }
}
