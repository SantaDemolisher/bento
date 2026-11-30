// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

enum FileToolError: LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self {
        case .message(let text): return text
        }
    }

    static func posix(_ url: URL) -> NSError {
        NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [NSFilePathErrorKey: url.path])
    }
}

enum FileToolProcess {
    struct Result {
        let output: Data
        let status: Int32
    }

    static func run(_ path: String, arguments: [String], requireSuccess: Bool = true) async throws -> Result {
        let job = Job(path: path, arguments: arguments)
        let result = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .utility).async {
                    continuation.resume(with: Swift.Result { try job.run() })
                }
            }
        } onCancel: {
            job.cancel()
        }
        try Task.checkCancellation()
        if requireSuccess, result.status != 0 {
            let message = String(decoding: result.output.suffix(2_000), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            throw FileToolError.message(message.isEmpty
                ? "\(URL(fileURLWithPath: path).lastPathComponent) exited with status \(result.status)."
                : message)
        }
        return result
    }

    private final class Job: @unchecked Sendable {
        private let process = Process()
        private let lock = NSLock()
        private var cancelled = false

        init(path: String, arguments: [String]) {
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = arguments
        }

        func run() throws -> Result {
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            process.standardInput = FileHandle.nullDevice
            try lock.withLock {
                if cancelled { throw CancellationError() }
                try process.run()
            }
            let output = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return Result(output: output, status: process.terminationStatus)
        }

        func cancel() {
            lock.withLock {
                cancelled = true
                if process.isRunning { process.terminate() }
            }
        }
    }
}
