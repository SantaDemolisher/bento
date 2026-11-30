// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

struct ObservedBrowserPicker: View {
    @ObservedObject var service: BrowserRoutingService

    var body: some View {
        if let request = service.request {
            BrowserPickerView(request: request, onChoose: service.choose, onCancel: service.dismissPicker)
                .id(request.id)
        }
    }
}

struct BrowserPickerView: View {
    let request: BrowserRoutingService.Request
    let onChoose: (BrowserRoutingService.Browser, Bool) -> Void
    let onCancel: () -> Void

    @State private var selection: String?
    @State private var remember = false

    init(request: BrowserRoutingService.Request,
         onChoose: @escaping (BrowserRoutingService.Browser, Bool) -> Void,
         onCancel: @escaping () -> Void) {
        self.request = request
        self.onChoose = onChoose
        self.onCancel = onCancel
        // Bento: polish — selected from the first frame, so Open is the live
        // default button (Return) before anything is clicked.
        _selection = State(initialValue: request.preferred ?? request.browsers.first?.id)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(request.urls.count == 1 ? request.urls[0].host ?? "Open Link" : "Open \(request.urls.count) Links")
                .font(.title2.weight(.semibold))
            if request.urls.count == 1 {
                Text(request.urls[0].absoluteString)
                    .font(.callout).foregroundStyle(.secondary).lineLimit(2)
            }
            List(request.browsers, selection: $selection) { browser in
                HStack(spacing: 10) {
                    Image(nsImage: browser.icon).resizable().frame(width: 27, height: 27)
                    Text(browser.name)
                    Spacer()
                    if let index = request.browsers.firstIndex(where: { $0.id == browser.id }), index < 9 {
                        Text("⌘\(index + 1)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { onChoose(browser, remember) }
                .tag(browser.id)
                .padding(.vertical, 3)
            }
            .listStyle(.inset)
            .background {
                // ⌘1…⌘9 open in the browser at that position.
                ForEach(Array(request.browsers.prefix(9).enumerated()), id: \.element.id) { index, browser in
                    Button("") { onChoose(browser, remember) }
                        .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
                        .opacity(0)
                        .accessibilityHidden(true)
                }
            }
            HStack {
                if request.urls.count == 1 {
                    Toggle("Remember for this domain", isOn: $remember)
                }
                Spacer()
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                    .controlSize(.large)
                Button("Open") {
                    if let browser = request.browsers.first(where: { $0.id == selection }) { onChoose(browser, remember) }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
                .disabled(selection == nil)
            }
        }
        .padding(18)
        .onExitCommand(perform: onCancel)
    }
}
