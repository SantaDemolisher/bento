// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit

/// Screen history search through screenpipe's local API on this Mac
/// (localhost:3030). Nothing leaves the Mac; the launcher only asks when the
/// person searches, plus a cheap local health check at most every ten
/// minutes so the fallback row is only offered when screenpipe is running.
enum LauncherRecall {
    static let base = URL(string: "http://localhost:3030")!
    private static var lastCheck: Date?
    private(set) static var isLikelyAvailable = false

    static func refreshAvailability() {
        if let lastCheck, Date().timeIntervalSince(lastCheck) < 600 { return }
        lastCheck = Date()
        var request = URLRequest(url: base.appendingPathComponent("health"))
        request.timeoutInterval = 0.5
        URLSession.shared.dataTask(with: request) { _, response, _ in
            let ok = (response as? HTTPURLResponse).map { (200..<500).contains($0.statusCode) } ?? false
            DispatchQueue.main.async { isLikelyAvailable = ok }
        }.resume()
    }

    struct Hit: Equatable {
        let text: String
        let app: String
        let window: String
        let timestamp: String
    }

    /// The hits in a /search answer, OCR and audio alike.
    static func parse(_ data: Data) -> [Hit] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = object["data"] as? [[String: Any]] else { return [] }
        return items.compactMap { item in
            guard let content = item["content"] as? [String: Any] else { return nil }
            let text = (content["text"] as? String) ?? (content["transcription"] as? String) ?? ""
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return Hit(text: text,
                       app: (content["app_name"] as? String) ?? (content["device_name"] as? String) ?? "",
                       window: (content["window_name"] as? String) ?? "",
                       timestamp: (content["timestamp"] as? String) ?? "")
        }
    }

    static func search(_ query: String, completion: @escaping ([Hit]?) -> Void) {
        var components = URLComponents(url: base.appendingPathComponent("search"), resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "q", value: query),
                                  URLQueryItem(name: "limit", value: "30"),
                                  URLQueryItem(name: "content_type", value: "all")]
        guard let url = components?.url else { return completion(nil) }
        var request = URLRequest(url: url)
        request.timeoutInterval = 6
        URLSession.shared.dataTask(with: request) { data, response, _ in
            guard let data, (response as? HTTPURLResponse)?.statusCode == 200 else { return completion(nil) }
            completion(parse(data))
        }.resume()
    }

    static func openSearch(_ query: String) {
        let text = FeatureStrings.launcher(L10n.shared.language)
        let model = LauncherListModel(primaryActionTitle: text.primaryCopy) { typed, done in
            let term = typed.trimmingCharacters(in: .whitespaces)
            guard !term.isEmpty else { return done([]) }
            search(term) { hits in
                guard let hits else {
                    DispatchQueue.main.async { LauncherNavigator.shared.top.map(markUnavailable) }
                    return done([])
                }
                done(hits.enumerated().map { index, hit in
                    let line = hit.text.split(whereSeparator: \.isNewline).first.map(String.init) ?? hit.text
                    var row = CommandBarEntry(
                        id: "recall.hit.\(index)",
                        title: CommandBarText.preview(line, limit: 90),
                        subtitle: [hit.app, hit.window, LauncherRecall.shortTime(hit.timestamp)]
                            .filter { !$0.isEmpty }.joined(separator: " · "),
                        icon: .symbol("text.viewfinder"), countsUsage: false,
                        run: { _ in LauncherActions.copyText(hit.text) })
                    row.launcher = LauncherRowDetail(primaryActionTitle: text.primaryCopy, copyText: hit.text)
                    return row
                })
            }
        }
        let page = LauncherPage.list(text.searchScreenHistory, icon: .symbol("rectangle.dashed.and.paperclip"),
                                     model: model)
        LauncherNavigator.shared.push(page, query: query)
    }

    private static func markUnavailable(_ page: LauncherPage) {
        if case .list(let model) = page.content {
            model.emptyMessage = FeatureStrings.launcher(L10n.shared.language).screenHistoryUnavailable
        }
    }

    /// "2026-11-26T09:41:03.123Z" → "Nov 26, 09:41" in the person's locale.
    static func shortTime(_ iso: String) -> String {
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let date = parser.date(from: iso) ?? ISO8601DateFormatter().date(from: iso)
        guard let date else { return "" }
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("MMMd HH:mm")
        return formatter.string(from: date)
    }
}
