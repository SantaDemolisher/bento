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
                    if browser.id == request.preferred {
                        Text("Suggested").foregroundStyle(.secondary).font(.caption)
                    }
                }
                .tag(browser.id)
                .padding(.vertical, 3)
            }
            .listStyle(.inset)
            HStack {
                if request.urls.count == 1 {
                    Toggle("Remember for this domain", isOn: $remember)
                }
                Spacer()
                Button("Cancel", action: onCancel).keyboardShortcut(.cancelAction)
                Button("Open") {
                    if let browser = request.browsers.first(where: { $0.id == selection }) { onChoose(browser, remember) }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(selection == nil)
            }
        }
        .padding(18)
        .onAppear { selection = request.preferred ?? request.browsers.first?.id }
    }
}
