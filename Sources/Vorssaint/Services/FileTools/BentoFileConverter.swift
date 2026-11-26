// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

enum BentoFileConverter {
    struct Format: Decodable, Identifiable, Hashable, Sendable {
        let id: String
        let label: String
        let note: String
    }

    struct Inspection: Decodable, Sendable {
        let category: String
        let formats: [Format]
        let message: String
    }

    struct WatchResult: Decodable {
        let status: String
        let retry: Bool?
    }

    enum Quality: String, CaseIterable, Identifiable {
        case best, smaller
        var id: String { rawValue }
        var title: String { self == .best ? "Best Quality" : "Smaller Media Files" }
    }

    static func inspect(_ url: URL) async throws -> Inspection {
        try await execute(["inspect", url.path])
    }

    static func convert(_ url: URL, format: String, quality: Quality, destination: URL?) async throws -> URL {
        struct Output: Decodable { let output: String }
        var args = ["convert", url.path, "--target", format, "--quality", quality.rawValue]
        if let destination { args += ["--destination", destination.path] }
        let result: Output = try await execute(args)
        return URL(fileURLWithPath: result.output)
    }

    static func scanAirDrop(_ url: URL, since: Date) async throws -> WatchResult {
        try await execute(["airdrop", url.path, "--since", String(since.timeIntervalSince1970)])
    }

    static func optimizeVideo(_ input: URL, to output: URL) async throws {
        struct Output: Decodable { let output: String }
        let _: Output = try await execute(["optimize-video", input.path, "--destination", output.path])
    }

    private struct EngineError: Decodable { let error: String }

    private static func execute<T: Decodable>(_ arguments: [String]) async throws -> T {
        guard let engine = Bundle.main.url(forResource: "converter", withExtension: "py", subdirectory: "FileTools")
        else { throw FileToolError.message("Bento’s conversion engine is missing.") }
        let paths = ["/opt/homebrew/bin/python3", "/usr/local/bin/python3", "/usr/bin/python3"]
        guard let python = paths.first(where: FileManager.default.isExecutableFile(atPath:)) else {
            throw FileToolError.message("File conversion requires Python 3.")
        }
        let result = try await FileToolProcess.run(python, arguments: [engine.path] + arguments, requireSuccess: false)
        if let error = try? JSONDecoder().decode(EngineError.self, from: result.output) {
            throw FileToolError.message(error.error)
        }
        if let value = try? JSONDecoder().decode(T.self, from: result.output), result.status == 0 { return value }
        throw FileToolError.message("The conversion engine could not start or returned an unreadable result.")
    }
}
