// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// Deliver feed responses to the shipping check method in a controlled order.
enum UpdateCheckContract {
    enum AppInfo {
        static let version = "1.0.0", isDeveloperBuild = false, checksForUpdates = true
    }
    enum Notifier { static func post(title: String, body: String) {} }
    struct DispatchQueue {
        static let main = Self()
        func async(_ body: () -> Void) { body() }
    }
    final class URLSession {
        static let shared = URLSession()
        private var reply: ((Data?, URLResponse?, Error?) -> Void)?
        private(set) var url: URL?
        struct Task { func resume() {} }

        func dataTask(with request: URLRequest,
                      completion: @escaping (Data?, URLResponse?, Error?) -> Void) -> Task {
            reply = completion
            url = request.url
            return Task()
        }

        func finish(_ json: String, status: Int = 200) {
            guard let url, let reply else { return }
            self.reply = nil
            self.url = nil
            reply(Data(json.utf8), HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil), nil)
        }
    }
    class Fixture {
        typealias State = NotchUpdateTests.UpdateService.State
        let repository = "owner/repo"
        var autoCheckEnabled = false, includeBetaUpdates = false
        var availableNotes: String?, notifiedVersion: String?
        var lastChecked: Date?, downloadURL: URL?, downloadExpectedBytes: Int64?
        var state = State.idle
    }

    static func run(_ suite: TestSuite) {
        let service = Service()
        let session = URLSession.shared
        service.check(manual: false)
        suite.expect(session.url == nil && service.state == .idle, "a deferred check honors turning off automatic updates")
        service.check(manual: true)
        service.includeBetaUpdates = true
        session.finish(#"{"tag_name":"v2.0.0","assets":[]}"#)
        suite.expect(service.state == .checking && session.url?.path.hasSuffix("/releases") == true,
                     "changing channels during a check requests the new channel's feed")
        session.finish(#"[{"tag_name":"v2.0.0-dev","prerelease":true,"assets":[{"name":"Bento.DMG","browser_download_url":"https://example.com/beta.dmg","size":123}]}]"#)
        suite.expect(service.state == .available(version: "2.0.0-dev") && service.downloadExpectedBytes == 123,
                     "the beta response supplies its own offer, DMG and exact byte count")
        service.includeBetaUpdates = false
        service.check(manual: true)
        session.finish(#"{"tag_name":"v2.0.0","assets":[]}"#)
        suite.expect(service.state == .failed("Release v2.0.0 has no DMG to install.") && service.downloadURL == nil,
                     "a missing disk image reports the release and discards the previous offer")
        service.check(manual: true)
        session.finish("{}", status: 403)
        suite.expect(service.state == .failed("GitHub returned HTTP 403."), "a refused feed reports its HTTP status")
    }
}
