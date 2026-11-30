// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

enum FileToolsTests {
    static func run(_ suite: TestSuite) {
        archives(suite)
        browserRules(suite)
        recallSearch(suite)
        ocrTable(suite)
    }

    private static func archives(_ suite: TestSuite) {
        // Real ZIPs with one regular file, then a second entry attempting to
        // escape the extraction folder.
        let regular = "UEsDBBQAAAAIAAkEel11g/EGEAAAAA4AAAAQAAAAbmVzdGVkL2hlbGxvLnR4dMtIzcnJV0gsSs7ILEvlAgBQSwECFAMUAAAACAAJBHpddYPxBhAAAAAOAAAAEAAAAAAAAAAAAAAAgAEAAAAAbmVzdGVkL2hlbGxvLnR4dFBLBQYAAAAAAQABAD4AAAA+AAAAAAA="
        let traversal = "UEsDBBQAAAAIAAkEel11g/EGEAAAAA4AAAAQAAAAbmVzdGVkL2hlbGxvLnR4dMtIzcnJV0gsSs7ILEvlAgBQSwMEFAAAAAgACQR6XW4Dz/IIAAAABgAAABUAAAAuLi8uLi8uLi9zZW50aW5lbC50eHQrzStOTEsFAFBLAQIUAxQAAAAIAAkEel11g/EGEAAAAA4AAAAQAAAAAAAAAAAAAACAAQAAAABuZXN0ZWQvaGVsbG8udHh0UEsBAhQDFAAAAAgACQR6XW4Dz/IIAAAABgAAABUAAAAAAAAAAAAAAIABPgAAAC4uLy4uLy4uL3NlbnRpbmVsLnR4dFBLBQYAAAAAAgACAIEAAAB5AAAAAAA="
        let absolute = "UEsDBBQAAAAIAAkEel11g/EGEAAAAA4AAAAQAAAAbmVzdGVkL2hlbGxvLnR4dMtIzcnJV0gsSs7ILEvlAgBQSwMEFAAAAAgACQR6XW4Dz/IIAAAABgAAABYAAAAvYWJzb2x1dGUvc2VudGluZWwudHh0K80rTkxLBQBQSwECFAMUAAAACAAJBHpddYPxBhAAAAAOAAAAEAAAAAAAAAAAAAAAgAEAAAAAbmVzdGVkL2hlbGxvLnR4dFBLAQIUAxQAAAAIAAkEel1uA8/yCAAAAAYAAAAWAAAAAAAAAAAAAACAAT4AAAAvYWJzb2x1dGUvc2VudGluZWwudHh0UEsFBgAAAAACAAIAggAAAHoAAAAAAA=="
        let link = "H4sIAAAAAAAC/+3OOw5AQAAE0D2KE/hluY+EQgiJz/1tlNQKyXvNTDczj8sUPlYmbYx3Js9896qMdROyOs+L9Tz2sR++O3fuR7el+QAAAAAAAAAAAAD/cQFrinWuACgAAA=="
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("bento-archives-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
            let input = root.appendingPathComponent("example.zip")
            try Data(base64Encoded: regular)!.write(to: input)
            let preview = try FileArchive.preview(input)
            suite.expect(preview.map(\.path) == ["nested/hello.txt"], "ZIP preview preserves the normalized path")
            let destination = try FileArchive.extract(input, to: root)
            let output = try String(contentsOf: destination.appendingPathComponent("nested/hello.txt"), encoding: .utf8)
            suite.expect(output == "hello archive\n", "ZIP extracts the original bytes")
            let duplicate = try FileArchive.extract(input, to: root)
            suite.expect(duplicate.lastPathComponent == "example 2", "repeated extraction cannot overwrite the first output")

            let large = root.appendingPathComponent("multiple-blocks.txt")
            let bytes = Data(repeating: 0x62, count: 600_000)
            try bytes.write(to: large)
            let archive = root.appendingPathComponent("multiple-blocks.tar.xz")
            let tar = Process()
            tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
            tar.arguments = ["-caf", archive.path, "-C", root.path, large.lastPathComponent]
            try tar.run()
            tar.waitUntilExit()
            suite.expect(tar.terminationStatus == 0, "the compressed archive fixture is written")
            let extracted = try FileArchive.extract(archive, to: root)
            let expanded = try Data(contentsOf: extracted.appendingPathComponent(large.lastPathComponent))
            suite.expect(expanded == bytes, "extraction writes every block of a compressed archive member")

            let outside = root.appendingPathComponent("sentinel.txt")
            try Data("safe".utf8).write(to: outside)
            for (name, fixture) in [("traversal.zip", traversal), ("absolute.zip", absolute), ("link.tar.gz", link)] {
                let path = root.appendingPathComponent(name)
                try Data(base64Encoded: fixture)!.write(to: path)
                do {
                    _ = try FileArchive.preview(path)
                    suite.expect(false, "preview must reject \(name)")
                } catch {
                    suite.expect(true, "preview rejects \(name)")
                }
                do {
                    _ = try FileArchive.extract(path, to: root)
                    suite.expect(false, "extraction must reject \(name)")
                } catch {
                    suite.expect(true, "extraction rejects \(name)")
                }
            }
            let safe = try String(contentsOf: outside, encoding: .utf8)
            let contents = try FileManager.default.contentsOfDirectory(atPath: root.path)
            suite.expect(safe == "safe", "an unsafe archive leaves files outside its staging folder intact")
            suite.expect(!contents.contains { $0.hasPrefix(".bento-") || ["traversal", "absolute", "link"].contains($0) },
                         "a failed extraction rolls back every staged entry")
        } catch {
            suite.expect(false, "archive fixture setup failed: \(error)")
        }
        for path in ["../escape", "/tmp/escape", "C:/escape", "inside\\..\\escape", "inside/../../escape", "a\nb"] {
            suite.expect((try? FileArchive.pathComponents(path)) == nil, "reject unsafe path \(path.debugDescription)")
        }
        suite.expect((try? FileArchive.pathComponents("./folder/./file.txt")) == ["folder", "file.txt"],
                     "normalize conventional dot path segments")
    }

    private static func browserRules(_ suite: TestSuite) {
        let source = BrowserRule(domain: "example.org", source: "com.apple.mail", browser: "arc")
        let subdomains = BrowserRule(domain: "*.example.org", browser: "zen")
        let disabled = BrowserRule(domain: "example.org", browser: "safari", enabled: false)
        let rules = [disabled, source, subdomains]
        let host = URL(string: "https://EXAMPLE.ORG/path")!
        let subdomain = URL(string: "https://docs.example.org")!
        let other = URL(string: "https://notexample.org")!
        let installed: Set<String> = ["safari", "zen", "arc"]
        suite.expect(BrowserRules.destination(for: host, source: "com.apple.Mail", rules: rules, fallback: "safari",
                                              installed: installed) == "arc", "domain and source rules are case-insensitive")
        suite.expect(BrowserRules.destination(for: host, source: nil, rules: rules, fallback: "safari",
                                              installed: installed) == "safari", "wildcard excludes the apex")
        suite.expect(BrowserRules.destination(for: subdomain, source: "com.apple.mail", rules: rules, fallback: "safari",
                                              installed: ["zen", "safari"]) == "zen", "uninstalled browser rule falls through")
        suite.expect(BrowserRules.destination(for: other, source: "com.apple.mail", rules: rules, fallback: "",
                                              installed: installed) == nil, "a lookalike domain does not match")
        suite.expect(BrowserRules.destination(for: host, source: "com.apple.Mail", rules: rules,
                                              fallback: "zen", installed: installed, routingEnabled: false) == "zen",
                     "turning off routing bypasses match rules and forwards to the saved browser")
        let fullyQualifiedDomain = URL(string: "https://docs.example.org./")!
        suite.expect(subdomains.matches(fullyQualifiedDomain, source: nil),
                     "a fully qualified host with a terminal dot matches the same rule")
        let international = BrowserRule(domain: "bücher.example", browser: "safari")
        suite.expect(international.matches(URL(string: "https://xn--bcher-kva.example")!, source: nil),
                     "a Unicode domain matches the browser's encoded host")
        suite.expect(BrowserRules.decode(BrowserRules.encode(rules)) == rules, "routing rule order round-trips")
        suite.expect(BrowserRules.webURL("file:///tmp/example") == nil && BrowserRules.webURL("https://") == nil,
                     "routing accepts only web links with a host")
        suite.expect(["page.html", "PAGE.HTM", "report.pdf"].allSatisfy {
            BrowserRules.isDocument(URL(fileURLWithPath: "/tmp/" + $0))
        }, "web pages and PDFs open in the browser")
        suite.expect(!["photo.png", "archive.zip", "letter.docx", "html"].contains {
            BrowserRules.isDocument(URL(fileURLWithPath: "/tmp/" + $0))
        } && !BrowserRules.isDocument(URL(string: "https://example.org/page.html")!),
                     "other files and web links aren't browser documents")
        suite.expect(BrowserRules.fallbackToKeep(existing: "", previousDefault: "zen", bento: "bento") == "zen",
                     "becoming the default keeps the previous browser as the fallback")
        suite.expect(BrowserRules.fallbackToKeep(existing: "arc", previousDefault: "zen", bento: "bento") == nil,
                     "a fallback the user chose is kept")
        suite.expect(BrowserRules.fallbackToKeep(existing: "", previousDefault: "bento", bento: "bento") == nil
                        && BrowserRules.fallbackToKeep(existing: "", previousDefault: nil, bento: "bento") == nil,
                     "Bento itself or no default is never the fallback")
    }

    private static func recallSearch(_ suite: TestSuite) {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [RecorderResponse.self]
        let recorder = RecallClient(configuration: config, readToken: { "fixture-token" })
        let finished = DispatchSemaphore(value: 0)
        Task {
            let response = try? await recorder.launcherSearch("C++ & Swift")
            suite.expect(response == Data("found".utf8),
                         "launcher searches preserve literal plus signs and retry a local authentication challenge")
            finished.signal()
        }
        suite.expect(finished.wait(timeout: .now() + 5) == .success, "the local recorder fixture answered")
        let start = Date(timeIntervalSince1970: 86400)
        let end = start.addingTimeInterval(3600)
        let filters = RecallClient.SearchFilters(query: "  C++ & Swift  ", start: start, end: end, app: "   ")
        let first = RecallClient.requestURL("/search", query: filters.parameters(offset: 0))
        let next = RecallClient.requestURL("/search", query: filters.parameters(offset: RecallClient.pageSize))
        let query = URLComponents(url: next, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let values = Dictionary(uniqueKeysWithValues: query.map { ($0.name, $0.value ?? "") })
        suite.expect(first.absoluteString.contains("C%2B%2B%20%26%20Swift"),
                     "a Recall search preserves plus signs and ampersands")
        suite.expect(next.host == "127.0.0.1" && next.port == 3030 && next.path == "/search",
                     "a Recall query stays on the local recorder")
        suite.expect(values["q"] == "C++ & Swift" && values["app_name"] == nil
                        && values["start_time"] == start.ISO8601Format()
                        && values["end_time"] == end.ISO8601Format()
                        && values["offset"] == String(RecallClient.pageSize),
                     "paging reuses the same search and time bounds")
    }

    private final class RecorderResponse: URLProtocol, @unchecked Sendable {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            guard let url = request.url else { return }
            let authenticated = request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-token"
            let matches = url.host == "127.0.0.1" && url.path == "/search"
                && url.absoluteString.contains("q=C%2B%2B%20%26%20Swift")
            let status = !authenticated ? 401 : matches ? 200 : 400
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: status == 200 ? Data("found".utf8) : Data())
            client?.urlProtocolDidFinishLoading(self)
        }

        override func stopLoading() {}
    }

    private static func ocrTable(_ suite: TestSuite) {
        func cell(_ text: String, x: CGFloat, y: CGFloat) -> OCRTableLayout.Cell {
            .init(text: text, bounds: CGRect(x: x, y: y, width: 0.1, height: 0.06))
        }
        let cells = [cell("Dana", x: 0.1, y: 0.3), cell("Name", x: 0.1, y: 0.5),
                     cell("Amount", x: 0.4, y: 0.49), cell("Note", x: 0.7, y: 0.51),
                     cell("A \"quote\"\nand a line", x: 0.7, y: 0.3)]
        let tsv = OCRTableLayout.tsv(OCRTableLayout.inferredRows(cells))
        suite.expect(tsv == "Name\tAmount\tNote\nDana\t\t\"A \"\"quote\"\"\nand a line\"",
                     "OCR TSV keeps row order, empty cells and quoted multiline contents")
    }
}
